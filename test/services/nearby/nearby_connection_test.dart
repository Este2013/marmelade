import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/nearby/bundle_subset.dart';
import 'package:marmelade/data/nearby/library_comparison.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_protocol.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/nearby_machine.dart';

/// Two devices, with a library, a music folder and a certificate each, talking
/// over a real encrypted connection on this computer.
void main() {
  late Directory root;
  late NearbyMachine pc;
  late NearbyMachine phone;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_nearby_');
    pc = await NearbyMachine.create(root, 'pc');
    phone = await NearbyMachine.create(root, 'phone');
    await pc.server.start(port: 0);
  });
  tearDown(() async {
    await pc.close();
    await phone.close();
    root.deleteSync(recursive: true);
  });

  /// Pairs without the two people.
  NearbyClient connect({bool isMine = true, int? port}) {
    final secret = Pairing.newNonce();
    PairedDevice device(NearbyMachine m) => PairedDevice(
          id: m.name,
          name: m.name,
          platform: 'test',
          fingerprint: m.certificate.fingerprint,
          secret: secret,
          isMine: isMine,
        );
    pc.devices['phone'] = device(phone);
    phone.devices['pc'] = device(pc);
    final client = NearbyClient.paired(device(pc), host: '127.0.0.1', port: port ?? pc.server.port, me: phone.intro);
    addTearDown(client.close);
    return client;
  }

  LibrarySnapshot only(LibrarySnapshot all, Set<int> send, {Set<int> details = const {}}) => LibrarySnapshot(
        bundle: bundleFor(all.bundle, {...send, ...details}),
        files: {for (final id in send) id: all.files[id]!},
      );

  Matcher fails(NearbyProblem problem) =>
      throwsA(isA<NearbyException>().having((e) => e.problem, 'problem', problem));

  group('pairing', () {
    late NearbyClient stranger;
    setUp(() {
      stranger = NearbyClient.stranger(host: '127.0.0.1', port: pc.server.port, me: phone.intro);
      addTearDown(stranger.close);
    });

    test('both show the same digits, and know each other afterwards', () async {
      String? shownOnPhone;
      final paired = await stranger.pair((them, code) async {
        shownOnPhone = code;
        final asked = pc.requests.single;
        expect(them.name, 'pc');
        expect(asked.device.name, 'phone');
        expect(await asked.code, code);
        asked.accept(isMine: true);
        return (isMine: true);
      });
      expect(shownOnPhone, matches(r'^\d{6}$'));
      expect(paired.fingerprint, pc.certificate.fingerprint);
      expect(pc.devices['phone']!.secret, paired.secret);
      expect(pc.devices['phone']!.fingerprint, phone.certificate.fingerprint);

      final client = NearbyClient.paired(paired, host: '127.0.0.1', port: pc.server.port, me: phone.intro);
      addTearDown(client.close);
      expect((await client.library()).bundle.tracks, isEmpty);
    });

    test('a no on either side pairs nothing', () async {
      await expectLater(stranger.pair((_, _) async => null), fails(NearbyProblem.declined));
      await expectLater(
        stranger.pair((_, _) async {
          pc.requests.last.decline();
          return (isMine: true);
        }),
        fails(NearbyProblem.declined),
      );
      expect(pc.devices, isEmpty);
    });

    test('somebody in between shows different digits to each side', () {
      const a = DeviceIntro(id: 'a', name: 'a', platform: 't', fingerprint: 'fa');
      DeviceIntro b(String fingerprint) => DeviceIntro(id: 'b', name: 'b', platform: 't', fingerprint: fingerprint);
      String code(DeviceIntro asked) => Pairing.code(asking: a, asked: asked, askingNonce: '1', askedNonce: '2');
      expect(code(b('its own')), isNot(code(b('of the one in between'))));
      expect(code(b('its own')), code(b('its own')));
    });

    test('a stranger gets nothing', () async {
      await expectLater(stranger.library(), fails(NearbyProblem.notPaired));
    });
  });

  test('a paired device with another certificate is refused before anything is said', () async {
    connect();
    final known = phone.devices['pc']!;
    final impostor = NearbyClient.paired(
      PairedDevice(id: 'pc', name: 'pc', platform: 'test', fingerprint: 'f' * 64, secret: known.secret, isMine: true),
      host: '127.0.0.1',
      port: pc.server.port,
      me: phone.intro,
    );
    addTearDown(impostor.close);
    await expectLater(impostor.library(), fails(NearbyProblem.notTheSame));
  });

  test('a wrong secret is refused', () async {
    connect();
    pc.devices['phone'] = phone.devices['pc']!;
    final client = connect();
    pc.devices.clear();
    await expectLater(client.library(), fails(NearbyProblem.notPaired));
  });

  test('songs come over with everything about them, and look the same after a scan', () async {
    final first = await pc.addSong('Camellia/Album/01.wav', seed: 1);
    final second = await pc.addSong('Camellia/Album/02.wav', seed: 2);
    final other = await pc.addSong('Other/03.wav', seed: 3);
    await pc.describe(first, title: 'Exit This', artist: 'Camellia', album: 'Album');
    await pc.describe(second, title: 'Ghost', artist: 'Camellia', album: 'Album');
    await pc.describe(other, title: 'Elsewhere', artist: 'Somebody', album: 'Another');
    // A picture, a franchise, a heart, a rating and a playlist.
    final picture = await pc.art.putBytes(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    ));
    final image = await pc.db.customInsert(
      "INSERT INTO images (sha256, kind, role, mime_type, byte_size, stored_path, created_at) "
      "VALUES ('${picture!.sha256}', 'userProvided', 'front', 'image/png', ${picture.byteSize}, '${picture.storedPath}', 0)",
    );
    final franchise =
        await pc.db.into(pc.db.copyrights).insert(CopyrightsCompanion.insert(name: 'Muse Dash', nameKey: 'muse dash'));
    await pc.db.into(pc.db.copyrightParts).insert(CopyrightPartsCompanion.insert(copyrightId: franchise, name: 'Chapter 1'));
    await (pc.db.update(pc.db.tracks)..where((t) => t.id.equals(first))).write(TracksCompanion(
      rating: const Value(90),
      isFavorite: const Value(true),
      imageId: Value(image),
      copyrightId: Value(franchise),
    ));

    final client = connect();
    final there = await client.library();
    expect(there.bundle.tracks, hasLength(3));
    final comparison = LibraryComparison.of(await phone.snapshot(), there);
    expect(comparison.onlyThere, hasLength(3));

    final seen = <NearbyProgress>[];
    final songs = await phone.receive(only(there, {first, second}), phone.devices['pc']!);
    final result = await client.fetch(songs, onProgress: seen.add);
    expect((result.songs, result.failed), (2, 0));
    expect(seen.last.songs, 2);
    expect(seen.last.bytes, seen.last.ofBytes);

    final tracks = await phone.db.select(phone.db.tracks).get();
    expect(tracks.map((t) => t.title), unorderedEquals(['Exit This', 'Ghost']));
    final exit = tracks.firstWhere((t) => t.title == 'Exit This');
    expect((exit.rating, exit.isFavorite), (90, true));
    expect((await phone.db.select(phone.db.artists).get()).map((a) => a.name), ['Camellia'], reason: 'nobody it has no song of');
    expect((await phone.db.select(phone.db.albums).get()).map((a) => a.title), ['Album']);
    expect((await phone.db.select(phone.db.copyrights).get()).single.name, 'Muse Dash');
    expect(await phone.db.select(phone.db.copyrightParts).get(), isEmpty);
    expect((await phone.db.select(phone.db.images).get()).single.id, exit.imageId);
    expect(
      File(p.join(phone.folder.path, 'Camellia', 'Album', '01.wav')).readAsBytesSync(),
      File(p.join(pc.folder.path, 'Camellia', 'Album', '01.wav')).readAsBytesSync(),
    );

    expect((await phone.db.select(phone.db.libraryFolders).get()).single.trackedFileCount, 2);

    final outcome = await phone.scan();
    expect((outcome.filesAdded, outcome.filesUpdated, outcome.filesMissing), (0, 0, 0));
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(2));

    final after = LibraryComparison.of(await phone.snapshot(), await client.library());
    expect(after.onlyThere.map((t) => t.title), ['Elsewhere']);
    expect(after.onlyHere, isEmpty);
    expect(after.pairs, hasLength(2));
  });

  test('songs are sent the other way, and both learn about the ones they share', () async {
    final shared = await phone.addSong('shared.wav', seed: 1);
    final shareThere = await pc.addSong('elsewhere/shared.wav', seed: 1);
    final mine = await phone.addSong('mine.wav', seed: 2);
    await (phone.db.update(phone.db.tracks)..where((t) => t.id.equals(shared))).write(const TracksCompanion(rating: Value(80)));
    await (pc.db.update(pc.db.tracks)..where((t) => t.id.equals(shareThere))).write(const TracksCompanion(notes: Value('mine')));
    await phone.describe(mine, title: 'New', artist: 'A', album: 'B');

    final client = connect();
    final result = await client.send(only(await phone.snapshot(), {mine}, details: {shared}), artwork: phone.artwork);
    expect((result.songs, result.updated, result.failed), (1, 1, 0));
    final there = await pc.db.select(pc.db.tracks).get();
    expect(there, hasLength(2));
    final old = there.firstWhere((t) => t.id == shareThere);
    expect((old.rating, old.notes), (80, 'mine'));
    expect(there.firstWhere((t) => t.id != shareThere).title, 'New');
    expect(pc.results.single!.songs, 1);

    final back = await client.library();
    final songs = await phone.receive(only(back, {}, details: {for (final t in back.bundle.tracks) t.id}), phone.devices['pc']!);
    await client.fetch(songs);
    final here = await (phone.db.select(phone.db.tracks)..where((t) => t.id.equals(shared))).getSingle();
    expect((here.rating, here.notes), (80, 'mine'));
  });

  test("somebody else's device gets the songs and not what was made of them", () async {
    final id = await pc.addSong('one.wav');
    await pc.describe(id, title: 'One', artist: 'A', album: 'B');
    await pc.db.customStatement('UPDATE tracks SET rating = 90, is_favorite = 1, play_count = 7, notes = \'secret\'');
    await pc.db.customStatement('UPDATE artists SET is_favorite = 1, is_hidden = 1');
    final list = await pc.db.into(pc.db.playlists).insert(PlaylistsCompanion.insert(name: 'Mine', nameKey: 'mine'));
    await pc.db.into(pc.db.playlistItems).insert(PlaylistItemsCompanion.insert(playlistId: list, trackId: Value(id), position: 0));

    final client = connect(isMine: false);
    final there = await client.library();
    final track = there.bundle.tracks.single;
    expect((track.rating, track.isFavorite, track.playCount, track.notes), (null, false, 0, null));
    expect((there.bundle.artists.single.isFavorite, there.bundle.artists.single.isHidden), (false, false));
    expect(there.bundle.playlists, isEmpty);
  });

  test('a song that is known and has no file gets it back, with nothing lost', () async {
    await pc.addSong('one.wav');
    final here = await phone.addSong('one.wav');
    await (phone.db.update(phone.db.tracks)..where((t) => t.id.equals(here))).write(const TracksCompanion(playCount: Value(5)));
    File(p.join(phone.folder.path, 'one.wav')).deleteSync();
    await phone.scan();

    final client = connect();
    final there = await client.library();
    final missing = LibraryComparison.of(await phone.snapshot(), there).onlyThere;
    expect(missing, hasLength(1));
    await client.fetch(await phone.receive(only(there, {missing.single.id}), phone.devices['pc']!));
    final track = (await phone.db.select(phone.db.tracks).get()).single;
    expect((track.id, track.playCount), (here, 5));
    expect((await phone.db.select(phone.db.mediaFiles).get()).single.status.name, 'present');
  });

  test('a file of the same name that is something else is left alone', () async {
    final id = await pc.addSong('one.wav', seed: 1);
    await phone.addSong('one.wav', seed: 2);
    final before = File(p.join(phone.folder.path, 'one.wav')).readAsBytesSync();
    final client = connect();
    await client.fetch(await phone.receive(only(await client.library(), {id}), phone.devices['pc']!));
    expect(File(p.join(phone.folder.path, 'one.wav')).readAsBytesSync(), before);
    expect(File(p.join(phone.folder.path, 'one (2).wav')).existsSync(), isTrue);
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(2));
  });

  test('a dropped connection goes on where it stopped, either way', () async {
    final theirs = await pc.addSong('theirs.wav', seed: 1, bytes: 3000000);
    final ours = await phone.addSong('ours.wav', seed: 2, bytes: 3000000);

    // Everything goes through here, and the first connections are cut halfway.
    var cuts = 0;
    var passed = 0;
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    proxy.listen((near) async {
      final far = await Socket.connect('127.0.0.1', pc.server.port);
      var through = 0;
      void pass(Socket from, Socket to) => from.listen(
            (data) {
              through += data.length;
              passed += data.length;
              if (cuts < 2 && through > 1000000) {
                cuts++;
                near.destroy();
                far.destroy();
                return;
              }
              to.add(data);
            },
            onError: (Object _) {},
            onDone: to.destroy,
          );
      unawaited(near.done.catchError((Object _) {}));
      unawaited(far.done.catchError((Object _) {}));
      pass(near, far);
      pass(far, near);
    });

    final client = connect(port: proxy.port);
    final there = await client.library();
    await client.fetch(await phone.receive(only(there, {theirs}), phone.devices['pc']!));
    expect(cuts, 2);
    expect(passed, lessThan(3700000), reason: 'what had come was not sent again');
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(2));

    cuts = 0;
    final result = await client.send(only(await phone.snapshot(), {ours}), artwork: phone.artwork);
    expect(cuts, 2);
    expect(result.songs, 1);
    expect(
      File(p.join(pc.folder.path, 'ours.wav')).readAsBytesSync(),
      File(p.join(phone.folder.path, 'ours.wav')).readAsBytesSync(),
    );
  });

  test('songs still come after the other app was started again', () async {
    final song = await pc.addSong('one.wav', seed: 1);
    final port = pc.server.port;
    final client = connect();
    final there = await client.library();
    await pc.server.stop();
    await pc.server.start(port: port);
    final result = await client.fetch(await phone.receive(only(there, {song}), phone.devices['pc']!));
    expect((result.songs, result.failed), (1, 0));
  });

  test('what was fetched before it broke off is kept too', () async {
    final ids = [for (var i = 1; i <= 3; i++) await pc.addSong('$i.wav', seed: i, bytes: 2000000)];
    final client = connect();
    final there = await client.library();
    final songs = await phone.receive(only(there, {...ids}), phone.devices['pc']!);
    await expectLater(
      client.fetch(songs, onProgress: (progress) {
        if (progress.songs == 1 && progress.bytes > 2500000) client.close();
      }),
      throwsA(anything),
    );
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(1));
    expect(Directory(phone.folder.path).listSync(), hasLength(1), reason: 'and no half song');
    expect(LibraryComparison.of(await phone.snapshot(), there).onlyThere, hasLength(2), reason: 'the rest is still to come');
  });

  test('what came before the other side went away is kept', () async {
    final ids = [for (var i = 1; i <= 3; i++) await phone.addSong('$i.wav', seed: i, bytes: 2000000)];
    final client = connect();
    final sending = client.send(
      only(await phone.snapshot(), {...ids}),
      artwork: phone.artwork,
      onProgress: (progress) {
        if (progress.songs == 1 && progress.bytes > 2500000) client.close();
      },
    );
    await expectLater(sending, throwsA(anything));
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return pc.results.isEmpty;
    }).timeout(const Duration(seconds: 10));
    expect((pc.results.single!.songs, pc.results.single!.isCut), (1, true));
    expect(await pc.db.select(pc.db.tracks).get(), hasLength(1));
    expect(Directory(pc.folder.path).listSync(), hasLength(1), reason: 'and no half song');
  });

  test('a device that cannot take music says why', () async {
    pc.refuses = NearbyProblem.noFolder;
    final id = await phone.addSong('one.wav');
    await expectLater(
      connect().send(only(await phone.snapshot(), {id}), artwork: phone.artwork),
      fails(NearbyProblem.noFolder),
    );
  });
}
