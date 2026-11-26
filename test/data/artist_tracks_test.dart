import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';

/// The songs of an artist who plays fictional characters.
///
/// An anime soundtrack credits "Madoka Kaname", and the person who sings her is
/// somebody else with a page of their own. That page used to list only what was
/// credited to them, so "All tracks" was not all of their tracks. It now lists
/// the songs of the characters they play as well -- and only that way round: a
/// character's page lists the character's songs and does not take on every song
/// of whoever plays it.
///
/// The list, the counts beside an artist's name and what a Home tile plays all
/// read one view (`v_artist_tracks`), and they are checked together here because
/// the point is that they cannot disagree.
void main() {
  late MarmeladeDatabase db;
  late CatalogWriter writer;
  late CopyrightRepository copyrights;
  late LibraryRepository library;
  late HomeRepository home;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    writer = CatalogWriter(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: SearchIndexer(db));
    library = LibraryRepository(db);
    home = HomeRepository(db);
  });

  tearDown(() => db.close());

  Future<int> person(String name) async => (await writer.upsertArtist(name)).id;

  Future<int> character(String name) async {
    final id = await person(name);
    await copyrights.defineCharacter(id);
    return id;
  }

  /// A song, credited to each of [by].
  Future<int> song(
    String title, {
    required List<int> by,
    int? albumId,
    int? trackNo,
  }) async {
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: title,
          nameKey: title.toLowerCase(),
          albumId: Value(albumId),
          trackNo: Value(trackNo),
        ));
    for (final artist in by) {
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: id, artistId: artist),
          );
    }
    return id;
  }

  Future<int> album(String title, {int? year}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            releaseYear: Value(year),
          ));

  /// The songs on an artist's page, by id and in the page's own order.
  Future<List<int>> onThePageOf(int artistId) async => [
        for (final track in await library
            .watchTracks(artistId: artistId, sort: LibrarySort.albumThenTrack)
            .first)
          track.id,
      ];

  /// The artist's card in the artists list, with the count it prints.
  Future<ArtistCard?> cardOf(int artistId) async => (await library
          .watchArtists(ids: [artistId], withTracksOnly: false)
          .first)
      .firstOrNull;

  group('their page', () {
    test('lists the songs of the characters they play beside their own',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final own = await song('Kimi no Namae', by: [aoi]);
      final sung = await song('Magia', by: [madoka]);
      final other = await song('Someone Else', by: [await person('Kalafina')]);

      final page = await onThePageOf(aoi);

      expect(page.toSet(), {own, sung});
      expect(page, isNot(contains(other)));
    });

    test('lists a song once however it is credited', () async {
      // Credited to the person and to the character both: one song.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final both = await song('Magia', by: [aoi, madoka]);

      expect(await onThePageOf(aoi), [both]);
    });

    test('lists the songs of every character they play', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      final sayaka = await character('Sayaka Miki');
      await copyrights.addVoice(madoka, aoi);
      await copyrights.addVoice(sayaka, aoi);
      final first = await song('Magia', by: [madoka]);
      final second = await song('Credens Justitiam', by: [sayaka]);

      expect((await onThePageOf(aoi)).toSet(), {first, second});
    });

    test('is in the order a page lists songs: release by release', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final opening = await album('Opening');
      final ending = await album('Ending');
      final b = await song('B-side', by: [aoi], albumId: ending, trackNo: 1);
      final a2 = await song('Second', by: [madoka], albumId: opening, trackNo: 2);
      final a1 = await song('First', by: [aoi], albumId: opening, trackNo: 1);

      // Albums by title, then running order -- whoever each song is credited to.
      expect(await onThePageOf(aoi), [b, a1, a2]);
    });

    test('is not taken from a character: a character\'s page is its own songs',
        () async {
      // The other way round is not true. The person's own songs are not the
      // character's, however many of them there are.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Kimi no Namae', by: [aoi]);
      await song('Another of hers', by: [aoi]);
      final sung = await song('Magia', by: [madoka]);

      expect(await onThePageOf(madoka), [sung]);
    });

    test('each of several voices has the character\'s songs, and none has '
        'the others\' own', () async {
      final aoi = await person('Aoi Yuki');
      final ai = await person('Ai Kayano');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await copyrights.addVoice(madoka, ai);
      final sung = await song('Magia', by: [madoka]);
      final hers = await song('Hers', by: [aoi]);
      final theirs = await song('Theirs', by: [ai]);

      expect((await onThePageOf(aoi)).toSet(), {sung, hers});
      expect((await onThePageOf(ai)).toSet(), {sung, theirs});
    });

    test('is only the characters\' songs while they are characters',
        () async {
      // Changing the kind away keeps the voice link -- so that changing it back
      // forgets nothing -- but a person is nobody's role.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final sung = await song('Magia', by: [madoka]);
      expect(await onThePageOf(aoi), [sung]);

      await copyrights.setArtistKind(madoka, ArtistKind.person);
      expect(await onThePageOf(aoi), isEmpty);

      await copyrights.setArtistKind(madoka, ArtistKind.character);
      expect(await onThePageOf(aoi), [sung]);
    });

    test('goes one step and no further', () async {
      // Whoever plays a character is given the character's songs. A character
      // played by another character does not hand its own characters' songs on.
      final aoi = await person('Aoi Yuki');
      final outer = await character('Outer');
      final inner = await character('Inner');
      await copyrights.addVoice(outer, aoi);
      await copyrights.addVoice(inner, outer);
      final outerSong = await song('Outer\'s', by: [outer]);
      final innerSong = await song('Inner\'s', by: [inner]);

      expect(await onThePageOf(aoi), [outerSong]);
      expect((await onThePageOf(outer)).toSet(), {outerSong, innerSong});
    });

    test('has no songs of a character nobody plays', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await song('Magia', by: [madoka]);

      expect(await onThePageOf(aoi), isEmpty);
    });
  });

  group('while the page is open', () {
    /// What the page listed each time it was drawn.
    Future<List<List<int>>> watching(
      int artistId,
      Future<void> Function() change,
    ) async {
      final seen = <List<int>>[];
      final sub = library
          .watchTracks(artistId: artistId, sort: LibrarySort.albumThenTrack)
          .listen((tracks) => seen.add([for (final t in tracks) t.id]));
      await pumpEventQueue();
      await change();
      await pumpEventQueue();
      await sub.cancel();
      return seen;
    }

    test('a voice made for a character brings its songs onto the page',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      final sung = await song('Magia', by: [madoka]);

      final seen = await watching(aoi, () => copyrights.addVoice(madoka, aoi));

      expect(seen.first, isEmpty);
      expect(seen.last, [sung]);
    });

    test('and one taken away takes them off again', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final sung = await song('Magia', by: [madoka]);

      final seen =
          await watching(aoi, () => copyrights.removeVoice(madoka, aoi));

      expect(seen.first, [sung]);
      expect(seen.last, isEmpty);
    });
  });

  group('the artists list', () {
    test('counts the characters\' songs with their own, each song once',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Own', by: [aoi]);
      await song('Sung', by: [madoka]);
      await song('Both', by: [aoi, madoka]);

      // The same number the page lists.
      expect((await cardOf(aoi))!.trackCount, 3);
      expect(await onThePageOf(aoi), hasLength(3));
    });

    test('counts a character\'s own songs only', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Own', by: [aoi]);
      await song('Sung', by: [madoka]);

      expect((await cardOf(madoka))!.trackCount, 1);
    });

    test('lists somebody known only as a voice', () async {
      // No credit of their own anywhere: they were made for a character's
      // "Voiced by". They have songs now, so they are in the list with a count.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Sung', by: [madoka]);

      final listed = await library.watchArtists().first;

      final card = listed.singleWhere((a) => a.id == aoi);
      expect(card.trackCount, 1);
    });

    test('leaves out a voice whose characters have no songs either',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);

      final listed = await library.watchArtists().first;

      expect(listed.map((a) => a.id), isNot(contains(aoi)));
    });

    test('puts them in the order of the counts it prints', () async {
      final busy = await person('Busy Actor');
      final steady = await person('Steady Person');
      final role = await character('Role');
      await copyrights.addVoice(role, busy);
      // Four songs by a character they play, and none of their own...
      for (var i = 0; i < 4; i++) {
        await song('Role $i', by: [role]);
      }
      // ...against two of a person's own.
      await song('Steady 1', by: [steady]);
      await song('Steady 2', by: [steady]);

      final listed = await library
          .watchArtists(sort: LibrarySort.trackCount)
          .first;

      final order = [for (final a in listed) a.id];
      expect(order.indexOf(busy), lessThan(order.indexOf(steady)));
    });

    test('counts them in the headline numbers too', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Sung', by: [madoka]);

      // The character, and the voice who is known only by it.
      expect((await library.counts()).artists, 2);
    });

    test('follows a voice as it is made', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await song('Sung', by: [madoka]);

      final seen = <int>[];
      final sub = library.watchArtists(ids: [aoi], withTracksOnly: false).listen(
            (cards) => seen.add(cards.single.trackCount),
          );
      await pumpEventQueue();
      await copyrights.addVoice(madoka, aoi);
      await pumpEventQueue();
      await sub.cancel();

      expect(seen.first, 0);
      expect(seen.last, 1);
    });
  });

  group('a Home tile', () {
    late int sectionId;

    setUp(() async {
      await db.delete(db.homeSections).go();
      sectionId = await home.addSection(title: 'Mine');
    });

    test('plays what the page lists, release by release', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final early = await album('Early', year: 2011);
      final late = await album('Late', year: 2013);
      final lateSong = await song('Late', by: [aoi], albumId: late, trackNo: 1);
      final sung = await song('Magia', by: [madoka], albumId: early, trackNo: 1);
      final own = await song('Own', by: [aoi], albumId: early, trackNo: 2);

      expect(await home.tracksOfArtist(aoi), [sung, own, lateSong]);
    });

    test('plays a song once however it is credited', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final both = await song('Magia', by: [aoi, madoka]);

      expect(await home.tracksOfArtist(aoi), [both]);
    });

    test('of a character plays the character\'s songs and not its voice\'s',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Own', by: [aoi]);
      final sung = await song('Magia', by: [madoka]);

      expect(await home.tracksOfArtist(madoka), [sung]);
    });

    test('says how many it would play, the same number', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Own', by: [aoi]);
      await song('Sung', by: [madoka]);
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.artist,
        refId: aoi,
      );

      final tile = (await home.itemsOf(sectionId)).single;

      expect(tile.trackCount, 2);
      expect(tile.trackCount, (await cardOf(aoi))!.trackCount);
    });

    test('follows a voice as it is made', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await song('Own', by: [aoi]);
      await song('Sung', by: [madoka]);
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.artist,
        refId: aoi,
      );

      final seen = <int>[];
      final sub = home
          .watchHome()
          .listen((page) => seen.add(page.single.items.single.trackCount));
      await pumpEventQueue();
      await copyrights.addVoice(madoka, aoi);
      await pumpEventQueue();
      await sub.cancel();

      expect(seen.first, 1);
      expect(seen.last, 2);
    });

    test('sorted by song count in a search, is sorted by the same count',
        () async {
      final busy = await person('Busy Actor');
      final steady = await person('Steady Person');
      final role = await character('Role');
      await copyrights.addVoice(role, busy);
      final found = <int>[];
      for (var i = 0; i < 4; i++) {
        found.add(await song('Role $i', by: [role]));
      }
      found.add(await song('Steady 1', by: [steady]));
      found.add(await song('Steady 2', by: [steady]));
      // The search finds a song of the voice's own as well, so the voice is one of
      // the artists it has to order.
      found.add(await song('Busy\'s own', by: [busy]));

      final artists = await home.artistItemsFor(
        found,
        sectionId,
        sort: HomeQuerySort.trackCount,
      );

      final order = [for (final a in artists) a.refId];
      expect(order.indexOf(busy), lessThan(order.indexOf(steady)),
          reason: 'five songs on their page against two');
    });
  });
}
