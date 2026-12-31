import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_discovery.dart';

/// On the loopback network, where the last device to listen is the only one that
/// hears a call. That is the hard case: the other has to learn from the answer.
void main() {
  late int port;
  final all = <NearbyDiscovery>[];

  setUp(() async {
    final probe = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = probe.port;
    probe.close();
  });
  tearDown(() {
    for (final discovery in all) {
      discovery.stop();
    }
    all.clear();
  });

  Future<List<List<FoundDevice>>> device(String name, int server) async {
    final heard = <List<FoundDevice>>[];
    final discovery = NearbyDiscovery(
      me: DeviceIntro(id: name, name: name, platform: 'test', fingerprint: 'f$name'),
      port: server,
      listenOn: port,
      every: const Duration(milliseconds: 60),
      interfaces: () async => [InternetAddress.loopbackIPv4],
      onChange: heard.add,
    );
    all.add(discovery);
    await discovery.start();
    return heard;
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  test('two devices find each other, and not themselves', () async {
    final phone = await device('phone', 1001);
    final pc = await device('pc', 1002);
    await until(() => phone.isNotEmpty && pc.isNotEmpty);
    expect(phone.last.single.intro.name, 'pc');
    expect(phone.last.single.port, 1002);
    expect(pc.last.single.intro.fingerprint, 'fphone');
    expect(pc.last.single.port, 1001);
  });

  test('a device that leaves is dropped', () async {
    final phone = await device('phone', 1001);
    await device('pc', 1002);
    await until(() => phone.isNotEmpty);
    all.last.stop();
    await until(() => phone.last.isEmpty);
  });

  test('what others send to the port is passed over', () async {
    final phone = await device('phone', 1001);
    final stranger = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    for (final junk in ['', 'hello', '[]', '{"marmelade":1}', '{"marmelade":99,"type":"here"}']) {
      stranger.send(junk.codeUnits, InternetAddress.loopbackIPv4, port);
    }
    stranger.send([0xff, 0xfe, 0x00], InternetAddress.loopbackIPv4, port);
    final pc = await device('pc', 1002);
    await until(() => phone.isNotEmpty && pc.isNotEmpty);
    expect(phone.last.single.intro.name, 'pc');
    stranger.close();
  });
}
