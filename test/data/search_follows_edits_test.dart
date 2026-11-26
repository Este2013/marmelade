import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/playlist_repository.dart';
import 'package:marmelade/data/repositories/search_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/services/art/art_store.dart';

/// Whether what a song or an album is found by keeps up with the edits that
/// change it.
///
/// A song is found by the names of everyone credited on it and by the title of
/// its album; an album by the artist it is by. That text is copied into the
/// index when a row is written, so an edit that changes a name has to write it
/// again for every row that copied it. Renaming or merging an artist used to
/// refresh the artist and nothing else: searching the name they go by now found
/// the artist and none of their songs, searching the name they no longer go by
/// still found the songs, and it stayed that way until the next scan rebuilt
/// the index.
void main() {
  late MarmeladeDatabase db;
  late _CountingIndexer indexer;
  late EditRepository edit;
  late SearchRepository search;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    indexer = _CountingIndexer(db);
    edit = EditRepository(
      db: db,
      searchIndexer: indexer,
      artStore: ArtStore(Directory.systemTemp),
    );
    search = SearchRepository(
      db: db,
      library: LibraryRepository(db),
      tags: TagRepository(db: db, searchIndexer: indexer),
      playlists: PlaylistRepository(db: db, searchIndexer: indexer),
      copyrights: CopyrightRepository(db: db, searchIndexer: indexer),
    );
  });

  tearDown(() => db.close());

  Future<int> artist(String name) => db.into(db.artists).insert(
        ArtistsCompanion.insert(name: name, nameKey: normalizeKey(name)),
      );

  Future<int> album(String title, {int? by}) => db.into(db.albums).insert(
        AlbumsCompanion.insert(
          title: title,
          nameKey: normalizeKey(title),
          albumArtistId: Value(by),
        ),
      );

  Future<int> track(String title, {List<int> by = const [], int? on}) async {
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: title,
          nameKey: normalizeKey(title),
          albumId: Value(on),
        ));
    for (final artistId in by) {
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: id, artistId: artistId),
          );
    }
    return id;
  }

  /// What the word index holds about an entity besides its title and its other
  /// names: the artists it names, or the album it is on.
  Future<String> secondaryOf(SearchEntity entity, int id) async {
    final rows = await db.customSelect(
      'SELECT secondary FROM $ftsTokenTable '
      'WHERE entity_type = ?1 AND entity_id = ?2',
      variables: [Variable(entity.key), Variable('$id')],
    ).get();
    expect(rows, hasLength(1), reason: 'exactly one row for ${entity.key} $id');
    return rows.single.read<String>('secondary');
  }

  /// The same entity in the substring index.
  Future<String> haystackOf(SearchEntity entity, int id) async {
    final rows = await db.customSelect(
      'SELECT haystack FROM $ftsTrigramTable '
      'WHERE entity_type = ?1 AND entity_id = ?2',
      variables: [Variable(entity.key), Variable('$id')],
    ).get();
    expect(rows, hasLength(1), reason: 'exactly one row for ${entity.key} $id');
    return rows.single.read<String>('haystack');
  }

  /// The songs a search for [words] finds.
  Future<Set<int>> found(String words) async =>
      (await search.trackIdsMatching(words)).toSet();

  /// Two songs and an album by Kestrel, and one song by somebody else.
  Future<({int artist, int album, int first, int second, int other})>
      kestrel() async {
    final kestrel = await artist('Kestrel');
    final somebody = await artist('Somebody');
    final record = await album('First Light', by: kestrel);
    final first = await track('Dawn', by: [kestrel], on: record);
    final second = await track('Dusk', by: [kestrel], on: record);
    final other = await track('Noon', by: [somebody]);
    await indexer.rebuildAll();
    return (
      artist: kestrel,
      album: record,
      first: first,
      second: second,
      other: other,
    );
  }

  group('after an artist is renamed', () {
    test('their songs are found by the new name, and no longer by the old',
        () async {
      final s = await kestrel();
      expect(await found('kestrel'), {s.first, s.second},
          reason: 'before: found by the name they had');

      await edit.saveArtist(s.artist, name: 'Marlowe');

      expect(await found('marlowe'), {s.first, s.second});
      expect(await found('kestrel'), isEmpty);
    });

    test('and so are the albums they are the artist of', () async {
      final s = await kestrel();

      await edit.saveArtist(s.artist, name: 'Marlowe');

      expect(await secondaryOf(SearchEntity.album, s.album), 'Marlowe');
      final albums = (await search.search('marlowe')).albums;
      expect(albums.map((a) => a.id), contains(s.album));
    });

    test('in the substring index too, which is what finds part of a name',
        () async {
      final s = await kestrel();

      await edit.saveArtist(s.artist, name: 'Marlowe');

      // Three letters or more from the middle of a word: only the trigram index
      // can answer this.
      expect(await found('arlow'), {s.first, s.second});
      expect(await haystackOf(SearchEntity.track, s.first), contains('Marlowe'));
      expect(await haystackOf(SearchEntity.track, s.first),
          isNot(contains('Kestrel')));
      expect(await haystackOf(SearchEntity.album, s.album), contains('Marlowe'));
    });

    test('songs by somebody else are left as they were', () async {
      final s = await kestrel();

      await edit.saveArtist(s.artist, name: 'Marlowe');

      expect(await secondaryOf(SearchEntity.track, s.other), 'Somebody');
      expect(await found('somebody'), {s.other});
    });

    test('a song with several artists names each of them once', () async {
      final s = await kestrel();
      final guest = await artist('Guest');
      final duet = await track('Duet', by: [s.artist, guest]);
      await indexer.reindexEntity(SearchEntity.track, duet);

      await edit.saveArtist(s.artist, name: 'Marlowe');

      final text = await secondaryOf(SearchEntity.track, duet);
      expect(text, contains('Marlowe'));
      expect(text, contains('Guest'));
      expect(text, isNot(contains('Kestrel')));
    });

    test('saving something else about them does not read through their songs',
        () async {
      final s = await kestrel();

      await edit.saveArtist(s.artist, name: 'Kestrel', description: 'A bird.');
      expect(indexer.reindexedWorkOf, isEmpty);

      await edit.saveArtist(s.artist, name: 'Marlowe', description: 'A bird.');
      expect(indexer.reindexedWorkOf, [
        [s.artist],
      ]);
    });

    test('a name written in another case is a new name to the songs too',
        () async {
      final s = await kestrel();

      await edit.saveArtist(s.artist, name: 'KESTREL');

      expect(await secondaryOf(SearchEntity.track, s.first), 'KESTREL First Light');
    });

    test('an artist with over a thousand songs has them all updated, none lost '
        'or doubled', () async {
      final bird = await artist('Kestrel');
      final ids = <int>[];
      await db.batch((batch) {
        batch.insertAll(db.tracks, [
          for (var i = 0; i < 1250; i++)
            TracksCompanion.insert(title: 'Song $i', nameKey: 'song $i'),
        ]);
      });
      ids.addAll([
        for (final row
            in await db.customSelect('SELECT id FROM tracks ORDER BY id').get())
          row.read<int>('id'),
      ]);
      await db.batch((batch) {
        batch.insertAll(db.trackCredits, [
          for (final id in ids)
            TrackCreditsCompanion.insert(trackId: id, artistId: bird),
        ]);
      });
      await indexer.rebuildAll();

      await edit.saveArtist(bird, name: 'Marlowe');

      final stale = await db.customSelect(
        'SELECT COUNT(*) AS n FROM $ftsTokenTable '
        "WHERE entity_type = ?1 AND secondary NOT LIKE '%Marlowe%'",
        variables: [Variable(SearchEntity.track.key)],
      ).getSingle();
      final rows = await db.customSelect(
        'SELECT COUNT(*) AS n FROM $ftsTokenTable WHERE entity_type = ?1',
        variables: [Variable(SearchEntity.track.key)],
      ).getSingle();
      expect(rows.read<int>('n'), 1250, reason: 'no row lost or doubled');
      expect(stale.read<int>('n'), 0);
    });
  });

  group('after artists are merged', () {
    test('the songs of the one that went are found by the one that stayed',
        () async {
      final s = await kestrel();
      final keeper = await artist('Marlowe');
      await indexer.rebuildAll();

      await edit.mergeArtists(keeper, [s.artist]);

      expect(await found('marlowe'), {s.first, s.second});
      expect(await found('kestrel'), isEmpty);
      expect(await secondaryOf(SearchEntity.album, s.album), 'Marlowe');
    });

    test('and a song they both had says the name that is left once', () async {
      final s = await kestrel();
      final keeper = await artist('Marlowe');
      final both = await track('Both', by: [s.artist, keeper]);
      await indexer.rebuildAll();

      await edit.mergeArtists(keeper, [s.artist]);

      expect(await secondaryOf(SearchEntity.track, both), 'Marlowe');
    });

    test('whichever of several went', () async {
      final s = await kestrel();
      final second = await artist('Kestral');
      final third = await track('Third', by: [second]);
      final keeper = await artist('Marlowe');
      await indexer.rebuildAll();

      await edit.mergeArtists(keeper, [s.artist, second]);

      expect(await found('marlowe'), {s.first, s.second, third});
      expect(await found('kestral'), isEmpty);
    });

    test('songs by nobody involved are left as they were', () async {
      final s = await kestrel();
      final keeper = await artist('Marlowe');
      await indexer.rebuildAll();

      await edit.mergeArtists(keeper, [s.artist]);

      expect(await found('somebody'), {s.other});
    });
  });

  group('after an artist is split', () {
    test('their songs name the parts, not the name they were joined under',
        () async {
      final joined = await artist('Kestrel x Marlowe');
      final record = await album('Duet Sessions', by: joined);
      final song = await track('Together', by: [joined], on: record);
      await indexer.rebuildAll();
      expect(await secondaryOf(SearchEntity.track, song),
          contains('Kestrel x Marlowe'));

      await edit.splitArtist(joined, ['Kestrel', 'Marlowe']);

      final text = await secondaryOf(SearchEntity.track, song);
      expect(text, isNot(contains('Kestrel x Marlowe')));
      expect(text, contains('Kestrel'));
      expect(text, contains('Marlowe'));
      // The album went to the first part.
      expect(await secondaryOf(SearchEntity.album, record), 'Kestrel');
    });
  });

  group('after an album is renamed', () {
    test('the songs on it are found by the new title, not the old', () async {
      final s = await kestrel();
      expect(await found('light'), {s.first, s.second});

      await edit.saveAlbum(s.album, title: 'Second Wind');

      expect(await found('wind'), {s.first, s.second});
      expect(await found('light'), isEmpty);
      expect(await secondaryOf(SearchEntity.track, s.first),
          'Kestrel Second Wind');
    });

    test('songs on other albums are left as they were', () async {
      final s = await kestrel();
      final elsewhere = await album('Elsewhere');
      final away = await track('Away', by: [s.artist], on: elsewhere);
      await indexer.rebuildAll();

      await edit.saveAlbum(s.album, title: 'Second Wind');

      expect(await secondaryOf(SearchEntity.track, away), 'Kestrel Elsewhere');
    });

    test('saving something else about it does not read through its songs',
        () async {
      final s = await kestrel();

      await edit.saveAlbum(s.album, title: 'First Light', releaseYear: 2020);
      expect(indexer.reindexedAlbumTracks, isEmpty);

      await edit.saveAlbum(s.album, title: 'Second Wind', releaseYear: 2020);
      expect(indexer.reindexedAlbumTracks, [s.album]);
    });
  });

  group('the bulk re-index', () {
    Future<List<int>> manyTracks(int artistId, int count) async {
      await db.batch((batch) {
        batch.insertAll(db.tracks, [
          for (var i = 0; i < count; i++)
            TracksCompanion.insert(title: 'Many $i', nameKey: 'many $i'),
        ]);
      });
      final ids = [
        for (final row
            in await db.customSelect('SELECT id FROM tracks ORDER BY id').get())
          row.read<int>('id'),
      ];
      await db.batch((batch) {
        batch.insertAll(db.trackCredits, [
          for (final id in ids)
            TrackCreditsCompanion.insert(trackId: id, artistId: artistId),
        ]);
      });
      return ids;
    }

    test('takes any number of tracks, in pieces a statement can carry',
        () async {
      final bird = await artist('Kestrel');
      final ids = await manyTracks(bird, 1250);
      await indexer.rebuildAll();
      await db.customStatement("UPDATE artists SET name = 'Marlowe'");

      await indexer.reindexTracks(ids);

      for (final id in [ids.first, ids[499], ids[500], ids[999], ids.last]) {
        expect(await secondaryOf(SearchEntity.track, id), 'Marlowe');
      }
    });

    test('does what it is told and nothing else', () async {
      final s = await kestrel();
      await db.customStatement("UPDATE artists SET name = 'Marlowe'");

      await indexer.reindexTracks([s.first]);

      expect(await secondaryOf(SearchEntity.track, s.first), 'Marlowe First Light');
      // Changed behind the index's back and not named: still as indexed.
      expect(await secondaryOf(SearchEntity.track, s.second), 'Kestrel First Light');
      expect(await secondaryOf(SearchEntity.track, s.other), 'Somebody');
    });

    test('the same track named twice is indexed once', () async {
      final s = await kestrel();

      await indexer.reindexTracks([s.first, s.first, s.first]);

      await secondaryOf(SearchEntity.track, s.first); // exactly one row
    });

    test('tracks that are not there, and none at all, are no trouble', () async {
      await kestrel();
      await indexer.reindexTracks(const []);
      await indexer.reindexTracks([9999]);
      await indexer.reindexWorkOf(const []);
      await indexer.reindexWorkOf([9999]);
    });

    test('the work of an artist is their songs and their albums, and only those',
        () async {
      final s = await kestrel();
      await db.customStatement("UPDATE artists SET name = 'Marlowe' WHERE id = ${s.artist}");
      await db.customStatement("UPDATE artists SET name = 'Elsewhere' WHERE name = 'Somebody'");

      await indexer.reindexWorkOf([s.artist]);

      expect(await secondaryOf(SearchEntity.track, s.first), 'Marlowe First Light');
      expect(await secondaryOf(SearchEntity.album, s.album), 'Marlowe');
      expect(await secondaryOf(SearchEntity.track, s.other), 'Somebody');
    });
  });
}

/// A search indexer that says which bulk jobs it was asked for.
class _CountingIndexer extends SearchIndexer {
  _CountingIndexer(super.db);

  final reindexedWorkOf = <List<int>>[];
  final reindexedAlbumTracks = <int>[];

  @override
  Future<void> reindexWorkOf(Iterable<int> artistIds) {
    reindexedWorkOf.add(artistIds.toList());
    return super.reindexWorkOf(artistIds);
  }

  @override
  Future<void> reindexTracksOfAlbum(int albumId) {
    reindexedAlbumTracks.add(albumId);
    return super.reindexTracksOfAlbum(albumId);
  }
}
