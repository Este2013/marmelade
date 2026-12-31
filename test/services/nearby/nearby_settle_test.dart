import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/nearby/incoming_songs.dart';
import 'package:marmelade/data/nearby/library_comparison.dart';
import 'package:marmelade/data/nearby/shared_catalog.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/data/transfer/library_importer.dart';
import 'package:marmelade/data/transfer/transfer_bundle.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_protocol.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/nearby_machine.dart';

/// Somebody's two devices that say something different about the same songs, and
/// where the songs they send each other end up.
void main() {
  late Directory root;
  late NearbyMachine pc;
  late NearbyMachine phone;
  late NearbyClient client;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_settle_');
    pc = await NearbyMachine.create(root, 'pc');
    phone = await NearbyMachine.create(root, 'phone');
    await phone.server.start(port: 0);
  });
  tearDown(() async {
    client.close();
    await pc.close();
    await phone.close();
    root.deleteSync(recursive: true);
  });

  void pair({bool isMine = true}) {
    final secret = Pairing.newNonce();
    PairedDevice device(NearbyMachine m) => PairedDevice(
          id: m.name,
          name: m.name,
          platform: 'test',
          fingerprint: m.certificate.fingerprint,
          secret: secret,
          isMine: isMine,
        );
    phone.devices['pc'] = device(pc);
    client = NearbyClient.paired(device(phone), host: '127.0.0.1', port: phone.server.port, me: pc.intro);
  }

  Future<(LibrarySnapshot, LibrarySnapshot, List<SharedEntry>)> look() async {
    final there = await client.library();
    final here = await pc.snapshot();
    return (here, there, SharedCatalog.conflicts(here.bundle, there.bundle, LibraryComparison.of(here, there).pairs));
  }

  LibrarySnapshot only(TransferBundle bundle) => LibrarySnapshot(bundle: bundle, files: const {});

  Future<void> settleThere(TransferBundle bundle, Settles settles) =>
      client.send(only(bundle), artwork: pc.artwork, settles: settles);

  Future<void> settleHere(TransferBundle bundle, Settles settles) => client.fetch(IncomingSongs(
        db: pc.db,
        importer: LibraryImporter(db: pc.db, artStore: pc.art),
        from: only(bundle),
        isMine: true,
        folder: null,
        staging: Directory(p.join(root.path, 'staging')),
        pairs: const {},
        settles: settles,
      ));

  Future<List<String>> artistsOf(NearbyMachine on, int track) async => [
        for (final row in await on.db
            .customSelect('SELECT a.name FROM track_credits c JOIN artists a ON a.id = c.artist_id WHERE c.track_id = $track ORDER BY 1')
            .get())
          row.read<String>('name'),
      ];

  Future<Track> track(NearbyMachine on, int id) => (on.db.select(on.db.tracks)..where((t) => t.id.equals(id))).getSingle();

  test('what was picked of a song replaces the other side, and nothing else does', () async {
    pair();
    // Something first, so the two number their songs differently.
    await phone.addSong('other.wav', seed: 8);
    final here = await pc.addSong('a.wav', seed: 1);
    final there = await phone.addSong('a.wav', seed: 1);
    await pc.describe(here, title: 'Ghost', artist: 'Camellia', album: 'GHOST');
    await phone.describe(there, title: 'gohst', artist: 'かめりあ', album: 'Unsorted');
    await (pc.db.update(pc.db.tracks)..where((t) => t.id.equals(here)))
        .write(const TracksCompanion(trackNo: Value(3), notes: Value('mine'), releaseYear: Value(2019)));
    await (phone.db.update(phone.db.tracks)..where((t) => t.id.equals(there))).write(
      const TracksCompanion(discNo: Value(2), trackNo: Value(5), notes: Value('theirs'), isFavorite: Value(true)),
    );
    for (final (machine, id, text) in [(pc, here, 'one\ntwo'), (phone, there, 'one\n2')]) {
      await machine.db.into(machine.db.lyrics).insert(LyricsCompanion.insert(trackId: id, content: Value(text)));
    }

    final (mine, theirs, conflicts) = await look();
    final song = conflicts.singleWhere((e) => e.kind == SharedKind.song);
    expect((song.ours, song.theirs), (here, there));
    expect(
      {for (final d in song.differences) d.field: (d.ours, d.theirs)},
      {
        SharedField.title: ('Ghost', 'gohst'),
        SharedField.artists: ('Camellia', 'かめりあ'),
        SharedField.album: ('GHOST', 'Unsorted'),
        SharedField.number: ('3', '2-5'),
        SharedField.lyrics: ('one\ntwo', 'one\n2'),
        SharedField.notes: ('mine', 'theirs'),
      },
      reason: 'the phone has no year, which is no opinion',
    );

    await settleThere(
      SharedCatalog.takingSongs(theirs.bundle, mine.bundle, {
        song.swapped: {SharedField.title, SharedField.artists, SharedField.album, SharedField.number, SharedField.lyrics},
      }),
      Settles.songs,
    );
    await settleHere(
      SharedCatalog.takingSongs(mine.bundle, theirs.bundle, {song: {SharedField.notes}}),
      Settles.songs,
    );

    final after = await track(phone, there);
    expect((after.title, after.nameKey, after.discNo, after.trackNo), ('Ghost', normalizeKey('Ghost'), 1, 3));
    expect((after.notes, after.releaseYear, after.isFavorite), ('theirs', null, true), reason: 'not picked');
    expect(await artistsOf(phone, there), ['Camellia']);
    final album = await (phone.db.select(phone.db.albums)..where((a) => a.id.equals(after.albumId!))).getSingle();
    expect(album.title, 'GHOST');
    expect((await phone.db.select(phone.db.lyrics).getSingle()).content, 'one\ntwo');
    final kept = await track(pc, here);
    expect((kept.title, kept.trackNo, kept.notes, kept.isFavorite), ('Ghost', 3, 'theirs', false));
    expect(await artistsOf(pc, here), ['Camellia']);
    expect((await look()).$3, isEmpty);
  });

  test('an album is settled on the device that was wrong', () async {
    pair();
    final here = await pc.describe(await pc.addSong('a.wav', seed: 1), title: 'A', artist: 'Camellia', album: 'GHOST');
    await phone.describe(await phone.addSong('a.wav', seed: 1), title: 'A', artist: 'Camellia', album: 'GHOST');
    await pc.db.update(pc.db.albums).write(const AlbumsCompanion(releaseYear: Value(2019)));
    await phone.db.update(phone.db.albums).write(const AlbumsCompanion(releaseYear: Value(2020), isFavorite: Value(true)));
    final (mine, theirs, conflicts) = await look();
    expect((conflicts.single.kind, conflicts.single.ours), (SharedKind.album, here.album));
    await settleThere(
      SharedCatalog.taking(theirs.bundle, mine.bundle, {conflicts.single.swapped: {SharedField.year}}),
      Settles.catalog,
    );
    final after = await phone.db.select(phone.db.albums).getSingle();
    expect((after.releaseYear, after.isFavorite), (2019, true));
    expect((await look()).$3, isEmpty);
  });

  test("somebody else's device cannot replace anything here", () async {
    pair(isMine: false);
    final id = await phone.addSong('a.wav', seed: 1);
    await phone.describe(id, title: 'A', artist: 'Camellia', album: 'GHOST');
    final bundle = TransferBundle(
      origin: const TransferOrigin(machineId: 'pc', machineName: 'pc'),
      exportedAt: DateTime.utc(2026),
      tracks: [TransferTrack(id: id, title: 'B', nameKey: 'b')],
    );
    await expectLater(settleThere(bundle, Settles.songs), throwsA(isA<NearbyException>()));
    expect((await track(phone, id)).title, 'A');
  });

  test('new songs go in the subfolder, and one that was here goes back to its place', () async {
    pair();
    phone.subfolder = 'transfer_from_a/b: ..';
    await pc.addSong('Album/new.wav', seed: 1);
    await pc.addSong('Elsewhere/old.wav', seed: 2);
    await phone.addSong('Mine/old.wav', seed: 2);
    File(p.join(phone.folder.path, 'Mine', 'old.wav')).deleteSync();
    await phone.db.update(phone.db.mediaFiles).write(const MediaFilesCompanion(status: Value(FileStatus.away)));

    final result = await client.send(await pc.snapshot(), artwork: pc.artwork);
    expect((result.songs, result.failed), (2, 0));
    final files = await phone.db.select(phone.db.mediaFiles).get();
    expect({for (final f in files) f.relativePath}, {'transfer_from_a_b_/Album/new.wav', 'Mine/old.wav'});
    for (final file in files) {
      expect(File(p.joinAll([phone.folder.path, ...file.relativePath.split('/')])).existsSync(), isTrue);
    }
    expect((await phone.scan()).toString(), isNotEmpty);
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(2), reason: 'a scan finds the same songs again');
  });
}
