import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/nearby/incoming_songs.dart';
import 'package:marmelade/data/nearby/shared_catalog.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/data/transfer/library_importer.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/nearby_machine.dart';

/// Two people with some of the same artists and albums. One takes what they want
/// from the other, and nothing else moves on either side.
void main() {
  late Directory root;
  late NearbyMachine me;
  late NearbyMachine brother;
  late NearbyClient client;

  const pictures = {
    'red': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    'clear': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  };

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_common_');
    me = await NearbyMachine.create(root, 'me');
    brother = await NearbyMachine.create(root, 'brother');
    await brother.server.start(port: 0);
    final secret = Pairing.newNonce();
    PairedDevice device(NearbyMachine m) => PairedDevice(
          id: m.name,
          name: m.name,
          platform: 'test',
          fingerprint: m.certificate.fingerprint,
          secret: secret,
          isMine: false,
        );
    brother.devices['me'] = device(me);
    me.devices['brother'] = device(brother);
    client = NearbyClient.paired(device(brother), host: '127.0.0.1', port: brother.server.port, me: me.intro);
  });
  tearDown(() async {
    client.close();
    await me.close();
    await brother.close();
    root.deleteSync(recursive: true);
  });

  Future<int> picture(NearbyMachine on, String name) async {
    final stored = (await on.art.putBytes(base64Decode(pictures[name]!)))!;
    return on.db.into(on.db.images).insert(ImagesCompanion.insert(
          sha256: stored.sha256,
          kind: ImageKind.userProvided,
          mimeType: 'image/png',
          byteSize: stored.byteSize,
          storedPath: stored.storedPath,
        ));
  }

  Future<Artist> artist(NearbyMachine on, int id) =>
      (on.db.select(on.db.artists)..where((a) => a.id.equals(id))).getSingle();
  Future<Album> album(NearbyMachine on, int id) =>
      (on.db.select(on.db.albums)..where((a) => a.id.equals(id))).getSingle();

  Future<(LibrarySnapshot, LibrarySnapshot, List<SharedEntry>)> look() async {
    final there = await client.library();
    final here = await me.snapshot();
    return (here, there, SharedCatalog.of(here.bundle, there.bundle));
  }

  Future<void> take(LibrarySnapshot here, LibrarySnapshot there, Map<SharedEntry, Set<SharedField>> picked) =>
      client.fetch(IncomingSongs(
        db: me.db,
        importer: LibraryImporter(db: me.db, artStore: me.art),
        from: LibrarySnapshot(bundle: SharedCatalog.taking(here.bundle, there.bundle, picked), files: const {}),
        isMine: false,
        folder: null,
        staging: Directory(p.join(root.path, 'staging')),
        pairs: const {},
        settles: Settles.catalog,
      ));

  test('only what was picked is taken, and only here', () async {
    // Different songs: having the artist and the album in common is enough.
    final mine = await me.describe(await me.addSong('a.wav', seed: 1), title: 'A', artist: 'Camellia', album: 'GHOST');
    final his = await brother.describe(await brother.addSong('b.wav', seed: 2), title: 'B', artist: 'Camellia', album: 'GHOST');
    await brother.describe(await brother.addSong('c.wav', seed: 3), title: 'C', artist: 'Not here', album: 'Nor this');
    final red = await picture(me, 'red');
    await (me.db.update(me.db.artists)..where((a) => a.id.equals(mine.artist))).write(
      ArtistsCompanion(isFavorite: const Value(true), isHidden: const Value(true), imageId: Value(red)),
    );
    await (me.db.update(me.db.albums)..where((a) => a.id.equals(mine.album)))
        .write(const AlbumsCompanion(releaseYear: Value(2019), isFavorite: Value(true)));
    final clear = await picture(brother, 'clear');
    await (brother.db.update(brother.db.artists)..where((a) => a.id.equals(his.artist))).write(
      ArtistsCompanion(imageId: Value(clear), description: const Value('Makes loud music'), kind: const Value(ArtistKind.person)),
    );
    await (brother.db.update(brother.db.albums)..where((a) => a.id.equals(his.album)))
        .write(AlbumsCompanion(releaseYear: const Value(2020), imageId: Value(clear)));
    await brother.db.into(brother.db.artistLinks).insert(ArtistLinksCompanion.insert(artistId: his.artist, url: 'https://example.com'));
    final before = (await artist(brother, his.artist), await album(brother, his.album));

    final (here, there, entries) = await look();
    expect(entries.map((e) => (e.name, e.isAlbum)), unorderedEquals([('Camellia', false), ('GHOST', true)]));
    final camellia = entries.firstWhere((e) => !e.isAlbum);
    final ghost = entries.firstWhere((e) => e.isAlbum);
    expect({for (final d in camellia.differences) d.field: d.replaces}, {
      SharedField.picture: true,
      SharedField.kind: false,
      SharedField.description: false,
      SharedField.links: false,
    });
    expect({for (final d in ghost.differences) d.field: d.replaces}, {SharedField.picture: false, SharedField.year: true});

    await take(here, there, {
      camellia: {SharedField.description, SharedField.links},
      ghost: {SharedField.picture},
    });
    var artistNow = await artist(me, mine.artist);
    var albumNow = await album(me, mine.album);
    expect((artistNow.description, artistNow.kind), ('Makes loud music', ArtistKind.unknown));
    expect(artistNow.imageId, red, reason: 'it was not picked');
    expect((artistNow.isFavorite, artistNow.isHidden, albumNow.isFavorite), (true, true, true));
    expect(albumNow.releaseYear, 2019);
    expect(albumNow.imageId, isNotNull);
    expect((await me.db.select(me.db.artistLinks).get()).single.url, 'https://example.com');

    final (here2, there2, left) = await look();
    expect({for (final e in left) e.name: [for (final d in e.differences) d.field]}, {
      'Camellia': [SharedField.picture, SharedField.kind],
      'GHOST': [SharedField.year],
    });
    await take(here2, there2, {for (final e in left) e: {for (final d in e.differences) d.field}});
    artistNow = await artist(me, mine.artist);
    albumNow = await album(me, mine.album);
    expect((artistNow.imageId == red, artistNow.kind, albumNow.releaseYear), (false, ArtistKind.person, 2020));
    expect((artistNow.isFavorite, artistNow.isHidden, albumNow.isFavorite), (true, true, true));
    expect((await look()).$3, isEmpty);

    expect(await me.db.select(me.db.artists).get(), hasLength(1), reason: 'nobody new came along');
    expect(await me.db.select(me.db.albums).get(), hasLength(1));
    expect((await artist(brother, his.artist), await album(brother, his.album)), before);
  });

  test('an artist is found by another name, and two of the same name are left alone', () async {
    final mine = await me.describe(await me.addSong('a.wav', seed: 1), title: 'A', artist: 'ピノキオピー', album: 'X');
    await me.db.into(me.db.artistAliases).insert(
        ArtistAliasesCompanion.insert(artistId: mine.artist, alias: 'PinocchioP', aliasKey: 'pinocchiop'));
    final his = await brother.describe(await brother.addSong('b.wav', seed: 2), title: 'B', artist: 'PinocchioP', album: 'Y');
    await (brother.db.update(brother.db.artists)..where((a) => a.id.equals(his.artist)))
        .write(const ArtistsCompanion(description: Value('P')));
    // Two albums of one name by the same artist here.
    for (final year in [2001, 2002]) {
      await me.db.into(me.db.albums).insert(AlbumsCompanion.insert(
          title: 'Y', nameKey: 'y', albumArtistId: Value(mine.artist), releaseYear: Value(year)));
    }
    await (brother.db.update(brother.db.albums)..where((a) => a.id.equals(his.album)))
        .write(const AlbumsCompanion(releaseYear: Value(2003)));

    final (here, there, entries) = await look();
    expect(entries.single.name, 'ピノキオピー');
    await take(here, there, {
      entries.single: {SharedField.description},
    });
    expect((await artist(me, mine.artist)).description, 'P');
    expect(await me.db.select(me.db.artists).get(), hasLength(1));
  });

  test("somebody else's songs come without touching what is mine", () async {
    final song = await me.addSong('a.wav', seed: 1);
    await me.describe(song, title: 'A', artist: 'Camellia', album: 'GHOST');
    await (me.db.update(me.db.tracks)..where((t) => t.id.equals(song)))
        .write(const TracksCompanion(rating: Value(40), playCount: Value(3), notes: Value('mine')));
    for (final (seed, title) in [(1, 'A'), (2, 'B')]) {
      final track = await brother.addSong('$title.wav', seed: seed);
      await brother.describe(track, title: title, artist: 'Camellia', album: 'GHOST');
      await (brother.db.update(brother.db.tracks)..where((t) => t.id.equals(track))).write(
          const TracksCompanion(rating: Value(100), playCount: Value(99), isFavorite: Value(true), notes: Value('his')));
    }
    final there = await client.library();
    await client.fetch(await me.receive(there, me.devices['brother']!));
    final tracks = {for (final t in await me.db.select(me.db.tracks).get()) t.title: t};
    expect(tracks.keys, unorderedEquals(['A', 'B']));
    expect((tracks['A']!.rating, tracks['A']!.playCount, tracks['A']!.notes, tracks['A']!.isFavorite), (40, 3, 'mine', false));
    expect((tracks['B']!.rating, tracks['B']!.playCount, tracks['B']!.notes, tracks['B']!.isFavorite), (null, 0, null, false));
    expect(await me.db.select(me.db.artists).get(), hasLength(1));
    expect(await me.db.select(me.db.albums).get(), hasLength(1));
  });
}
