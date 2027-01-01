import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
import 'package:marmelade/features/nearby/nearby_settle.dart';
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
        SharedField.year: ('2019', ''),
      },
    );
    expect(song.differences.singleWhere((d) => d.field == SharedField.year).onlySide, isTrue, reason: 'the phone has none');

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
    final left = (await look()).$3.singleWhere((e) => e.kind == SharedKind.song);
    expect([for (final d in left.differences) d.field], [SharedField.year]);
  });

  test('what only one device says is a difference too, and is filled in on the other', () async {
    pair();
    // So that nothing has the same number on both.
    await phone.describe(await phone.addSong('other.wav', seed: 8), title: 'Other', artist: 'Other', album: 'Other');
    final here = await pc.addSong('a.wav', seed: 1);
    final there = await phone.addSong('a.wav', seed: 1);
    final mine = await pc.describe(here, title: 'Dust', artist: 'At the Garret', album: 'Attic');
    final theirs = await phone.describe(there, title: 'Dust', artist: 'At the Garret', album: 'Attic');
    // The phone does not say whose album it is.
    await (phone.db.update(phone.db.albums)..where((a) => a.id.equals(theirs.album)))
        .write(const AlbumsCompanion(albumArtistId: Value(null)));

    // Somebody, or an app for them, tells the PC all about it.
    final db = pc.db;
    Future<int> picture(int seed) async {
      // A PNG of one dot, with something after it that makes it another one.
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');
      final stored = (await pc.art.putBytes(Uint8List.fromList([...png, seed])))!;
      return db.into(db.images).insert(ImagesCompanion.insert(
            sha256: stored.sha256,
            kind: ImageKind.userProvided,
            mimeType: stored.mimeType,
            byteSize: stored.byteSize,
            storedPath: stored.storedPath,
          ));
    }

    final franchise = await db.into(db.copyrights).insert(CopyrightsCompanion.insert(name: 'Garret', nameKey: 'garret'));
    final tag = await db.into(db.tags).insert(TagsCompanion.insert(name: 'Folk', nameKey: 'folk'));
    await (db.update(db.artists)..where((a) => a.id.equals(mine.artist))).write(ArtistsCompanion(
      description: const Value('A duo.'),
      kind: const Value(ArtistKind.group),
      imageId: Value(await picture(50)),
      copyrightId: Value(franchise),
    ));
    await db.into(db.artistLinks).insert(ArtistLinksCompanion.insert(artistId: mine.artist, url: 'https://example.org/garret'));
    await db.into(db.artistTags).insert(ArtistTagsCompanion.insert(artistId: mine.artist, tagId: tag));
    await (db.update(db.albums)..where((a) => a.id.equals(mine.album))).write(AlbumsCompanion(
      description: const Value('Their first.'),
      releaseYear: const Value(2021),
      imageId: Value(await picture(100)),
    ));
    await db.into(db.albumTags).insert(AlbumTagsCompanion.insert(albumId: mine.album, tagId: tag));
    await (db.update(db.tracks)..where((t) => t.id.equals(here))).write(TracksCompanion(
      releaseYear: const Value(2021),
      notes: const Value('live take'),
      imageId: Value(await picture(150)),
      copyrightId: Value(franchise),
    ));
    await db.into(db.trackTags).insert(TrackTagsCompanion.insert(trackId: here, tagId: tag));
    await db.into(db.lyrics).insert(LyricsCompanion.insert(trackId: here, content: const Value('la la')));
    // And one thing only the phone knows.
    await (phone.db.update(phone.db.tracks)..where((t) => t.id.equals(there))).write(const TracksCompanion(trackNo: Value(4)));

    final (pcHas, phoneHas, entries) = await look();
    Set<SharedField> fields(SharedKind kind, {required bool ours}) => {
          for (final e in entries.where((e) => e.kind == kind))
            for (final d in e.differences)
              if (d.onlySide == ours) d.field,
        };
    expect({for (final e in entries) (e.kind, e.ours, e.theirs)}, {
      (SharedKind.song, here, there),
      (SharedKind.album, mine.album, theirs.album),
      (SharedKind.artist, mine.artist, theirs.artist),
    });
    expect(fields(SharedKind.artist, ours: true), {
      SharedField.description, SharedField.kind, SharedField.picture, SharedField.franchise, SharedField.links, SharedField.tags,
    });
    expect(fields(SharedKind.album, ours: true), {
      SharedField.artists, SharedField.description, SharedField.year, SharedField.picture, SharedField.tags,
    });
    expect(fields(SharedKind.song, ours: true), {
      SharedField.year, SharedField.notes, SharedField.picture, SharedField.franchise, SharedField.tags, SharedField.lyrics,
    });
    expect(fields(SharedKind.song, ours: false), {SharedField.number});

    // All of it is picked without anybody picking it.
    final choices = SettleChoices()..offer(entries, there: true);
    expect(choices.count, 18);
    final (forHere, forThere) = choices.split(entries);
    for (final (settles, isSong) in [(Settles.catalog, false), (Settles.songs, true)]) {
      final pick = isSong ? SharedCatalog.takingSongs : SharedCatalog.taking;
      await settleThere(
        pick(phoneHas.bundle, pcHas.bundle, {
          for (final e in forThere.entries)
            if ((e.key.kind == SharedKind.song) == isSong) e.key.swapped: e.value,
        }),
        settles,
      );
    }
    await settleHere(SharedCatalog.takingSongs(pcHas.bundle, phoneHas.bundle, forHere), Settles.songs);

    expect((await look()).$3, isEmpty);
    final artist = await (phone.db.select(phone.db.artists)..where((a) => a.id.equals(theirs.artist))).getSingle();
    expect((artist.description, artist.kind), ('A duo.', ArtistKind.group));
    expect([artist.imageId, artist.copyrightId], everyElement(isNotNull));
    final album = await (phone.db.select(phone.db.albums)..where((a) => a.id.equals(theirs.album))).getSingle();
    expect((album.description, album.releaseYear, album.albumArtistId), ('Their first.', 2021, theirs.artist));
    expect(album.imageId, isNotNull);
    expect(await phone.db.select(phone.db.albums).get(), hasLength(2), reason: 'no second one');
    final song = await track(phone, there);
    expect((song.releaseYear, song.notes, song.trackNo), (2021, 'live take', 4));
    expect(song.imageId, isNotNull);
    expect((await track(pc, here)).trackNo, 4);
    for (final image in await phone.db.select(phone.db.images).get()) {
      expect(await phone.art.exists(image.storedPath), isTrue);
    }

    // What was left open is not picked a second time.
    choices.clear();
    choices.offer(entries, there: true);
    expect(choices.count, 0);
  });

  test('a song that is there twice is compared with the one that it is', () async {
    pair();
    // The other way round on the phone.
    for (final (on, albums) in [(pc, ['First', 'Best of']), (phone, ['Best of', 'First'])]) {
      for (final album in albums) {
        await on.describe(await on.addSong('$album.wav', seed: 1), title: 'Dust', artist: 'Band', album: album);
      }
    }
    Future<int> song(NearbyMachine on, String album) async {
      final row = await (on.db.select(on.db.mediaFiles)..where((f) => f.relativePath.equals('$album.wav'))).getSingle();
      return row.trackId!;
    }

    final first = await song(pc, 'First');
    await (pc.db.update(pc.db.tracks)..where((t) => t.id.equals(first))).write(const TracksCompanion(releaseYear: Value(2001)));
    final there = await client.library();
    final here = await pc.snapshot();
    final comparison = LibraryComparison.of(here, there);
    expect(comparison.pairs, {
      await song(phone, 'First'): await song(pc, 'First'),
      await song(phone, 'Best of'): await song(pc, 'Best of'),
    });
    expect([...comparison.onlyHere, ...comparison.onlyThere], isEmpty);
    final entry = SharedCatalog.conflicts(here.bundle, there.bundle, comparison.pairs).single;
    expect((entry.ours, entry.theirs), (await song(pc, 'First'), await song(phone, 'First')));
    expect(entry.differences.single.field, SharedField.year);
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
