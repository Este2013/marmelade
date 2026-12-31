import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/nearby/bundle_subset.dart';
import 'package:marmelade/data/nearby/library_comparison.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_links.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/fake_links.dart';
import '../../support/nearby_machine.dart';

/// Two devices with nothing between them but one slow connection at a time.
void main() {
  late Directory root;
  late NearbyMachine phone;
  late NearbyMachine pc;
  late SlowWay way;
  late NearbyClient client;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_slow_');
    phone = await NearbyMachine.create(root, 'phone');
    pc = await NearbyMachine.create(root, 'pc');
    await pc.server.start(port: 0);
    way = await SlowWay.to(() => pc.server.port);
    final secret = Pairing.newNonce();
    PairedDevice device(NearbyMachine m) => PairedDevice(
          id: m.name,
          name: m.name,
          platform: 'test',
          fingerprint: m.certificate.fingerprint,
          secret: secret,
          isMine: true,
        );
    pc.devices['phone'] = device(phone);
    phone.devices['pc'] = device(pc);
    client = NearbyClient.paired(device(pc), host: '127.0.0.1', port: way.port, me: phone.intro, isSlow: true);
  });
  tearDown(() async {
    client.close();
    await way.close();
    await phone.close();
    await pc.close();
    root.deleteSync(recursive: true);
  });

  List<int> read(NearbyMachine machine, String path) =>
      File(p.joinAll([machine.folder.path, ...path.split('/')])).readAsBytesSync();

  LibrarySnapshot only(LibrarySnapshot all, Iterable<int> ids) => LibrarySnapshot(
        bundle: bundleFor(all.bundle, ids.toSet(), personal: true),
        files: {for (final id in ids) id: all.files[id]!},
      );

  test('pairs through it', () async {
    final stranger = NearbyClient.stranger(host: '127.0.0.1', port: way.port, me: phone.intro, isSlow: true);
    addTearDown(stranger.close);
    expect((await stranger.hello()).name, 'pc');
    final paired = await stranger.pair((them, code) async {
      expect(await pc.requests.single.code, code);
      pc.requests.single.accept(isMine: true);
      return (isMine: true);
    });
    expect(paired.fingerprint, pc.certificate.fingerprint, reason: 'it is the PC itself, not what is in between');
  });

  test('copies both ways over one connection, and goes on after it was cut', () async {
    for (final seed in [1, 2, 3]) {
      await pc.describe(await pc.addSong('album/$seed.wav', seed: seed, bytes: 900000),
          title: 'Song $seed', artist: 'A', album: 'B');
    }
    await phone.describe(await phone.addSong('mine.wav', seed: 9, bytes: 900000), title: 'Mine', artist: 'Me', album: 'C');

    final there = await client.library();
    final here = await phone.snapshot();
    final found = LibraryComparison.of(here, there);
    expect((found.onlyThere.length, found.onlyHere.length), (3, 1));

    var cut = false;
    final got = await client.fetch(
      await phone.receive(only(there, [for (final t in found.onlyThere) t.id]), phone.devices['pc']!),
      onProgress: (progress) {
        if (cut || progress.bytes < 1200000) return;
        cut = true;
        way.cut();
      },
    );
    expect((got.songs, cut), (3, true));
    final sent = await client.send(only(here, [for (final t in found.onlyHere) t.id]), artwork: phone.artwork);
    expect(sent.songs, 1);
    for (final seed in [1, 2, 3]) {
      expect(
        phone.folder.path.isNotEmpty &&
            Directory(phone.folder.path)
                .listSync(recursive: true)
                .whereType<File>()
                .any((f) => _same(f.readAsBytesSync(), read(pc, 'album/$seed.wav'))),
        isTrue,
      );
    }
    expect(way.connections, lessThan(5), reason: 'one is used for as long as it lasts');
  });

  test('pictures asked for together wait for each other', () async {
    await pc.addSong('a.wav');
    await client.library();
    await Future.wait([for (var i = 0; i < 6; i++) client.picture('nothing$i').catchError((Object _) => null)])
        .timeout(const Duration(seconds: 20));
    expect(way.connections, lessThan(4));
  });

  test('a network of its own is written the way cameras read it', () {
    expect(const OwnWifi(name: r'My;net\work', password: 'a:b"c').code, r'WIFI:T:WPA;S:My\;net\\work;P:a\:b\"c;;');
    expect(const OwnWifi(name: 'Open', password: '').code, 'WIFI:T:nopass;S:Open;;');
  });
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
