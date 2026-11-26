import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:marmelade_control/marmelade_control.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'control_backend.dart';
import 'control_handler.dart';
import 'event_hub.dart';

/// Someone using the API: a client that made a call recently, or has the
/// event socket open.
class ConnectedClient {
  const ConnectedClient({
    required this.name,
    required this.since,
    required this.lastSeen,
    required this.listening,
  });

  /// What it called itself, or "Unnamed client".
  final String name;
  final DateTime since;
  final DateTime lastSeen;

  /// Whether it has the event socket open.
  final bool listening;
}

/// The local server: the only file that knows about a socket.
///
/// Wraps [buildControlHandler] in an `HttpServer` on 127.0.0.1, serves the
/// event socket through the same gate, and writes the discovery file clients
/// find it by. Started and stopped by the app; never by a client.
class ControlServer {
  ControlServer({
    required this.backend,
    required this.token,
    required this.policy,
    required this.discoveryDirectory,
    required this.instance,
    required this.appVersion,
    this.preferredPort,
    this.onChange,
    this.onError,
    this.inFlightGrace = const Duration(seconds: 2),
    this.recentWithin = const Duration(minutes: 10),
  });

  final ControlBackend backend;
  final String Function() token;
  final TierPolicy Function(PolicyTier tier) policy;

  /// `<data>/control`. Holds one discovery file per instance.
  final Directory discoveryDirectory;

  /// `release` or `debug` -- see [DiscoveryInfo].
  final String instance;
  final String appVersion;

  /// The port to try first, so a client set up by hand keeps working across
  /// restarts. Taken by something else, any free port does.
  final int? preferredPort;

  /// Told when the client list changes.
  final void Function()? onChange;
  final void Function(Object error, StackTrace stack)? onError;

  /// How long [stop] lets requests already inside finish.
  final Duration inFlightGrace;

  /// How long after its last call a client still counts as connected. The MCP
  /// adapter makes a fresh call per tool use and holds nothing open, so
  /// "connected" for it can only mean "used lately".
  final Duration recentWithin;

  HttpServer? _server;
  EventHub? _hub;
  var _closing = false;
  var _inFlight = 0;
  Completer<void>? _drained;
  final _seen = <String, (DateTime, DateTime)>{};

  int get port => _server?.port ?? 0;
  bool get isRunning => _server != null && !_closing;

  File get discoveryFile => File(
      p.join(discoveryDirectory.path, DiscoveryInfo.fileName(instance)));

  List<ConnectedClient> get clients {
    final now = DateTime.now();
    final byName = <String, ConnectedClient>{};
    for (final entry in _seen.entries) {
      final (since, last) = entry.value;
      if (now.difference(last) <= recentWithin) {
        byName[entry.key] = ConnectedClient(
            name: entry.key, since: since, lastSeen: last, listening: false);
      }
    }
    for (final connection in _hub?.connections ?? const <EventConnection>[]) {
      final name = _displayName(connection.clientName);
      final known = byName[name];
      byName[name] = ConnectedClient(
        name: name,
        since: known == null || connection.connectedAt.isBefore(known.since)
            ? connection.connectedAt
            : known.since,
        lastSeen: known?.lastSeen ?? connection.connectedAt,
        listening: true,
      );
    }
    return byName.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  static String _displayName(String? header) {
    final name = header?.split('/').first.trim();
    return name == null || name.isEmpty ? 'Unnamed client' : name;
  }

  /// Binds, then writes the discovery file. Returns the port.
  Future<int> start() async {
    if (_server != null) return port;
    _closing = false;
    final hub = EventHub(backend);
    _hub = hub;

    final handler = const Pipeline()
        .addMiddleware(_countInFlight)
        .addHandler(buildControlHandler(
          backend,
          ControlGate(
            token: token,
            port: () => port,
            policy: policy,
            isClosing: () => _closing,
            onRequest: _noteClient,
          ),
          events: _events,
          onError: onError,
        ));

    HttpServer server;
    try {
      server = await shelf_io.serve(
          handler, InternetAddress.loopbackIPv4, preferredPort ?? 0,
          poweredByHeader: null);
    } on SocketException {
      if (preferredPort == null || preferredPort == 0) rethrow;
      server = await shelf_io.serve(handler, InternetAddress.loopbackIPv4, 0,
          poweredByHeader: null);
    }
    server.autoCompress = false;
    _server = server;
    await writeDiscovery();
    return server.port;
  }

  /// (Re)writes the discovery file -- on start, and after the token changes.
  ///
  /// Written beside and renamed over, so a client never reads half a file.
  Future<void> writeDiscovery() async {
    final server = _server;
    if (server == null) return;
    await discoveryDirectory.create(recursive: true);
    final info = DiscoveryInfo(
      port: server.port,
      token: token(),
      pid: pid,
      instance: instance,
      appVersion: appVersion,
      startedAt: DateTime.now().toUtc(),
    );
    final temp = File('${discoveryFile.path}.tmp');
    await temp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(info.toJson()),
        flush: true);
    await temp.rename(discoveryFile.path);
  }

  /// After a new token: the file says the new one, and every open socket is
  /// closed, since it was opened with the old one.
  Future<void> tokenChanged() async {
    await writeDiscovery();
    _hub?.disconnectAll('token changed');
    onChange?.call();
  }

  /// Stops, in the order that keeps the database safe: refuse new requests,
  /// say goodbye on every socket, let requests already inside finish (for a
  /// bounded time), close the listener, remove the discovery file.
  Future<void> stop({String reason = 'closing'}) async {
    final server = _server;
    if (server == null) return;
    _closing = true;
    await _hub?.close(reason);
    if (_inFlight > 0) {
      _drained = Completer<void>();
      await _drained!.future.timeout(inFlightGrace, onTimeout: () {});
    }
    // Not forced first: a handler that has returned may still be writing its
    // response, and a forced close cuts it off mid-body. A graceful close
    // finishes those and drops idle connections; only if that runs long is
    // anything cut.
    var finished = false;
    await Future.any<void>([
      server.close().then((_) => finished = true),
      Future<void>.delayed(inFlightGrace),
    ]);
    if (!finished) await server.close(force: true);
    _server = null;
    _hub = null;
    try {
      if (await discoveryFile.exists()) await discoveryFile.delete();
    } catch (_) {
      // A file left behind is told apart by its dead pid; not worth failing
      // a shutdown over.
    }
    onChange?.call();
  }

  Handler _countInFlight(Handler inner) => (request) async {
        _inFlight++;
        try {
          return await inner(request);
        } finally {
          _inFlight--;
          if (_inFlight == 0) {
            _drained?.complete();
            _drained = null;
          }
        }
      };

  void _noteClient(String? header) {
    final name = _displayName(header);
    final now = DateTime.now();
    final known = _seen[name];
    _seen[name] = (known?.$1 ?? now, now);
    if (known == null || now.difference(known.$2) > recentWithin) {
      onChange?.call();
    }
  }

  Future<Response> _events(Request request) {
    final clientName = request.headers[clientHeader];
    return Future.sync(() => webSocketHandler(
          (WebSocketChannel socket, String? _) =>
              _onSocket(socket, clientName),
          pingInterval: const Duration(seconds: 30),
        )(request));
  }

  void _onSocket(WebSocketChannel socket, String? clientName) {
    final hub = _hub;
    if (hub == null) {
      socket.sink.close();
      return;
    }
    final connection = hub.connect(
      send: socket.sink.add,
      close: () => socket.sink.close(),
      clientName: clientName,
    );
    onChange?.call();
    socket.stream.listen(
      connection.receive,
      onDone: () {
        connection.closed();
        onChange?.call();
      },
      onError: (Object _) {
        connection.closed();
        onChange?.call();
      },
      cancelOnError: true,
    );
  }
}
