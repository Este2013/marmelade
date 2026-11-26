import 'dart:async';
import 'dart:convert';

import 'package:marmelade_control/marmelade_control.dart';

import 'control_backend.dart';

/// Turns what happens in the app into `/v1/events` messages, one stream per
/// connection.
///
/// Knows nothing about sockets: a connection is a function that sends a
/// string, and the server feeds back what the client says. That keeps every
/// rule here -- seq numbers, topics, debouncing, the closing message --
/// testable with a fake clock and no network.
class EventHub {
  EventHub(
    this._backend, {
    this.libraryDebounce = const Duration(milliseconds: 500),
    this.positionEvery = const Duration(seconds: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _subscriptions = [
      _backend.playerChanges.listen((_) => _schedulePlayer()),
      _backend.queueChanges.listen((_) => _scheduleQueue()),
      _backend.libraryChanges.listen(_onLibrary),
      _backend.changeUpdates.listen(_onChange),
    ];
  }

  final ControlBackend _backend;
  final Duration libraryDebounce;
  final Duration positionEvery;
  final DateTime Function() _clock;

  late final List<StreamSubscription<Object?>> _subscriptions;
  final _connections = <EventConnection>{};

  final _pendingKinds = <String>{};
  Timer? _libraryTimer;
  Timer? _positionTimer;
  var _playerScheduled = false;
  var _queueScheduled = false;
  var _closed = false;

  /// The open connections, for the settings page's client list.
  Iterable<EventConnection> get connections => _connections;

  /// Opens a connection. [send] delivers one JSON text frame; [close] ends
  /// the transport. The `hello` goes out as soon as the player has been read.
  EventConnection connect({
    required void Function(String message) send,
    required void Function() close,
    String? clientName,
  }) {
    final connection = EventConnection._(this, send, close, clientName);
    if (_closed) {
      connection._sendNow(EventTypes.serverClosing, {'reason': 'closing'});
      connection._end();
      return connection;
    }
    _connections.add(connection);
    unawaited(_hello(connection));
    _updatePositionTimer();
    return connection;
  }

  Future<void> _hello(EventConnection connection) async {
    Map<String, Object?> player;
    try {
      player = (await _backend.player()).toJson();
    } catch (_) {
      player = const {};
    }
    if (connection._ended) return;
    connection._sendNow(EventTypes.hello, {
      'api': {'version': apiVersion, 'revision': apiRevision},
      'capabilities': const [
        Capabilities.libraryRead,
        Capabilities.playerControl,
        Capabilities.events,
      ],
      'player': player,
      'topics': connection.topics.toList()..sort(),
    });
    connection._ready();
  }

  // Player and queue changes come in bursts -- a track change is a handful of
  // state updates in a row -- so each kind is read once per turn of the event
  // loop, after the burst, rather than once per update.

  void _schedulePlayer() {
    if (_playerScheduled || _closed) return;
    _playerScheduled = true;
    scheduleMicrotask(() async {
      _playerScheduled = false;
      if (_closed || !_anyWants(Topics.player)) {
        _updatePositionTimer();
        return;
      }
      final player = await _readPlayer();
      if (player != null) _broadcast(EventTypes.playerChanged, player.toJson());
      _updatePositionTimer();
    });
  }

  void _scheduleQueue() {
    if (_queueScheduled || _closed) return;
    _queueScheduled = true;
    scheduleMicrotask(() async {
      _queueScheduled = false;
      if (_closed || !_anyWants(Topics.queue)) return;
      final player = await _readPlayer();
      if (player == null) return;
      _broadcast(EventTypes.queueChanged, {
        'queueLength': player.queueLength,
        'queueIndex': player.queueIndex,
      });
    });
  }

  Future<PlayerDto?> _readPlayer() async {
    try {
      return await _backend.player();
    } catch (_) {
      // Most likely the database closing under a late event. The next change
      // brings the next read; there is nothing to tell anyone.
      return null;
    }
  }

  void _onLibrary(Set<String> kinds) {
    if (_closed) return;
    _pendingKinds.addAll(kinds);
    // A scan is thousands of commits. Waiting for a quiet half-second turns
    // that into one message instead of a flood every client must re-read on.
    _libraryTimer?.cancel();
    _libraryTimer = Timer(libraryDebounce, () {
      final changed = _pendingKinds.toList()..sort();
      _pendingKinds.clear();
      if (changed.isNotEmpty) {
        _broadcast(EventTypes.libraryChanged, {'kinds': changed});
      }
    });
  }

  /// A change was created or moved on. Small on purpose: a client that
  /// wants the whole change reads `/v1/changes/{id}`.
  void _onChange(ChangeDto change) {
    if (_closed) return;
    _broadcast(EventTypes.changeUpdated, {
      'id': change.id,
      'status': change.status.name,
      'client': change.client,
      'summary': ?change.summary,
    });
  }

  bool _anyWants(String topic) =>
      _connections.any((c) => c.topics.contains(topic));

  void _updatePositionTimer() {
    final wanted =
        !_closed && _anyWants(Topics.position) && _backend.position.playing;
    if (wanted && _positionTimer == null) {
      _positionTimer = Timer.periodic(positionEvery, (_) {
        final position = _backend.position;
        if (!position.playing) {
          _updatePositionTimer();
          return;
        }
        _broadcast(EventTypes.playerPosition, {
          'positionMs': position.positionMs,
          'durationMs': position.durationMs,
        });
      });
    } else if (!wanted && _positionTimer != null) {
      _positionTimer!.cancel();
      _positionTimer = null;
    }
  }

  void _broadcast(String type, Map<String, Object?> data) {
    final topic = Topics.of(type);
    for (final connection in _connections.toList()) {
      if (topic == null || connection.topics.contains(topic)) {
        connection._send(type, data);
      }
    }
  }

  void _forget(EventConnection connection) {
    _connections.remove(connection);
    _updatePositionTimer();
  }

  /// Says goodbye to every connection and closes them, then stops listening
  /// to the app. Nothing is sent after this.
  Future<void> close(String reason) async {
    if (_closed) return;
    _closed = true;
    _libraryTimer?.cancel();
    _positionTimer?.cancel();
    _positionTimer = null;
    for (final connection in _connections.toList()) {
      connection._sendNow(EventTypes.serverClosing, {'reason': reason});
      connection._end();
    }
    _connections.clear();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }

  /// Closes the open connections but keeps the hub running -- for a token
  /// change, after which every client has to reconnect with the new one.
  void disconnectAll(String reason) {
    for (final connection in _connections.toList()) {
      connection._sendNow(EventTypes.serverClosing, {'reason': reason});
      connection._end();
    }
    _connections.clear();
    _updatePositionTimer();
  }
}

/// One client's event stream.
class EventConnection {
  EventConnection._(this._hub, this._transport, this._close, this.clientName)
      : connectedAt = DateTime.now();

  final EventHub _hub;
  final void Function(String) _transport;
  final void Function() _close;

  /// What the client called itself on the upgrade request, if anything.
  final String? clientName;
  final DateTime connectedAt;

  var _seq = 0;
  var _isReady = false;
  var _ended = false;
  final _held = <(String, Map<String, Object?>)>[];
  Set<String> _topics = {...Topics.defaults};

  Set<String> get topics => _topics;

  /// Something the client sent. Only a subscription means anything; the rest
  /// is ignored, so a newer client's messages cannot break an older app.
  void receive(Object? message) {
    if (message is! String) return;
    final Object? json;
    try {
      json = jsonDecode(message);
    } on FormatException {
      return;
    }
    if (json is! Map || json['type'] != 'subscribe') return;
    final topics = json['topics'];
    if (topics is! List) return;
    _topics = {
      for (final topic in topics)
        if (topic is String && Topics.all.contains(topic)) topic,
    };
    _hub._updatePositionTimer();
  }

  /// The transport went away on its own.
  void closed() {
    if (_ended) return;
    _ended = true;
    _hub._forget(this);
  }

  void _ready() {
    _isReady = true;
    for (final (type, data) in _held) {
      _sendNow(type, data);
    }
    _held.clear();
  }

  /// Sends once the hello has gone, so `hello` is always seq 1.
  void _send(String type, Map<String, Object?> data) {
    if (_ended) return;
    if (!_isReady) {
      _held.add((type, data));
      return;
    }
    _sendNow(type, data);
  }

  void _sendNow(String type, Map<String, Object?> data) {
    if (_ended) return;
    final envelope = EventEnvelope(
      seq: ++_seq,
      type: type,
      at: _hub._clock(),
      data: data,
    );
    try {
      _transport(jsonEncode(envelope.toJson()));
    } catch (_) {
      // A transport that is already gone; the close callback will follow.
    }
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    try {
      _close();
    } catch (_) {}
  }
}
