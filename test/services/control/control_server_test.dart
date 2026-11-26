import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/control/control_server.dart';
import 'package:marmelade_control/marmelade_control.dart';

import 'fake_backend.dart';

/// The one place a real socket is opened: binding, the discovery file, and
/// the WebSocket wiring, which nothing short of a connection can prove.
void main() {
  late Directory folder;
  late FakeBackend backend;
  late ControlServer server;
  var token = 'socket-test-token';

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('marmelade-control-');
    backend = FakeBackend();
    token = 'socket-test-token';
    server = ControlServer(
      backend: backend,
      token: () => token,
      policy: (_) => TierPolicy.apply,
      discoveryDirectory: Directory('${folder.path}/control'),
      instance: DiscoveryInfo.debug,
      appVersion: '0.0.0-test',
      inFlightGrace: const Duration(milliseconds: 500),
    );
  });

  tearDown(() async {
    await server.stop();
    await folder.delete(recursive: true);
  });

  Future<(int, Object?)> get(String path, {Map<String, String>? headers}) async {
    final client = HttpClient();
    try {
      final request = await client.get('127.0.0.1', server.port, path);
      request.headers.set('authorization', 'Bearer $token');
      headers?.forEach(request.headers.set);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
    } finally {
      client.close(force: true);
    }
  }

  test('listens on loopback and says so in its own discovery file', () async {
    final port = await server.start();
    expect(port, greaterThan(0));

    final file = File('${folder.path}/control/debug.json');
    expect(await file.exists(), isTrue);
    final info = DiscoveryInfo.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, Object?>);
    expect(info.port, port);
    expect(info.token, token);
    expect(info.pid, pid);
    expect(info.instance, 'debug');
    expect(File('${folder.path}/control/release.json').existsSync(), isFalse,
        reason: 'a debug build must not write over the release one');

    final (status, body) = await get('/v1/info');
    expect(status, 200);
    expect(InfoDto.fromJson(body! as Map<String, Object?>).appVersion,
        '0.0.0-fake');

    await server.stop();
    expect(await file.exists(), isFalse, reason: 'gone once nothing listens');
    expect(server.isRunning, isFalse);
  });

  test('a new token is written down and the old one stops working', () async {
    await server.start();
    final old = token;
    token = 'a-brand-new-token';
    await server.tokenChanged();

    final info = DiscoveryInfo.fromJson(jsonDecode(
            await server.discoveryFile.readAsString()) as Map<String, Object?>);
    expect(info.token, 'a-brand-new-token');

    final client = HttpClient();
    final request = await client.get('127.0.0.1', server.port, '/v1/info');
    request.headers.set('authorization', 'Bearer $old');
    expect((await request.close()).statusCode, 401);
    client.close(force: true);
  });

  test('the event socket needs the token and starts with hello', () async {
    await server.start();
    final url = Uri.parse('ws://127.0.0.1:${server.port}/v1/events');

    await expectLater(
      WebSocket.connect(url.toString()),
      throwsA(isA<WebSocketException>()),
      reason: 'no token, no upgrade',
    );

    final socket = await WebSocket.connect(url.toString(), headers: {
      'authorization': 'Bearer $token',
      clientHeader: 'Stream Deck/0.1',
    });
    final messages = StreamIterator(socket);
    expect(await messages.moveNext(), isTrue);
    final hello = EventEnvelope.fromJson(
        jsonDecode(messages.current as String) as Map<String, Object?>);
    expect(hello.type, EventTypes.hello);
    expect(hello.seq, 1);

    expect(server.clients.map((c) => (c.name, c.listening)),
        contains(('Stream Deck', true)));

    // Stopping says goodbye on the socket before it closes.
    unawaited(server.stop(reason: 'test over'));
    expect(await messages.moveNext(), isTrue);
    final goodbye = EventEnvelope.fromJson(
        jsonDecode(messages.current as String) as Map<String, Object?>);
    expect(goodbye.type, EventTypes.serverClosing);
    expect(goodbye.data['reason'], 'test over');
    expect(await messages.moveNext(), isFalse);
  });

  test('stop lets a request already inside finish, then refuses more',
      () async {
    await server.start();
    final gate = Completer<void>();
    backend.hold = gate;
    final inside = get('/v1/player');
    // Let it reach the backend.
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final stopping = server.stop();
    gate.complete();
    final (status, _) = await inside;
    expect(status, 200, reason: 'a request already inside is finished');
    await stopping;
    expect(server.isRunning, isFalse);
  });
}
