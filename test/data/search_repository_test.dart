import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/playlist_repository.dart';
import 'package:marmelade/data/repositories/search_repository.dart';
import 'package:marmelade/data/repositories/smart_playlist_resolver.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';

/// Search, which is the payoff for everything else in the catalog.
///
/// The promise the app is built on is that typing one half of "Name1 x Name2"
/// returns the song. Most of these tests are that promise, said different ways.
void main() {
  late MarmeladeDatabase db;
  late SearchIndexer indexer;
  late CopyrightRepository copyrights;
  late SearchRepository search;
  late SmartPlaylistResolver resolver;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    indexer = SearchIndexer(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: indexer);
    search = SearchRepository(
      db: db,
      library: LibraryRepository(db),
      tags: TagRepository(db: db, searchIndexer: indexer),
      playlists: PlaylistRepository(db: db, searchIndexer: indexer),
      copyrights: copyrights,
      // Wired the same lazy way providers.dart wires the real two: each only
      // reads the other when a query actually runs.
      resolveAdvanced: (query, {int limit = 20000}) =>
          resolver.resolve(query, limit: limit),
    );
    resolver = SmartPlaylistResolver(
      db: db,
      searchTracks: (query, {int limit = 20000}) =>
          search.trackIdsMatching(query, limit: limit),
    );
  });

  tearDown(() => db.close());

  Future<int> artist(String name, {String? alias}) async {
    final id = await db.into(db.artists).insert(ArtistsCompanion.insert(
          name: name,
          nameKey: name.toLowerCase(),
        ));
    if (alias != null) {
      await db.into(db.artistAliases).insert(
            ArtistAliasesCompanion.insert(
              artistId: id,
              alias: alias,
              aliasKey: alias.toLowerCase(),
            ),
          );
    }
    return id;
  }

  Future<int> album(String title, {int? artistId}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumArtistId: Value(artistId),
          ));

  Future<int> track(
    String title, {
    List<int> credits = const [],
    int? albumId,
    int playCount = 0,
  }) async {
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: title,
          nameKey: title.toLowerCase(),
          albumId: Value(albumId),
          playCount: Value(playCount),
        ));
    for (final artistId in credits) {
      await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: id,
            artistId: artistId,
          ));
    }
    return id;
  }

  Future<int> tag(String name) => db.into(db.tags).insert(
        TagsCompanion.insert(name: name, nameKey: name.toLowerCase()),
      );

  Future<int> playlist(String name) => db.into(db.playlists).insert(
        PlaylistsCompanion.insert(name: name, nameKey: name.toLowerCase()),
      );

  Future<int> franchise(String name, {String? alias}) async {
    final id = (await copyrights.create(name))!;
    if (alias != null) await copyrights.addAlias(id, alias);
    return id;
  }

  Future<int> character(String name, {int? inFranchise}) async {
    final id = await artist(name);
    await copyrights.defineCharacter(id);
    if (inFranchise != null) {
      await copyrights.setCharacterCopyright(id, inFranchise);
    }
    return id;
  }

  group('what the words are', () {
    test('operators in the query are stripped, not obeyed', () {
      // Straight into MATCH, every one of these is a syntax error rather than
      // a search. A search box that throws on a typed character is broken.
      expect(searchTerms('AC/DC -'), ['ac', 'dc']);
      expect(searchTerms('a "b'), ['a', 'b']);
      expect(searchTerms('NEAR( x'), ['near', 'x']);
      expect(searchTerms('* OR *'), ['or']);
      expect(searchTerms('   '), isEmpty);
    });

    test('diacritics fold the way the index folds them', () {
      expect(searchTerms('Björk'), ['bjork']);
      expect(foldForSearch('Sigur Rós'), 'sigur ros');
    });
  });

  group('what was typed together', () {
    test('stays together, while spaces still part words', () {
      expect(searchWords('S.O.S'), [
        ['s', 'o', 's'],
      ]);
      expect(searchWords('AC/DC  live'), [
        ['ac', 'dc'],
        ['live'],
      ]);
      expect(searchWords(' - Björk - '), [
        ['bjork'],
      ]);
      expect(searchWords('   '), isEmpty);
      // Letters spelled out one by one are one word too...
      expect(searchWords('S O S'), [
        ['s', 'o', 's'],
      ]);
      // ...but not when a real word is among them.
      expect(searchWords('a day'), [
        ['a'],
        ['day'],
      ]);
    });

    test('the substring needle keeps inner punctuation, not the ends', () {
      expect(substringNeedle('S.O.S.'), 's.o.s');
      expect(substringNeedle('AC/DC -'), 'ac/dc');
      expect(substringNeedle('  the   end '), 'the end');
      expect(substringNeedle('?!'), '');
    });

    // Reported from real use: "S.O.S" listed 85 albums and 724 tracks, every
    // "Original Soundtrack" among them, and not the one song called S.O.S.
    test('a dotted name finds itself, not every pair of words that start with '
        'its letters', () async {
      final wanted = await track('S.O.S');
      await track('Field of Souls');
      await track('Open Skies');
      final ost = await album('Hades: Original Soundtrack');
      await indexer.rebuildAll();

      final results = await search.search('S.O.S');
      expect(results.tracks.map((t) => t.id), [wanted]);
      expect(results.albums.map((a) => a.id), isNot(contains(ost)));
      expect(results.best, (entity: SearchEntity.track, id: wanted));
    });

    test('a dotted name is found with or without its dots, either way round',
        () async {
      final dotted = await track('S.O.S');
      final plain = await track('SOS');
      final sostenuto = await track('Sostenuto');
      await indexer.rebuildAll();

      for (final query in ['S.O.S', 'SOS', 's o s', 'S.O.S.']) {
        expect(
          (await search.search(query)).tracks.map((t) => t.id).toSet(),
          containsAll({dotted, plain}),
          reason: '"$query" should find both spellings',
        );
      }
      expect(
        (await search.search('S.O.S')).tracks.map((t) => t.id),
        isNot(contains(sostenuto)),
      );
    });

    test('a slash name leads, as the exact name it is', () async {
      final acdc = await artist('AC/DC');
      await artist('Academy of Dance');
      await track('Across the Dark Country');
      await indexer.rebuildAll();

      for (final query in ['AC/DC', 'ac dc']) {
        final results = await search.search(query);
        expect(results.artists.map((a) => a.id), [acdc], reason: query);
        expect(results.best, (entity: SearchEntity.artist, id: acdc),
            reason: query);
      }
    });

    test('a hidden artist comes last, and leads only when alone', () async {
      final hidden = await artist('Aria');
      final other = await artist('Aria Kanzaki');
      final song = await track('Aria of the soul');
      await (db.update(db.artists)..where((a) => a.id.equals(hidden)))
          .write(const ArtistsCompanion(isHidden: Value(true)));
      await indexer.rebuildAll();

      // The exact name of the hidden one, which would otherwise come first.
      final both = await search.search('Aria');
      expect(both.artists.map((a) => a.id), [other, hidden]);
      expect(both.best, (entity: SearchEntity.artist, id: other));

      await db.update(db.artists).write(const ArtistsCompanion(isHidden: Value(true)));
      final results = await search.search('Aria');
      expect(results.best, (entity: SearchEntity.track, id: song));

      await db.delete(db.tracks).go();
      await indexer.rebuildAll();
      expect((await search.search('Aria')).best, (entity: SearchEntity.artist, id: hidden));
    });

    test('words typed apart still match in any order', () async {
      final id = await track('Pale snow');
      await indexer.rebuildAll();

      expect((await search.search('snow pale')).tracks.map((t) => t.id), [id]);
    });

    test('punctuation in a word does not stop it finding a longer name',
        () async {
      final wanted = await album('Mr.Children 2015-2021 & NOW');
      await album('Mister Childish');
      await indexer.rebuildAll();

      expect(
        (await search.search('Mr.Child')).albums.map((a) => a.id),
        [wanted],
      );
    });
  });

  group('finding things', () {
    test('an empty query finds nothing rather than everything', () async {
      await artist('Someone');
      await indexer.rebuildAll();
      expect((await search.search('   ')).isEmpty, isTrue);
    });

    test('either half of a two-artist credit finds the track', () async {
      // The whole point of the app. "Koiflower x Bangler" was split into two
      // artists at scan time; searching the second one has to work.
      final koiflower = await artist('Koiflower');
      final bangler = await artist('Bangler');
      final id = await track('Feel Right', credits: [koiflower, bangler]);
      await indexer.rebuildAll();

      for (final name in ['koiflower', 'bangler']) {
        final results = await search.search(name);
        expect(
          results.tracks.map((t) => t.id),
          contains(id),
          reason: 'searching $name should find the track',
        );
      }
    });

    test('a track is found by its album', () async {
      final albumId = await album('AD:HOUSE Winter 4');
      final id = await track('Feel Right', albumId: albumId);
      await indexer.rebuildAll();

      final results = await search.search('ad:house');
      expect(results.albums.map((a) => a.id), contains(albumId));
      expect(results.tracks.map((t) => t.id), contains(id));
    });

    test('an artist is found by an alias in another script', () async {
      final id = await artist('PinocchioP', alias: 'ピノキオピー');
      await indexer.rebuildAll();

      expect(
        (await search.search('ピノキオピー')).artists.map((a) => a.id),
        contains(id),
      );
    });

    test('a substring of a Japanese title matches', () async {
      // The word tokenizer treats a run of Japanese as one token, so this can
      // only ever come from the trigram index.
      if (!db.trigramSearchAvailable) return;
      final id = await track('恋愛裁判');
      await indexer.rebuildAll();

      expect(
        (await search.search('愛裁')).tracks.map((t) => t.id),
        contains(id),
      );
    });

    test('a mid-word substring matches', () async {
      if (!db.trigramSearchAvailable) return;
      final id = await album('Marmelade');
      await indexer.rebuildAll();

      expect(
        (await search.search('mela')).albums.map((a) => a.id),
        contains(id),
      );
    });

    test('tags and playlists are results too', () async {
      final tagId = await tag('Late night');
      final playlistId = await playlist('Late night driving');
      await indexer.rebuildAll();

      final results = await search.search('late night');
      expect(results.tags.map((t) => t.id), contains(tagId));
      expect(results.playlists.map((p) => p.id), contains(playlistId));
    });

    test('every word has to match', () async {
      final wanted = await track('Pale snow');
      await track('Pale');
      await track('Snow halation');
      await indexer.rebuildAll();

      expect(
        (await search.search('pale snow')).tracks.map((t) => t.id),
        [wanted],
      );
    });

    test('a prefix of a word matches, so results appear while typing',
        () async {
      final id = await artist('Rigel Theatre');
      await indexer.rebuildAll();

      expect((await search.search('rig')).artists.map((a) => a.id), [id]);
    });
  });

  group('franchises and characters', () {
    test('a copyright is found by its name, by another title, and by a '
        'character in it', () async {
      final madoka = await franchise('Puella Magi Madoka Magica',
          alias: 'Mahou Shoujo');
      await character('Homura Akemi', inFranchise: madoka);
      await franchise('Fate/stay night');
      await indexer.rebuildAll();

      for (final query in ['madoka magica', 'shoujo', 'homura']) {
        final found = await search.search(query);
        expect(found.copyrights.map((c) => c.id), [madoka],
            reason: 'searching "$query"');
      }
    });

    test('a character is found by its franchise, and by who plays it',
        () async {
      final madoka = await franchise('Puella Magi Madoka Magica');
      final kaname = await character('Madoka Kaname', inFranchise: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);
      await indexer.rebuildAll();

      // By where it is from, though the word is nowhere in its own name.
      expect((await search.search('puella')).artists.map((a) => a.id),
          contains(kaname));
      // By who plays it.
      expect((await search.search('aoi')).artists.map((a) => a.id),
          contains(kaname));
    });

    test('whoever plays a character is found by the characters they play',
        () async {
      final kaname = await character('Madoka Kaname');
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);
      await indexer.rebuildAll();

      final found = await search.search('madoka');

      expect(found.artists.map((a) => a.id), containsAll([kaname, aoi]));
    });

    test('a rename and a new voice reach the search without a rebuild',
        () async {
      // The index is maintained per edit; a rebuild is the repair, not the way.
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', inFranchise: madoka);
      final aoi = await artist('Aoi Yuki');
      await indexer.rebuildAll();
      expect((await search.search('aoi')).artists.map((a) => a.id), [aoi]);

      await copyrights.addVoice(kaname, aoi);
      await copyrights.save(madoka, name: 'Puella Magi Madoka Magica');

      expect((await search.search('aoi')).artists.map((a) => a.id),
          unorderedEquals([aoi, kaname]));
      expect((await search.search('puella')).copyrights.map((c) => c.id),
          [madoka]);
      expect((await search.search('puella')).artists.map((a) => a.id),
          [kaname]);
    });

    test('the exact name of a copyright is what the page leads with',
        () async {
      final madoka = await franchise('Puella Magi Madoka Magica');
      await character('Homura Akemi', inFranchise: madoka);
      await indexer.rebuildAll();

      final found = await search.search('puella magi madoka magica');

      expect(found.best, (entity: SearchEntity.copyright, id: madoka));
    });

    test('can be asked for on its own', () async {
      final madoka = await franchise('Madoka');
      await artist('Madoka Kaname');
      await track('Madoka Theme');
      await indexer.rebuildAll();

      final found = await search.search(
        'madoka',
        kinds: {SearchEntity.copyright},
      );

      expect(found.copyrights.map((c) => c.id), [madoka]);
      expect(found.artists, isEmpty);
      expect(found.tracks, isEmpty);
    });

    test('is counted among the totals, so "N more" can be said', () async {
      for (var i = 1; i <= 4; i++) {
        await franchise('Madoka Part $i');
      }
      await indexer.rebuildAll();

      final found = await search.search('madoka', perKind: 2);

      expect(found.copyrights, hasLength(2));
      expect(found.totals[SearchEntity.copyright], 4);
      expect(found.hidden(SearchEntity.copyright, found.copyrights.length), 2);
    });

    test('a copyright that was deleted is not found any more', () async {
      final madoka = await franchise('Madoka');
      await indexer.rebuildAll();
      expect((await search.search('madoka')).copyrights, isNotEmpty);

      await copyrights.delete(madoka);

      expect((await search.search('madoka')).copyrights, isEmpty);
    });
  });

  group('what comes first', () {
    test('the exact name beats a longer name that starts with it', () async {
      final exact = await artist('Lime');
      final longer = await artist('Limestone Quartet');
      await indexer.rebuildAll();

      final results = await search.search('lime');
      expect(results.artists.map((a) => a.id), [exact, longer]);
    });

    test('an alias that starts with the query counts as a name', () async {
      // Both match. The one with an alias you typed the start of is the one
      // meant, not the unrelated artist whose name happens to begin the same
      // way and has one track to its name.
      final pino = await artist('PinocchioP', alias: 'ピノキオピー');
      for (var i = 0; i < 12; i++) {
        await track('Song $i', credits: [pino]);
      }
      final other = await artist('ピノキオ野郎');
      await track('One song', credits: [other]);
      await indexer.rebuildAll();

      final results = await search.search('ピノキオ');
      expect(results.artists.map((a) => a.id), [pino, other]);
    });

    test('a name match beats a mention', () async {
      // The artist is called Sayuri; the track merely credits her. Someone
      // typing "sayuri" means the artist.
      final artistId = await artist('Sayuri');
      await track('About a Voyage', credits: [artistId]);
      await indexer.rebuildAll();

      final results = await search.search('sayuri');
      expect(results.best?.entity, SearchEntity.artist);
      expect(results.best?.id, artistId);
    });

    test('an artist wins a tie against a track of the same name', () async {
      final artistId = await artist('Amiga');
      await track('Amiga');
      await indexer.rebuildAll();

      final results = await search.search('amiga');
      expect(results.best?.entity, SearchEntity.artist);
      expect(results.best?.id, artistId);
    });

    test('within a tier, the better-played track comes first', () async {
      final quiet = await track('Snow', playCount: 0);
      final played = await track('Snow', playCount: 40);
      await indexer.rebuildAll();

      expect(
        (await search.search('snow')).tracks.map((t) => t.id),
        [played, quiet],
      );
    });
  });

  group('how much was found', () {
    test('the count is what matched, not what is shown', () async {
      for (var i = 0; i < 9; i++) {
        await track('Snow $i');
      }
      await indexer.rebuildAll();

      final results = await search.search('snow', perKind: 4);
      expect(results.tracks, hasLength(4));
      expect(results.totals[SearchEntity.track], 9);
      expect(results.hidden(SearchEntity.track, 4), 5);
    });

    test('a kind can be left out of the search', () async {
      await artist('Snow');
      await track('Snow');
      await indexer.rebuildAll();

      final results = await search.search(
        'snow',
        kinds: {SearchEntity.artist},
      );
      expect(results.artists, hasLength(1));
      expect(results.tracks, isEmpty);
    });

    test('a deleted track does not leave a phantom count', () async {
      // The count comes from the index; the results come from the catalog. If
      // they disagree, the visible list is the truth.
      final id = await track('Ghost');
      await indexer.rebuildAll();
      await db.customStatement('DELETE FROM tracks WHERE id = ?', [id]);

      final results = await search.search('ghost');
      expect(results.tracks, isEmpty);
      expect(results.hidden(SearchEntity.track, 0), 0);
    });
  });

  group('staying in step', () {
    test('a renamed artist is found under the new name only', () async {
      final id = await artist('Old Name');
      await indexer.rebuildAll();
      await db.customUpdate(
        'UPDATE artists SET name = ?1, name_key = ?2 WHERE id = ?3',
        variables: [
          Variable('New Name'),
          Variable('new name'),
          Variable(id),
        ],
        updates: {db.artists},
      );
      await indexer.reindexEntity(SearchEntity.artist, id);

      expect((await search.search('new name')).artists.map((a) => a.id), [id]);
      expect((await search.search('old name')).artists, isEmpty);
    });
  });

  group('the smart-query syntax', () {
    test('a field narrows to tracks, precisely', () async {
      final camellia = await artist('Camellia');
      final wanted = await track('Ghost', credits: [camellia]);
      await track('Unrelated');
      await indexer.rebuildAll();

      final results = await search.search('artist:camellia');
      expect(results.tracks.map((t) => t.id), [wanted]);
      // Nothing else is answered by a field -- it names a track filter, not
      // an artist or album in its own right.
      expect(results.artists, isEmpty);
      expect(results.albums, isEmpty);
    });

    test('a plain word still runs the ordinary fuzzy search', () async {
      final id = await artist('Camellia');
      await indexer.rebuildAll();

      final results = await search.search('camellia');
      expect(results.artists.map((a) => a.id), [id]);
    });

    test('is: and not: both work, same as in a smart playlist', () async {
      final fav = await track('Loved', playCount: 1);
      await db
          .customUpdate('UPDATE tracks SET is_favorite = 1 WHERE id = ?1',
              variables: [Variable(fav)], updates: {db.tracks});
      await track('Not loved');

      expect(
        (await search.search('is:Favourite')).tracks.map((t) => t.id),
        [fav],
      );
      expect(
        (await search.search('not:is:Favourite')).tracks.map((t) => t.id),
        isNot(contains(fav)),
      );
    });

    test('asking only for another kind finds nothing', () async {
      final camellia = await artist('Camellia');
      await track('Ghost', credits: [camellia]);

      final results = await search.search(
        'artist:camellia',
        kinds: {SearchEntity.artist},
      );
      expect(results.isEmpty, isTrue);
    });
  });
}
