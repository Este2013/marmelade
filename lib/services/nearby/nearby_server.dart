import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../core/logging/app_log.dart';
import '../../data/fs/file_identity.dart';
import '../../data/nearby/incoming_songs.dart';
import '../../data/nearby/song_editor.dart';
import '../../data/nearby/song_file.dart';
import 'device_certificate.dart';
import 'nearby_device.dart';
import 'nearby_protocol.dart';
import 'pairing.dart';

/// What the server needs of the app it runs in.
abstract interface class NearbyHost {
  DeviceIntro get intro;
  PairedDevice? pairedWith(String id);
  Future<void> remember(PairedDevice device);

  /// Everything this device has, as [device] may see it.
  Future<LibrarySnapshot> libraryFor(PairedDevice device);

  /// The picture of that name, or null.
  Future<File?> artwork(String sha);

  /// Gets ready for songs from [device]. Throws a [NearbyException] when they
  /// cannot be taken in now.
  Future<IncomingSongs> receive(LibrarySnapshot from, PairedDevice device, {Settles settles});

  /// Called when nothing more comes of what [receive] returned.
  void received(IncomingSongs songs, PairedDevice device, IncomingResult? result);

  /// Corrects a song here. Whether it was there.
  Future<bool> changeSong(int id, SongChanges changes);

  /// Deletes a song here for good, which [file] is the file of. Whether it is gone.
  Future<bool> deleteSong(int id, SongFile file);

  /// Something came from [device], on that visit. [status] is what it says it is
  /// doing, now and then.
  void heard(PairedDevice device, String visit, {required bool isSlow, NearbyStatus? status});

  /// The visit was ended over there.
  void left(PairedDevice device, String visit);

  /// Whether the person here ended that visit.
  bool isEnded(String visit);

  /// Somebody wants to pair. The person here answers through [request].
  void asked(PairingRequest request);
}

/// Another device asking to be paired with this one.
class PairingRequest {
  PairingRequest._(this.device, this._nonce);

  final DeviceIntro device;
  final String _nonce;
  final _code = Completer<String?>();
  final _answer = Completer<bool?>();

  /// The digits to compare, or null when the other side went away before that.
  Future<String?> get code => _code.future;

  /// Whether this is still waiting for the person here.
  bool get isOpen => !_answer.isCompleted;

  /// Completes when it was answered, or ran out.
  Future<void> get closed => _answer.future;

  /// [isMine] says whose device it is.
  void accept({required bool isMine}) => _finish(isMine);
  void decline() => _finish(null);

  void _finish(bool? isMine) {
    if (!_answer.isCompleted) _answer.complete(isMine);
    if (!_code.isCompleted) _code.complete(null);
  }
}

/// The side of a connection that waits to be asked.
///
/// Runs only while the "Nearby devices" page is open or a transfer is under way.
/// A device that was not paired can say hello and ask to be, and nothing else.
class NearbyServer {
  NearbyServer({
    required this.host,
    required this.certificate,
    this.pairingTimeout = const Duration(minutes: 2),
    this.abandonAfter = const Duration(seconds: 60),
  });

  final NearbyHost host;
  final DeviceCertificate certificate;
  final Duration pairingTimeout;

  /// How long a transfer waits for the other side to come back.
  final Duration abandonAfter;

  HttpServer? _server;
  int get port => _server?.port ?? 0;
  bool get isRunning => _server != null;

  PairingRequest? _pairing;
  String? _pairingId;
  _Incoming? _incoming;

  /// The last transfer that ended, for an answer that got lost on the way.
  (String, IncomingResult)? _last;

  /// What each device was last told is here, which its requests refer to.
  final _shown = <String, LibrarySnapshot>{};

  Future<void> start({int port = NearbyProtocol.port}) async {
    if (_server != null) return;
    HttpServer server;
    try {
      server = await HttpServer.bindSecure(InternetAddress.anyIPv4, port, certificate.context);
    } on SocketException {
      server = await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, certificate.context);
    }
    server.idleTimeout = const Duration(minutes: 2);
    _server = server;
    server.listen(
      (request) => unawaited(_handle(request)),
      // Somebody who does not speak TLS, or turned away from the certificate.
      onError: (Object _) {},
    );
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _pairing?.decline();
    await server?.close(force: true);
    await _incoming?.end(details: false);
    _incoming = null;
    _shown.clear();
  }

  /// Ends what [device] is sending here, and keeps the songs that are complete.
  Future<void> endIncoming(PairedDevice device) async {
    if (_incoming case final running? when running.device.id == device.id) await running.end(details: false);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final body = await _answer(request);
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        response.headers.contentType = ContentType.json;
        if (bytes.length > 4096 && (request.headers.value('accept-encoding') ?? '').contains('gzip')) {
          response.headers.set('content-encoding', 'gzip');
          response.add(gzip.encode(bytes));
        } else {
          response.add(bytes);
        }
      }
      await response.close();
    } catch (error, stack) {
      final (status, problem) = switch (error) {
        NearbyException(:final problem) => (
            switch (problem) {
              NearbyProblem.notPaired => HttpStatus.unauthorized,
              NearbyProblem.declined => HttpStatus.forbidden,
              _ => HttpStatus.conflict,
            },
            problem,
          ),
        FormatException() || TypeError() => (HttpStatus.badRequest, NearbyProblem.other),
        _ when isDiskFull(error) => (HttpStatus.insufficientStorage, NearbyProblem.full),
        HttpException() || SocketException() => (0, NearbyProblem.other),
        _ => (HttpStatus.internalServerError, NearbyProblem.other),
      };
      if (status >= 500) {
        AppLog.instance.error('could not answer a nearby device', tag: 'nearby', error: error, stack: stack);
      }
      try {
        if (status != 0) {
          response.statusCode = status;
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode({'problem': problem.name}));
        }
        await response.close();
      } catch (_) {
        // The answer had begun, or nobody is there to read it.
      }
    }
  }

  /// The answer as JSON, or null when it was written already.
  Future<Map<String, Object?>?> _answer(HttpRequest request) async {
    if (request.headers.value(NearbyProtocol.versionHeader) != '${NearbyProtocol.version}') {
      throw const NearbyException(NearbyProblem.otherVersion);
    }
    final path = request.uri.pathSegments;
    switch ((request.method, path)) {
      case ('GET', ['hello']):
        return host.intro.toJson();
      case ('POST', ['pair', 'start']):
        return _pairStart(request);
      case ('POST', ['pair', final id, 'nonce']):
        return _pairNonce(id, request);
      case ('POST', ['pair', final id, 'confirm']):
        return _pairConfirm(id);
    }

    final device = _authorised(request);
    final said = (request.headers.value(NearbyProtocol.visitHeader) ?? '').split(';');
    final isSlow = said.last == 'slow';
    final visit = said.first.length > 100 ? '' : said.first;
    // Called with everything that comes or goes, so a long song does not look
    // like silence, and stops when the visit was ended.
    void alive([NearbyStatus? status]) {
      if (visit.isEmpty) return;
      if (host.isEnded(visit)) throw const NearbyException(NearbyProblem.stopped);
      host.heard(device, visit, isSlow: isSlow, status: status);
    }

    final isBye = request.method == 'POST' && path.length == 1 && path.single == 'bye';
    if (!isBye) alive();
    switch ((request.method, path)) {
      case ('POST', ['here']):
        alive(NearbyStatus.fromJson(await readJson(request)));
        return host.intro.toJson();
      case ('POST', ['bye']):
        // First, so that nothing more of it is let in.
        if (visit.isNotEmpty) host.left(device, visit);
        await endIncoming(device);
        return const {};
      case ('GET', ['library']):
        final snapshot = await host.libraryFor(device);
        _shown[device.id] = snapshot;
        return snapshot.toJson();
      case ('GET', ['songs', final id]):
        await _sendSong(request, (await _shownTo(device)).files[int.parse(id)], alive);
        return null;
      case ('POST', ['songs', final id, 'change']):
        _shownSong(device, id);
        return {'done': await host.changeSong(int.parse(id), SongChanges.fromJson(await readJson(request)))};
      case ('DELETE', ['songs', final id]):
        return {'done': await host.deleteSong(int.parse(id), _shownSong(device, id))};
      case ('POST', ['have']):
        return {'have': await _have(await readJson(request), await _shownTo(device))};
      case ('GET', ['art', final sha]):
        final file = await host.artwork(sha);
        if (file == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          request.response.contentLength = await file.length();
          await request.response.addStream(file.openRead());
        }
        return null;
      case ('POST', ['incoming']):
        return _incomingStart(request, device);
      case (final method, ['incoming', final job, ...final rest]):
        return _incomingStep(request, device, method, job, rest, alive);
    }
    request.response.statusCode = HttpStatus.notFound;
    return const {'problem': 'other'};
  }

  /// What [device] refers to. The app may have been closed and opened again in the
  /// middle of a transfer, and the songs still have the same numbers then.
  Future<LibrarySnapshot> _shownTo(PairedDevice device) async =>
      _shown[device.id] ?? (_shown[device.id] = await host.libraryFor(device));

  /// A song that [device] was shown and may change, which is only somebody's own.
  SongFile _shownSong(PairedDevice device, String id) {
    if (!device.isMine) throw const FormatException('not theirs to change');
    return _shown[device.id]?.files[int.parse(id)] ?? (throw const FormatException('no such song'));
  }

  PairedDevice _authorised(HttpRequest request) {
    final device = host.pairedWith(request.headers.value(NearbyProtocol.deviceHeader) ?? '');
    final given = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (device == null || !Pairing.same(given, 'Bearer ${device.secret}')) {
      throw const NearbyException(NearbyProblem.notPaired);
    }
    return device;
  }

  // ----------------------------------------------------------------- pairing

  DeviceIntro get _intro {
    final intro = host.intro;
    return DeviceIntro(id: intro.id, name: intro.name, platform: intro.platform, fingerprint: certificate.fingerprint);
  }

  Future<Map<String, Object?>> _pairStart(HttpRequest request) async {
    final device = DeviceIntro.fromJson(await readJson(request));
    if (device == null || device.fingerprint.length != 64) throw const FormatException('who is asking?');
    // One question on the screen at a time. Asking again takes back the first.
    if (_pairing case final open? when open.isOpen && open._code.isCompleted && open.device.id != device.id) {
      throw const NearbyException(NearbyProblem.busy);
    }
    _pairing?.decline();

    final asked = PairingRequest._(device, Pairing.newNonce());
    final id = Pairing.newNonce();
    _pairing = asked;
    _pairingId = id;
    final timer = Timer(pairingTimeout, asked.decline);
    unawaited(asked.closed.then((_) => timer.cancel()));
    return {'id': id, 'device': _intro.toJson(), 'commitment': Pairing.commitmentTo(asked._nonce)};
  }

  PairingRequest _pairingOf(String id) {
    final asked = _pairing;
    if (asked == null || id != _pairingId) throw const NearbyException(NearbyProblem.declined);
    return asked;
  }

  Future<Map<String, Object?>> _pairNonce(String id, HttpRequest request) async {
    final asked = _pairingOf(id);
    final nonce = (await readJson(request))['nonce'];
    // Once only: a second number would be a second guess at the digits.
    if (nonce is! String || nonce.length != 64 || asked._code.isCompleted) {
      throw const NearbyException(NearbyProblem.declined);
    }
    asked._code.complete(
      Pairing.code(asking: asked.device, asked: _intro, askingNonce: nonce, askedNonce: asked._nonce),
    );
    host.asked(asked);
    return {'nonce': asked._nonce};
  }

  /// Waits for the person here. The person there has said yes already.
  Future<Map<String, Object?>> _pairConfirm(String id) async {
    final asked = _pairingOf(id);
    if (!asked._code.isCompleted) throw const NearbyException(NearbyProblem.declined);
    final isMine = await asked._answer.future;
    if (isMine == null || _pairingId != id) throw const NearbyException(NearbyProblem.declined);
    _pairingId = null;
    final secret = Pairing.newNonce();
    await host.remember(PairedDevice(
      id: asked.device.id,
      name: asked.device.name,
      platform: asked.device.platform,
      fingerprint: asked.device.fingerprint,
      secret: secret,
      isMine: isMine,
    ));
    return {'secret': secret};
  }

  // ----------------------------------------------------------------- sending

  /// Which of the songs asked about are really here. The other device deletes its
  /// own on this answer, so the files are looked at and not only the library.
  static Future<List<int>> _have(Map<String, Object?> asked, LibrarySnapshot? shown) async {
    final files = {
      for (final id in [...?asked['ids'] as List?].whereType<int>()) id: ?shown?.files[id],
    };
    final wanted = [
      for (final MapEntry(key: id, value: file) in files.entries)
        if ((file.localPath, file.quickKey) case (final path?, final key?)) (id, path, file.sizeBytes, key),
    ];
    return Isolate.run(() {
      bool isHere(String path, int bytes, String key) {
        try {
          final file = File(path);
          return file.lengthSync() == bytes && const FileHasher().quickIdentify(file).quickKey == key;
        } on Exception {
          return false;
        }
      }

      return [
        for (final (id, path, bytes, key) in wanted)
          if (isHere(path, bytes, key)) id,
      ];
    });
  }

  Future<void> _sendSong(HttpRequest request, SongFile? song, void Function() alive) async {
    final response = request.response;
    final path = song?.localPath;
    final file = path == null ? null : File(path);
    if (song == null || file == null || !await file.exists() || await file.length() != song.sizeBytes) {
      response.statusCode = HttpStatus.gone;
      return;
    }
    final from = int.tryParse(request.uri.queryParameters['from'] ?? '') ?? 0;
    if (from < 0 || from > song.sizeBytes) throw const FormatException('no such place in it');
    response.contentLength = song.sizeBytes - from;
    await response.addStream(file.openRead(from).map((chunk) {
      alive();
      return chunk;
    }));
  }

  // --------------------------------------------------------------- receiving

  Future<Map<String, Object?>> _incomingStart(HttpRequest request, PairedDevice device) async {
    final body = await readJson(_unzipped(request), most: 256 * 1024 * 1024);
    final from = LibrarySnapshot.fromJson(body);
    final settles = Settles.values.where((s) => s.name == (body['settles'] ?? Settles.nothing.name)).firstOrNull;
    if (settles == null) throw const FormatException('something newer');
    // Nobody else decides what is right here.
    if (settles != Settles.nothing && !device.isMine) throw const FormatException('not theirs to say');
    if (_incoming case final running?) {
      // The same device starting over has lost its place, not its turn.
      if (running.device.id != device.id) throw const NearbyException(NearbyProblem.busy);
      await running.end(details: false);
    }
    final songs = await host.receive(from, device, settles: settles);
    late final _Incoming incoming;
    incoming = _Incoming(Pairing.newNonce(), device, songs, abandonAfter, (result) {
      host.received(songs, device, result);
      if (result != null) _last = (incoming.id, result);
      if (identical(_incoming, incoming)) _incoming = null;
    });
    _incoming = incoming;
    return {
      'job': incoming.id,
      'art': await songs.missingArt(),
      'have': {for (final id in from.files.keys) '$id': await songs.have(id)},
    };
  }

  Future<Map<String, Object?>?> _incomingStep(
    HttpRequest request,
    PairedDevice device,
    String method,
    String job,
    List<String> rest,
    void Function() alive,
  ) async {
    if (method == 'POST' && rest.firstOrNull == 'finish') {
      if (_last case (final id, final result) when id == job) return result.toJson();
    }
    final incoming = _incoming;
    if (incoming == null || incoming.id != job || incoming.device.id != device.id) {
      throw const NearbyException(NearbyProblem.cancelled);
    }
    return incoming.during(() async {
      switch ((method, rest)) {
        case ('GET', ['songs', final id]):
          return {'have': await incoming.songs.have(int.parse(id))};
        case ('PUT', ['songs', final id]):
          final kept = await incoming.songs.addSong(
            int.parse(id),
            int.parse(request.uri.queryParameters['from'] ?? '0'),
            request.timeout(NearbyProtocol.silence).map((chunk) {
              alive();
              return chunk;
            }),
          );
          return {'kept': kept};
        case ('PUT', ['art', final sha]):
          await incoming.songs.addArt(sha, await readBytes(request, most: 64 * 1024 * 1024));
          return const {};
        case ('POST', ['finish']):
          return (await incoming.end())?.toJson() ?? (throw const NearbyException(NearbyProblem.other));
        case ('DELETE', []):
          await incoming.end(details: false);
          return const {};
      }
      throw const FormatException('no such step');
    });
  }

  static Stream<List<int>> _unzipped(HttpRequest request) =>
      request.headers.value('content-encoding') == 'gzip' ? request.cast<List<int>>().transform(gzip.decoder) : request;
}

/// A transfer coming in, which is ended when the other side stays away.
class _Incoming {
  _Incoming(this.id, this.device, this.songs, this._abandonAfter, this._onEnd) {
    _wait();
  }

  final String id;
  final PairedDevice device;
  final IncomingSongs songs;
  final Duration _abandonAfter;
  final void Function(IncomingResult?) _onEnd;

  Timer? _timer;
  var _busy = 0;
  Future<IncomingResult?>? _ended;

  void _wait() {
    _timer?.cancel();
    if (_ended == null) _timer = Timer(_abandonAfter, () => unawaited(end(details: false)));
  }

  Future<T> during<T>(Future<T> Function() step) async {
    _timer?.cancel();
    _busy++;
    try {
      return await step();
    } finally {
      if (--_busy == 0) _wait();
    }
  }

  /// Adds what came to the library. Safe to call again.
  Future<IncomingResult?> end({bool details = true}) => _ended ??= () async {
        _timer?.cancel();
        IncomingResult? result;
        try {
          result = await songs.finish(details: details);
        } catch (error, stack) {
          AppLog.instance.error('could not add the received songs', tag: 'nearby', error: error, stack: stack);
        }
        _onEnd(result);
        return result;
      }();
}
