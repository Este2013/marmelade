import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data' show Uint8List;

import '../../core/logging/app_log.dart';
import '../../data/nearby/incoming_songs.dart';
import '../../data/nearby/song_editor.dart';
import '../../data/nearby/song_file.dart';
import 'device_certificate.dart';
import 'nearby_device.dart';
import 'nearby_protocol.dart';
import 'pairing.dart';

/// How far a transfer is.
typedef NearbyProgress = ({int songs, int ofSongs, int bytes, int ofBytes, String? title});

/// The side of a connection that asks.
class NearbyClient {
  NearbyClient._(this.host, this.port, this.me, this._fingerprint, this._device, this.isSlow, [this.visit]);

  HttpClient _open() {
    final http = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = _soon
      ..autoUncompress = true
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = _isThem;
    // Over Bluetooth there is only one connection at a time.
    if (isSlow) http.maxConnectionsPerHost = 1;
    return http;
  }

  /// For a device that is not known yet: only good for [hello] and [pair].
  NearbyClient.stranger({required String host, required int port, required DeviceIntro me, bool isSlow = false})
      : this._(host, port, me, null, null, isSlow);

  NearbyClient.paired(
    PairedDevice device, {
    required String host,
    required int port,
    required DeviceIntro me,
    bool isSlow = false,
    String? visit,
  }) : this._(host, port, me, device.fingerprint, device, isSlow, visit);

  final String host;
  final int port;
  final DeviceIntro me;
  final PairedDevice? _device;

  /// What tells this connection from another one of the same device.
  final String? visit;

  /// Whether the way there is Bluetooth.
  final bool isSlow;

  /// How long somebody who is there may take to say so.
  Duration get _soon => Duration(seconds: isSlow ? 40 : 5);
  Duration get _silence => isSlow ? NearbyProtocol.slowSilence : NearbyProtocol.silence;
  late HttpClient _http = _open();

  /// Of the certificate over there: the one from pairing, or the first one a
  /// stranger showed, which it is then held to.
  String? _fingerprint;

  var _isSomebodyElse = false;

  bool _isThem(X509Certificate certificate, String host, int port) {
    final shown = DeviceCertificate.fingerprintOf(certificate.der);
    _isSomebodyElse = shown != (_fingerprint ??= shown);
    return !_isSomebodyElse;
  }

  var _closed = false;

  /// Ends whatever is under way.
  void close() {
    _closed = true;
    _http.close(force: true);
  }

  // ---------------------------------------------------------------- requests

  Future<HttpClientResponse> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Future<void> Function(HttpClientRequest)? write,
    Duration? answerWithin,
  }) async {
    if (_closed) throw const NearbyException(NearbyProblem.cancelled);
    final HttpClientResponse response;
    try {
      final request = await _http.openUrl(
        method,
        Uri(scheme: 'https', host: host, port: port, path: path, queryParameters: query),
      );
      request.headers.set(NearbyProtocol.versionHeader, NearbyProtocol.version);
      if (_device case final device?) {
        request.headers
          ..set(NearbyProtocol.deviceHeader, me.id)
          ..set(HttpHeaders.authorizationHeader, 'Bearer ${device.secret}');
        if (visit case final visit?) request.headers.set(NearbyProtocol.visitHeader, isSlow ? '$visit;slow' : visit);
      }
      if (write != null) await write(request);
      response = await request.close().timeout(answerWithin ?? _silence);
    } on HandshakeException catch (error) {
      if (_isSomebodyElse) throw const NearbyException(NearbyProblem.notTheSame);
      // Cut off in the middle of it.
      throw HttpException(error.message);
    }
    if (response.statusCode == HttpStatus.ok || response.statusCode == HttpStatus.gone) return response;
    var problem = NearbyProblem.other;
    try {
      final name = (await readJson(response).timeout(_silence))['problem'];
      problem = NearbyProblem.values.where((p) => p.name == name).firstOrNull ?? problem;
    } on FormatException {
      // Not one of ours, or not in words.
    }
    throw NearbyException(problem, '$method $path: ${response.statusCode}');
  }

  Future<Map<String, Object?>> _json(
    String method,
    String path, {
    Object? body,
    Duration? answerWithin,
  }) async {
    final response = await _send(
      method,
      path,
      answerWithin: answerWithin,
      write: body == null
          ? null
          : (request) async {
              request.headers.contentType = ContentType.json;
              // Only the big one is unpacked over there.
              if (path == '/incoming') {
                request.headers.set('content-encoding', 'gzip');
                request.add(gzip.encode(utf8.encode(jsonEncode(body))));
              } else {
                request.add(utf8.encode(jsonEncode(body)));
              }
            },
    );
    final bytes = await readBytes(response.timeout(_silence), most: 256 * 1024 * 1024);
    return bytes.length < 64 * 1024 ? _decode(bytes) : Isolate.run(() => _decode(bytes));
  }

  static Map<String, Object?> _decode(List<int> bytes) => jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;

  /// Runs [step] again after the connection dropped, waiting longer each time.
  /// Gives up when nothing got through for about a minute.
  Future<T> _persist<T>(Future<T> Function() step, {bool Function()? movedOn}) async {
    const waits = [1, 2, 4, 8, 15, 30];
    for (var tries = 0;; tries++) {
      try {
        return await step();
      } on Exception catch (error) {
        if (_closed) throw const NearbyException(NearbyProblem.cancelled);
        final dropped = error is SocketException || error is HttpException || error is TimeoutException;
        if (!dropped) rethrow;
        if (movedOn?.call() ?? false) tries = 0;
        if (tries == waits.length) throw NearbyException(NearbyProblem.unreachable, '$error');
        if (isSlow) {
          // What was given up on still has the only connection.
          _http.close(force: true);
          _http = _open();
        }
        await Future<void>.delayed(Duration(seconds: waits[tries]));
      }
    }
  }

  // ----------------------------------------------------------------- pairing

  /// Who is there. Throws a [NearbyException] when nobody is.
  Future<DeviceIntro> hello() => _whoIsThere(() => _json('GET', '/hello', answerWithin: _soon));

  /// The same, and says what goes on here.
  Future<DeviceIntro> here(NearbyStatus status) =>
      _whoIsThere(() => _json('POST', '/here', body: status.toJson(), answerWithin: _soon));

  /// Says that this was all.
  Future<void> bye() async => _json('POST', '/bye', answerWithin: _soon);

  Future<DeviceIntro> _whoIsThere(Future<Map<String, Object?>> Function() ask) async {
    try {
      final intro = DeviceIntro.fromJson(await ask());
      if (intro == null) throw const NearbyException(NearbyProblem.other);
      return intro;
    } on NearbyException {
      rethrow;
    } on Exception catch (error) {
      throw NearbyException(NearbyProblem.unreachable, '$error');
    }
  }

  /// Asks to be paired. [onCode] gets the digits both screens show, and answers
  /// whether they are the same and whose device it is; null is no.
  Future<PairedDevice> pair(Future<({bool isMine})?> Function(DeviceIntro them, String code) onCode) async {
    try {
      final start = await _json('POST', '/pair/start', body: me.toJson());
      final said = DeviceIntro.fromJson(start['device']);
      if ((said, start['id'], start['commitment']) case (final said?, final String id, final String commitment)) {
        // The certificate this connection has, whatever the answer claims.
        final them = DeviceIntro(id: said.id, name: said.name, platform: said.platform, fingerprint: _fingerprint!);
        final mine = Pairing.newNonce();
        final theirs = (await _json('POST', '/pair/$id/nonce', body: {'nonce': mine}))['nonce'];
        if (theirs is! String || Pairing.commitmentTo(theirs) != commitment) {
          throw const NearbyException(NearbyProblem.notTheSame);
        }
        final code = Pairing.code(asking: me, asked: them, askingNonce: mine, askedNonce: theirs);
        final answer = await onCode(them, code);
        if (answer == null) throw const NearbyException(NearbyProblem.declined);
        final secret =
            (await _json('POST', '/pair/$id/confirm', answerWithin: const Duration(minutes: 3)))['secret'];
        if (secret is! String) throw const NearbyException(NearbyProblem.other);
        return PairedDevice(
          id: them.id,
          name: them.name,
          platform: them.platform,
          fingerprint: them.fingerprint,
          secret: secret,
          isMine: answer.isMine,
          address: '$host:$port',
        );
      }
      throw const NearbyException(NearbyProblem.other);
    } on NearbyException {
      rethrow;
    } on Exception catch (error) {
      throw NearbyException(NearbyProblem.unreachable, '$error');
    }
  }

  // --------------------------------------------------------------- libraries

  Future<LibrarySnapshot> library() => _persist(() async {
        final json = await _json('GET', '/library', answerWithin: const Duration(minutes: 2));
        return LibrarySnapshot.fromJson(json);
      });

  /// Which of these songs, by the other device's ids, it really has a file of
  /// right now.
  Future<Set<int>> have(Iterable<int> ids) async {
    final all = ids.toList();
    final here = <int>{};
    for (var i = 0; i < all.length; i += 200) {
      final asked = all.skip(i).take(200).toList();
      final answer = await _persist(
        () => _json('POST', '/have', body: {'ids': asked}, answerWithin: const Duration(minutes: 2)),
      );
      here.addAll([...?answer['have'] as List?].whereType<int>().where(asked.contains));
    }
    return here;
  }

  /// A picture of the other device, or null when it is gone.
  Future<Uint8List?> picture(String sha) async {
    final response = await _send('GET', '/art/$sha');
    final bytes = await readBytes(response.timeout(_silence), most: 64 * 1024 * 1024);
    return bytes.isEmpty || response.statusCode != HttpStatus.ok ? null : Uint8List.fromList(bytes);
  }

  /// Corrects a song over there. Whether it was still there.
  Future<bool> change(int id, SongChanges changes) async =>
      (await _persist(() => _json('POST', '/songs/$id/change', body: changes.toJson())))['done'] == true;

  /// Deletes a song over there for good. Whether it is gone. Somebody may have to
  /// say yes on that device first.
  Future<bool> delete(int id) async =>
      (await _json('DELETE', '/songs/$id', answerWithin: const Duration(minutes: 3)))['done'] == true;

  /// Brings the file of a song to [to], to be listened to.
  Future<void> download(int id, File to, {void Function(int bytes)? onBytes}) => _persist(() async {
        final response = await _send('GET', '/songs/$id', query: {'from': '0'});
        if (response.statusCode == HttpStatus.gone) {
          await response.drain<void>();
          throw const NearbyException(NearbyProblem.other, 'the song is gone');
        }
        var have = 0;
        final sink = to.openWrite();
        try {
          await sink.addStream(response.timeout(_silence).map((chunk) {
            onBytes?.call(have += chunk.length);
            return chunk;
          }));
        } finally {
          await sink.close();
        }
      });

  /// Brings the songs of [songs] here, then has it add them.
  Future<IncomingResult> fetch(IncomingSongs songs, {void Function(NearbyProgress)? onProgress}) async {
    for (final sha in await songs.missingArt()) {
      await _persist(() async {
        final response = await _send('GET', '/art/$sha');
        final bytes = await readBytes(response.timeout(_silence), most: 64 * 1024 * 1024);
        // One that is gone over there is done without.
        if (bytes.isNotEmpty) await songs.addArt(sha, bytes);
      });
    }

    try {
      await _fetchSongs(songs, _Meter(songs.from, onProgress));
    } catch (_) {
      // What is complete by now need not come a second time.
      try {
        if (songs.settles == Settles.nothing) await songs.finish(details: false);
      } catch (error, stack) {
        AppLog.instance.warn('could not add what had come so far', tag: 'nearby', error: error, stack: stack);
      }
      rethrow;
    }
    return songs.finish();
  }

  Future<void> _fetchSongs(IncomingSongs songs, _Meter meter) async {
    for (final MapEntry(key: id, value: file) in songs.from.files.entries) {
      var have = 0;
      var reached = -1;
      await _persist(
        movedOn: () {
          final moved = have > reached;
          reached = have;
          return moved;
        },
        () async {
          have = await songs.have(id);
          meter.at(id, have);
          if (songs.isDone(id)) return;
          final response = await _send('GET', '/songs/$id', query: {'from': '$have'});
          if (response.statusCode == HttpStatus.gone) {
            await response.drain<void>();
            return;
          }
          await songs.addSong(id, have, response.timeout(_silence), onBytes: meter.add);
        },
      );
      meter.next(file);
    }
  }

  /// Sends the songs of [from], whose files are here, and has them added there.
  Future<IncomingResult> send(
    LibrarySnapshot from, {
    required Future<File?> Function(String sha) artwork,
    Settles settles = Settles.nothing,
    void Function(NearbyProgress)? onProgress,
  }) async {
    final body = {...from.toJson(), if (settles != Settles.nothing) 'settles': settles.name};
    final start = await _persist(() => _json('POST', '/incoming', body: body, answerWithin: const Duration(minutes: 2)));
    final job = start['job'];
    if (job is! String) throw const NearbyException(NearbyProblem.other);

    try {
      for (final sha in [...?start['art'] as List?].whereType<String>()) {
        final file = await artwork(sha);
        if (file == null) continue;
        await _persist(() => _put('/incoming/$job/art/$sha', file, 0));
      }

      final have = start['have'];
      final meter = _Meter(from, onProgress);
      for (final MapEntry(key: id, value: file) in from.files.entries) {
        final local = File(file.localPath ?? '');
        var known = have is Map && have['$id'] is int ? have['$id'] as int : 0;
        if (await local.exists() && await local.length() == file.sizeBytes) {
          var first = true;
          var reached = -1;
          await _persist(movedOn: () {
            final moved = known > reached;
            reached = known;
            return moved;
          }, () async {
            if (!first) {
              final there = (await _json('GET', '/incoming/$job/songs/$id'))['have'];
              known = there is int ? there : 0;
            }
            first = false;
            meter.at(id, known);
            await _put('/incoming/$job/songs/$id', local, known, onBytes: meter.add);
          });
        }
        meter.next(file);
      }
      return IncomingResult.fromJson(
        await _persist(() => _json('POST', '/incoming/$job/finish', answerWithin: const Duration(minutes: 5))),
      );
    } on Exception {
      if (_closed) {
        // Its own connection, since this one was just cut.
        final goodbye = _device == null ? null : NearbyClient.paired(_device, host: host, port: port, me: me, isSlow: isSlow, visit: visit);
        try {
          await goodbye?._json('DELETE', '/incoming/$job', answerWithin: _soon);
        } on Exception {
          // It gives up by itself.
        } finally {
          goodbye?.close();
        }
      }
      rethrow;
    }
  }

  Future<void> _put(String path, File file, int from, {void Function(int)? onBytes}) async {
    final response = await _send(
      'PUT',
      path,
      query: {'from': '$from'},
      // Every so many songs the other side adds them to its library first.
      answerWithin: const Duration(minutes: 3),
      write: (request) async {
        request.contentLength = await file.length() - from;
        await request.addStream(file.openRead(from).map((chunk) {
          onBytes?.call(chunk.length);
          return chunk;
        }));
      },
    );
    await response.drain<void>();
  }
}

class _Meter {
  _Meter(LibrarySnapshot from, this._onProgress)
      : _count = from.files.length,
        _total = from.files.values.fold(0, (sum, file) => sum + file.sizeBytes),
        _titles = {for (final track in from.bundle.tracks) track.id: track.title};

  final int _count;
  final int _total;
  final Map<int, String> _titles;
  final void Function(NearbyProgress)? _onProgress;

  var _done = 0;
  var _before = 0;
  var inThisSong = 0;
  String? _title;

  void at(int id, int bytes) {
    _title = _titles[id];
    inThisSong = bytes;
    _tell();
  }

  void add(int bytes) {
    inThisSong += bytes;
    _tell();
  }

  void next(SongFile file) {
    _done++;
    _before += file.sizeBytes;
    inThisSong = 0;
    _tell();
  }

  void _tell() =>
      _onProgress?.call((songs: _done, ofSongs: _count, bytes: _before + inThisSong, ofBytes: _total, title: _title));
}
