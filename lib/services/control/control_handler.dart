import 'dart:async';
import 'dart:convert';

import 'package:marmelade_control/marmelade_control.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import 'client_names.dart';
import 'control_backend.dart';

/// Who may call, and what they may do -- everything the handler needs to
/// know about the app's settings, and nothing that could change them.
///
/// Every field is a getter rather than a value so a regenerated token or a
/// changed policy applies to the very next request without rebuilding the
/// handler. There is deliberately no setter anywhere on this path: no route
/// can change the token, the port or the policy.
class ControlGate {
  const ControlGate({
    required this.token,
    required this.port,
    required this.policy,
    this.isClosing = _never,
    this.onRequest,
  });

  final String Function() token;

  /// The port the server listens on, for the Host check.
  final int Function() port;
  final TierPolicy Function(PolicyTier tier) policy;

  /// True once the server has begun to stop. Requests then get 503 and never
  /// reach the backend -- the database may be closing behind it.
  final bool Function() isClosing;

  /// Told about every authorised request, with the client's self-chosen name
  /// (from [clientHeader]) when it gave one.
  final void Function(String? client)? onRequest;

  static bool _never() => false;
}

/// Builds the API as one shelf [Handler]: no socket, no server.
///
/// That is the transport boundary. The local server wraps this in an
/// `HttpServer` on 127.0.0.1; a test calls it with a `Request` directly; a
/// later remote transport would wrap it again with its own authentication.
/// [events], when given, serves `/v1/events` behind the same gate.
Handler buildControlHandler(
  ControlBackend backend,
  ControlGate gate, {
  Handler? events,
  void Function(Object error, StackTrace stack)? onError,
}) {
  final router = Router(notFoundHandler: _notFound);
  final api = _Api(backend, gate);

  router.get('$apiPrefix/info', api.info);
  router.get('$apiPrefix/search', api.search);
  router.get('$apiPrefix/artists/<id|[0-9]+>', api.artist);
  router.get('$apiPrefix/artists/<id|[0-9]+>/tracks', api.artistTracks);
  router.get('$apiPrefix/artists/<id|[0-9]+>/albums', api.artistAlbums);
  router.get('$apiPrefix/albums/<id|[0-9]+>', api.album);
  router.get('$apiPrefix/tracks/<id|[0-9]+>', api.track);
  router.get('$apiPrefix/tracks/<id|[0-9]+>/lyrics', api.lyrics);
  router.get('$apiPrefix/copyrights/<id|[0-9]+>', api.copyright);
  router.get('$apiPrefix/parts/<id|[0-9]+>', api.part);
  router.get('$apiPrefix/versions/suggestions', api.versionSuggestions);
  router.get('$apiPrefix/versions/<id|[0-9]+>', api.versions);
  router.get('$apiPrefix/playlists', api.playlists);
  router.get('$apiPrefix/playlists/<id|[0-9]+>', api.playlist);
  router.get('$apiPrefix/tags', api.tags);
  router.get('$apiPrefix/tags/<id|[0-9]+>', api.tag);
  router.get('$apiPrefix/player', api.player);
  router.get('$apiPrefix/queue', api.queue);
  router.post('$apiPrefix/player/play', api.play);
  router.post('$apiPrefix/player/seek', api.seek);
  router.post('$apiPrefix/player/volume', api.volume);
  router.post('$apiPrefix/player/repeat', api.repeat);
  router.post('$apiPrefix/player/shuffle', api.shuffle);
  router.post('$apiPrefix/player/<command>', api.command);
  router.post('$apiPrefix/queue/remove', api.queueRemove);
  router.post('$apiPrefix/queue/move', api.queueMove);
  router.post('$apiPrefix/queue/clear', api.queueClear);
  router.get('$apiPrefix/operations', api.operations);
  router.post('$apiPrefix/changes', api.submitChange);
  router.get('$apiPrefix/changes', api.changes);
  router.get('$apiPrefix/changes/<id|[0-9]+>', api.change);
  router.post('$apiPrefix/changes/<id|[0-9]+>/withdraw', api.withdrawChange);
  if (events != null) router.get('$apiPrefix/events', events);

  return const Pipeline()
      .addMiddleware(_errors(onError))
      .addMiddleware(_gate(gate))
      .addHandler(router.call);
}

// ------------------------------------------------------------------- gate

Middleware _gate(ControlGate gate) => (inner) => (request) {
      // A browser always sends Origin on a cross-site request, and on the
      // WebSocket upgrade. No legitimate client of this API is a web page,
      // so its presence alone is the refusal: this is what stops a site the
      // person happens to have open from driving their music player.
      if (request.headers.containsKey('origin')) {
        return _error(const ControlError(403, ErrorCodes.forbiddenOrigin,
            'Requests from web pages are not accepted.'));
      }
      // DNS rebinding: a page on evil.example whose name now resolves to
      // 127.0.0.1 reaches this port with Host: evil.example. Only the literal
      // address, on this port, is the app.
      final host = request.headers['host'];
      if (host != '127.0.0.1:${gate.port()}') {
        return _error(const ControlError(421, ErrorCodes.badHost,
            'Connect to 127.0.0.1 on the port in the discovery file.'));
      }
      if (!_sameToken(_bearer(request), gate.token())) {
        return _error(const ControlError(401, ErrorCodes.unauthorized,
            'Missing or wrong token. Read it from the discovery file.'));
      }
      if (gate.isClosing()) {
        return _error(const ControlError.unavailable('marmelade is closing.'));
      }
      gate.onRequest?.call(request.headers[clientHeader]);
      return inner(request);
    };

String? _bearer(Request request) {
  final header = request.headers['authorization'];
  if (header == null) return null;
  const prefix = 'bearer ';
  if (header.length <= prefix.length ||
      header.substring(0, prefix.length).toLowerCase() != prefix) {
    return null;
  }
  return header.substring(prefix.length).trim();
}

/// Compares without stopping at the first difference, so the time taken does
/// not say how much of a guess was right.
bool _sameToken(String? given, String expected) {
  if (given == null || expected.isEmpty) return false;
  final a = utf8.encode(given);
  final b = utf8.encode(expected);
  var diff = a.length ^ b.length;
  for (var i = 0; i < b.length; i++) {
    diff |= (i < a.length ? a[i] : 0) ^ b[i];
  }
  return diff == 0;
}

Middleware _errors(void Function(Object, StackTrace)? onError) =>
    (inner) => (request) async {
          try {
            return await inner(request);
          } on HijackException {
            // The WebSocket upgrade taking the connection over: not an error,
            // and shelf's server needs to see it.
            rethrow;
          } on ControlError catch (e) {
            return _error(e);
          } on FormatException catch (e) {
            return _error(ControlError.badRequest(e.message));
          } catch (e, stack) {
            onError?.call(e, stack);
            return _error(const ControlError(
                500, ErrorCodes.internal, 'Something went wrong in marmelade.'));
          }
        };

// ------------------------------------------------------------------ routes

class _Api {
  _Api(this.backend, this.gate);

  final ControlBackend backend;
  final ControlGate gate;

  Future<Response> info(Request request) async => _json(InfoDto(
        appVersion: backend.appVersion,
        mode: backend.buildMode,
        capabilities: [
          Capabilities.libraryRead,
          Capabilities.playerControl,
          Capabilities.events,
          Capabilities.queueEdit,
          if (backend.operations.isNotEmpty) Capabilities.edits,
        ],
        policy: {for (final tier in PolicyTier.values) tier: gate.policy(tier)},
      ).toJson());

  Future<Response> search(Request request) async {
    final params = request.url.queryParameters;
    final query = params['q']?.trim() ?? '';
    if (query.isEmpty) {
      throw const ControlError.badRequest('q is required');
    }
    // Kinds this build does not know are skipped rather than refused: a newer
    // client asking for something new still gets everything else.
    final kinds = params['kinds'] == null
        ? null
        : {
            for (final name in params['kinds']!.split(','))
              ?RefKind.tryParse(name.trim()),
          };
    final perKind = _int(params, 'limit', fallback: 10, min: 1, max: 50);
    final result = await backend.search(
      query,
      kinds: kinds == null || kinds.isEmpty ? null : kinds,
      perKind: perKind,
    );
    return _json(result.toJson());
  }

  Future<Response> artist(Request request, String id) async =>
      _found(await backend.artist(int.parse(id)), 'artist:$id',
          (a) => a.toJson());

  Future<Response> artistTracks(Request request, String id) async {
    final (offset, limit) = _paging(request);
    return _found(
      await backend.artistTracks(int.parse(id), offset: offset, limit: limit),
      'artist:$id',
      (page) => page.toJson((t) => t.toJson()),
    );
  }

  Future<Response> artistAlbums(Request request, String id) async {
    final (offset, limit) = _paging(request);
    return _found(
      await backend.artistAlbums(int.parse(id), offset: offset, limit: limit),
      'artist:$id',
      (page) => page.toJson((a) => a.toJson()),
    );
  }

  Future<Response> album(Request request, String id) async =>
      _found(await backend.album(int.parse(id)), 'album:$id', (a) => a.toJson());

  Future<Response> track(Request request, String id) async =>
      _found(await backend.track(int.parse(id)), 'track:$id', (t) => t.toJson());

  Future<Response> lyrics(Request request, String id) async => _found(
      await backend.lyrics(int.parse(id)),
      'track:$id',
      (docs) => {
            'track': 'track:$id',
            'documents': [for (final d in docs) d.toJson()],
          });

  Future<Response> copyright(Request request, String id) async => _found(
      await backend.copyright(int.parse(id)), 'copyright:$id', (c) => c.toJson());

  Future<Response> part(Request request, String id) async =>
      _found(await backend.part(int.parse(id)), 'part:$id', (p) => p.toJson());

  Future<Response> versions(Request request, String id) async =>
      _found(await backend.versions(int.parse(id)), 'versions:$id', (v) => v.toJson());

  Future<Response> versionSuggestions(Request request) async {
    final params = request.url.queryParameters;
    final scopeText = params['scope'];
    final scope = scopeText == null || scopeText.isEmpty ? null : Ref.tryParse(scopeText);
    if (scopeText != null && scopeText.isNotEmpty && scope == null) {
      throw const ControlError.badRequest('scope must be a ref like "album:12".');
    }
    final limit = _int(params, 'limit', fallback: 50, min: 1, max: 200);
    final (suggestions, truncated) = await backend.versionSuggestions(scope: scope, limit: limit);
    return _json({
      'suggestions': [for (final s in suggestions) s.toJson()],
      'truncated': truncated,
    });
  }

  Future<Response> playlists(Request request) async => _json({
        'playlists': [for (final p in await backend.playlists()) p.toJson()],
      });

  Future<Response> playlist(Request request, String id) async {
    final (offset, limit) = _paging(request);
    return _found(await backend.playlist(int.parse(id), offset: offset, limit: limit), 'playlist:$id', (p) => p.toJson());
  }

  Future<Response> tags(Request request) async => _json({
        'tags': [for (final t in await backend.tags()) t.toJson()],
      });

  Future<Response> tag(Request request, String id) async {
    final (offset, limit) = _paging(request);
    return _found(await backend.tag(int.parse(id), offset: offset, limit: limit), 'tag:$id', (t) => t.toJson());
  }

  Future<Response> player(Request request) async =>
      _json((await backend.player()).toJson());

  Future<Response> queue(Request request) async {
    final (offset, limit) = _paging(request);
    final page = await backend.queue(offset: offset, limit: limit);
    return _json(page.toJson((e) => e.toJson()));
  }

  // Every route below changes playback, so every one is behind the playback
  // policy. The check is here, in the app, so no client can skip it.

  void _mayControl() {
    if (gate.policy(PolicyTier.playback) != TierPolicy.apply) {
      throw const ControlError(
        403,
        ErrorCodes.policyDenied,
        'Playback control is off. It can be turned on in marmelade, under '
        'Settings > Connections > What apps may do.',
        details: {'tier': 'playback'},
      );
    }
  }

  Future<Response> _afterwards() async => _json((await backend.player()).toJson());

  // Edits. Whether one is applied, kept for review or refused is decided in
  // the backend, against the policy; nothing here can change that policy, and
  // there is no route that approves a change -- only the person can, in the
  // app.

  Future<Response> operations(Request request) async => _json({
        'operations': [for (final op in backend.operations) op.toJson()],
      });

  Future<Response> submitChange(Request request) async {
    final body = await _body(request);
    final change = await backend.submitChange(
      ChangeRequest.parse(body),
      client: clientDisplayName(request.headers[clientHeader]),
    );
    // 202 for a change waiting on the person; a preview is a plain answer.
    final waiting = change.status == ChangeStatus.pending && change.id != 0;
    return _json({'change': change.toJson()}, status: waiting ? 202 : 200);
  }

  Future<Response> changes(Request request) async {
    final (offset, limit) = _paging(request);
    final statusText = request.url.queryParameters['status'];
    final status = statusText == null ? null : ChangeStatus.tryParse(statusText);
    if (statusText != null && status == null) {
      throw ControlError.badRequest('status must be one of '
          '${ChangeStatus.values.map((s) => s.name).join(', ')}');
    }
    final page = await backend.changes(status: status, offset: offset, limit: limit);
    return _json(page.toJson((c) => c.toJson()));
  }

  Future<Response> change(Request request, String id) async =>
      _found(await backend.change(int.parse(id)), 'change $id', (c) => {'change': c.toJson()});

  Future<Response> withdrawChange(Request request, String id) async {
    final change = await backend.withdrawChange(
      int.parse(id),
      client: clientDisplayName(request.headers[clientHeader]),
    );
    return _json({'change': change.toJson()});
  }

  Future<Response> command(Request request, String name) async {
    final command =
        PlayerCommand.values.where((c) => c.name == name).firstOrNull;
    if (command == null) return _notFound(request);
    _mayControl();
    await backend.command(command);
    return _afterwards();
  }

  Future<Response> seek(Request request) async {
    _mayControl();
    final body = await _body(request);
    final ms = body['positionMs'];
    if (ms is! int || ms < 0) {
      throw const ControlError.badRequest('positionMs must be a whole number of milliseconds, 0 or more');
    }
    await backend.seek(Duration(milliseconds: ms));
    return _afterwards();
  }

  Future<Response> volume(Request request) async {
    _mayControl();
    final body = await _body(request);
    final volume = body['volume'];
    if (volume is! num || volume < 0 || volume > 1) {
      throw const ControlError.badRequest('volume must be between 0 and 1');
    }
    await backend.setVolume(volume.toDouble());
    return _afterwards();
  }

  Future<Response> repeat(Request request) async {
    _mayControl();
    final mode = (await _body(request))['mode'];
    if (mode is! String) {
      throw const ControlError.badRequest('mode must be off, all or one');
    }
    await backend.setRepeat(mode);
    return _afterwards();
  }

  Future<Response> shuffle(Request request) async {
    _mayControl();
    final on = (await _body(request))['on'];
    if (on is! bool) throw const ControlError.badRequest('on must be true or false');
    await backend.setShuffle(on);
    return _afterwards();
  }

  Future<Response> queueRemove(Request request) async {
    _mayControl();
    final index = (await _body(request))['index'];
    if (index is! int) throw const ControlError.badRequest('index must be a whole number');
    await backend.queueRemove(index);
    return _afterwards();
  }

  Future<Response> queueMove(Request request) async {
    _mayControl();
    final body = await _body(request);
    final from = body['from'];
    final to = body['to'];
    if (from is! int || to is! int) throw const ControlError.badRequest('from and to must be whole numbers');
    await backend.queueMove(from, to);
    return _afterwards();
  }

  Future<Response> queueClear(Request request) async {
    _mayControl();
    await backend.queueClear();
    return _afterwards();
  }

  Future<Response> play(Request request) async {
    _mayControl();
    final body = await _body(request);
    final items = body['items'];
    if (items is! List || items.isEmpty) {
      throw const ControlError.badRequest('items must be a list of refs, like ["album:3"]');
    }
    final refs = [for (final item in items) Ref.parse(item)];
    final mode = body['mode'] == null
        ? PlayMode.replace
        : PlayMode.tryParse(body['mode']) ??
            (throw const ControlError.badRequest('mode must be replace, next or append'));
    final start = body['start'] ?? 0;
    if (start is! int) throw const ControlError.badRequest('start must be a whole number');
    await backend.play(refs, mode: mode, start: start);
    return _afterwards();
  }
}

// --------------------------------------------------------------- plumbing

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

Response _json(Object? body, {int status = 200}) =>
    Response(status, body: jsonEncode(body), headers: _jsonHeaders);

Response _error(ControlError error) => _json(
      ErrorDto(error.code, error.message, details: error.details).toJson(),
      status: error.status,
    );

Response _notFound(Request request) => _error(ControlError.notFound(
    'No route ${request.method} /${request.url.path}. See GET $apiPrefix/info.'));

Response _found<T>(T? value, String what, Object? Function(T) toJson) =>
    value == null
        ? _error(ControlError.notFound('No $what'))
        : _json(toJson(value));

(int, int) _paging(Request request) {
  final params = request.url.queryParameters;
  return (
    _int(params, 'offset', fallback: 0, min: 0, max: 1 << 31),
    _int(params, 'limit',
        fallback: PageDto.defaultLimit, min: 1, max: PageDto.maxLimit),
  );
}

int _int(
  Map<String, String> params,
  String name, {
  required int fallback,
  required int min,
  required int max,
}) {
  final text = params[name];
  if (text == null || text.isEmpty) return fallback;
  final value = int.tryParse(text);
  if (value == null || value < min || value > max) {
    throw ControlError.badRequest('$name must be a whole number from $min to $max');
  }
  return value;
}

/// The JSON object in the body; an empty body is an empty object.
Future<Map<String, Object?>> _body(Request request) async {
  final text = await request.readAsString();
  if (text.trim().isEmpty) return const {};
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const ControlError.badRequest('The body is not valid JSON.');
  }
  if (decoded is! Map<String, Object?>) {
    throw const ControlError.badRequest('The body must be a JSON object.');
  }
  return decoded;
}
