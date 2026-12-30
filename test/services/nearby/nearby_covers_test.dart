import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/nearby/bundle_subset.dart';
import 'package:marmelade/data/nearby/incoming_songs.dart';
import 'package:marmelade/data/nearby/library_comparison.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/nearby_machine.dart';

/// An old backup on the phone: the songs of the PC, in files with no picture
/// inside. Everything here is read from real MP3 files by a scan.
void main() {
  late Directory root;
  late NearbyMachine pc;
  late NearbyMachine phone;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_covers_');
    pc = await NearbyMachine.create(root, 'pc');
    phone = await NearbyMachine.create(root, 'phone');
    await pc.server.start(port: 0);
  });
  tearDown(() async {
    await pc.close();
    await phone.close();
    root.deleteSync(recursive: true);
  });

  void put(NearbyMachine on, String path, List<int> bytes) => File(p.join(on.folder.path, path))
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  /// What "Update the details on both" does for the phone.
  Future<(LibraryComparison, IncomingResult)> update() async {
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
    final client = NearbyClient.paired(device(pc), host: '127.0.0.1', port: pc.server.port, me: phone.intro);
    addTearDown(client.close);
    final there = await client.library();
    final comparison = LibraryComparison.of(await phone.snapshot(), there);
    final both = LibrarySnapshot(bundle: bundleFor(there.bundle, comparison.pairs.keys.toSet()), files: const {});
    return (comparison, await client.fetch(await phone.receive(both, phone.devices['pc']!)));
  }

  Future<List<int?>> covers() async => [for (final a in await phone.db.select(phone.db.albums).get()) a.imageId];

  test('the same songs without the picture inside get it from the other device', () async {
    put(pc, 'Making Waves/01.mp3', mp3(1, 'One', picture: true));
    put(pc, 'Making Waves/02.mp3', mp3(2, 'Two', picture: true));
    put(phone, 'Backup/old 1.mp3', mp3(1, 'One'));
    put(phone, 'Backup/old 2.mp3', mp3(2, 'Two'));
    await pc.scan();
    await phone.scan();
    expect(await covers(), [null]);
    final before = File(p.join(phone.folder.path, 'Backup/old 1.mp3')).readAsBytesSync();

    final (comparison, result) = await update();
    expect(comparison.pairs, hasLength(2));
    expect([...comparison.onlyHere, ...comparison.onlyThere], isEmpty);
    expect((result.songs, result.albums), (0, 1));
    expect(await covers(), [isNotNull]);
    expect(File(p.join(phone.folder.path, 'Backup/old 1.mp3')).readAsBytesSync(), before);

    await phone.scan();
    expect(await covers(), [isNotNull]);
  });

  test('the same songs in another encoding do too', () async {
    put(pc, 'Making Waves/01.mp3', mp3(1, 'One', picture: true));
    put(phone, 'Backup/old 1.mp3', mp3(77, 'One'));
    await pc.scan();
    await phone.scan();

    final (comparison, _) = await update();
    expect(comparison.pairs, hasLength(1));
    expect([...comparison.onlyHere, ...comparison.onlyThere], isEmpty);
    expect(await covers(), [isNotNull]);
  });

  test('an album with the same songs under another name gets it too', () async {
    for (final n in [1, 2]) {
      put(pc, 'Making Waves/$n.mp3', mp3(n, 'Song $n', picture: true));
      put(phone, 'Backup/$n.mp3', mp3(n, 'Song $n', album: 'Making Waves (Deluxe)'));
    }
    await pc.scan();
    await phone.scan();
    await update();
    expect(await covers(), [isNotNull]);
    expect((await phone.db.select(phone.db.albums).get()).single.title, 'Making Waves (Deluxe)');
  });

  test('one song in common does not make a single the album it is from', () async {
    put(pc, 'One/1.mp3', mp3(1, 'One', album: 'One (Single)', picture: true));
    put(phone, 'Backup/1.mp3', mp3(1, 'One'));
    await pc.scan();
    await phone.scan();
    await update();
    expect(await covers(), [null], reason: 'neither a wrong cover nor an empty album');
  });

  test('a cover that is here already stays', () async {
    put(pc, 'Making Waves/1.mp3', mp3(1, 'One', picture: true));
    put(phone, 'Backup/1.mp3', mp3(1, 'One', picture: true, other: true));
    await pc.scan();
    await phone.scan();
    final before = await covers();
    expect(before, [isNotNull]);
    await update();
    expect(await covers(), before);
  });
}

/// Two seconds of MP3 frames with noise in them, and an ID3 tag before them.
List<int> mp3(int seed, String title, {String album = 'Making Waves', bool picture = false, bool other = false}) {
  final random = Random(seed);
  List<int> frame(String id, List<int> body) => [
        ...ascii.encode(id),
        for (final shift in [24, 16, 8, 0]) (body.length >> shift) & 0xff,
        0,
        0,
        ...body,
      ];
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );
  final frames = [
    ...frame('TIT2', [3, ...utf8.encode(title)]),
    ...frame('TPE1', [3, ...utf8.encode('Tchami')]),
    ...frame('TALB', [3, ...utf8.encode(album)]),
    if (picture) ...frame('APIC', [0, ...ascii.encode('image/png'), 0, 3, 0, ...png, if (other) 0]),
  ];
  return [
    ...ascii.encode('ID3'),
    3,
    0,
    0,
    for (final shift in [21, 14, 7, 0]) (frames.length >> shift) & 0x7f,
    ...frames,
    for (var i = 0; i < 80; i++) ...[0xff, 0xfb, 0x90, 0x64, for (var j = 0; j < 413; j++) random.nextInt(128)],
  ];
}
