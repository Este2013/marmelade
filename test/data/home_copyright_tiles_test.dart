import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/home/home_drag.dart';

/// A franchise pinned to the home page.
///
/// A tile that points at a copyright is the same kind of thing as one that
/// points at an album -- a name, a picture, something to open and something to
/// play -- and the places it can go wrong are the ones every kind has: what it
/// reads from the library, whether the page notices when that changes, what
/// happens to it when the thing it points at goes, and what playing it queues.
void main() {
  late MarmeladeDatabase db;
  late CatalogWriter writer;
  late CopyrightRepository copyrights;
  late HomeRepository home;
  late int sectionId;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    writer = CatalogWriter(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: SearchIndexer(db));
    home = HomeRepository(db);
    // The fresh-database seed puts a section there already; a known-empty page
    // keeps each test's own arrangement legible.
    await db.delete(db.homeSections).go();
    sectionId = await home.addSection(title: 'Mine');
  });
  tearDown(() => db.close());

  Future<int> franchise(String name) async => (await copyrights.create(name))!;

  Future<int> character(String name, {int? copyright}) async {
    final id = (await writer.upsertArtist(name)).id;
    await copyrights.defineCharacter(id);
    if (copyright != null) await copyrights.setCharacterCopyright(id, copyright);
    return id;
  }

  Future<int> album(String title, {int? copyright, int? artistId}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            copyrightId: Value(copyright),
            albumArtistId: Value(artistId),
          ));

  Future<int> track(
    String title, {
    int? albumId,
    int? copyright,
    int? trackNo,
  }) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumId: Value(albumId),
            copyrightId: Value(copyright),
            trackNo: Value(trackNo),
          ));

  Future<void> credit(int trackId, int artistId) =>
      db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: trackId,
            artistId: artistId,
          ));

  /// Pins a franchise, in the section or inside a collection.
  Future<int> pin(int copyrightId, {int? parentId, String? label}) =>
      home.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: HomeItemKind.copyright,
        refId: copyrightId,
        label: label,
      );

  Future<int> collection({int? parentId}) => home.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: HomeItemKind.collection,
        label: 'A collection',
      );

  /// What the page shows in the section, as it would be drawn.
  Future<List<HomeItemView>> shown() => home.itemsOf(sectionId);

  Future<HomeItemView> tile() async => (await shown()).single;

  /// Gives a franchise a picture, the way the editor does: a row in `images`
  /// and the franchise pointing at it.
  Future<void> picture(int copyrightId, String storedPath) async {
    final imageId = await writer.upsertImage(
      sha256: 'sha-$storedPath',
      storedPath: storedPath,
      mimeType: 'image/jpeg',
      byteSize: 10,
      kind: ImageKind.userProvided,
    );
    await (db.update(db.copyrights)..where((c) => c.id.equals(copyrightId)))
        .write(CopyrightsCompanion(imageId: Value(imageId)));
  }

  group('what the tile is', () {
    test('the franchise it points at, by name', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);

      final item = await tile();

      expect(item.kind, HomeItemKind.copyright);
      expect(item.refId, madoka);
      expect(item.title, 'Madoka');
    });

    test('a name of its own wins, as it does on any tile', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka, label: 'Magical girls');

      expect((await tile()).title, 'Magical girls');
    });

    test('shows the franchise\'s picture, or none when it has none', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);
      expect((await tile()).imagePath, isNull);

      await picture(madoka, 'art/madoka.jpg');

      expect((await tile()).imagePath, 'art/madoka.jpg');
    });

    test('is not drawn round: round is for a person', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);

      expect((await tile()).kind.isRound, isFalse);
    });
  });

  group('what it says it holds', () {
    test('its characters and its songs, the way the grid says them', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      await character('Homura Akemi', copyright: madoka);
      final song = await track('Magia');
      await credit(song, kaname);
      await track('Credens Justitiam', copyright: madoka);
      await pin(madoka);

      final item = await tile();
      final card = (await copyrights.watchCopyright(madoka).first)!;

      expect(item.subtitle, '2 characters · 2 tracks');
      // The same two numbers the Copyrights grid prints under it.
      expect(card.characterCount, 2);
      expect(card.trackCount, 2);
      expect(item.trackCount, card.trackCount);
    });

    test('one of each is singular', () async {
      final madoka = await franchise('Madoka');
      await character('Madoka Kaname', copyright: madoka);
      await track('Magia', copyright: madoka);
      await pin(madoka);

      expect((await tile()).subtitle, '1 character · 1 track');
    });

    test('with no characters it says only the songs', () async {
      final madoka = await franchise('Madoka');
      await track('Magia', copyright: madoka);
      await track('Sis Puella Magica', copyright: madoka);
      await pin(madoka);

      expect((await tile()).subtitle, '2 tracks');
    });

    test('an empty franchise says so rather than saying nothing', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);

      final item = await tile();

      expect(item.subtitle, '0 tracks');
      expect(item.trackCount, 0);
    });

    test('a song that belongs by every route is one song', () async {
      // Filed under it, on an album filed under it, and sung by one of its
      // characters: three ways in, and still a single track.
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final disc = await album('Disc One', copyright: madoka);
      final song = await track('Magia', albumId: disc, copyright: madoka);
      await credit(song, kaname);
      await pin(madoka);

      expect((await tile()).trackCount, 1);
    });

    test('someone who stopped being a character is not counted as one', () async {
      // The franchise link is kept when the kind is changed away, so nothing is
      // forgotten if they change back -- but while they are not a character
      // they are not one of its characters.
      final madoka = await franchise('Madoka');
      await character('Madoka Kaname', copyright: madoka);
      final retired = await character('Someone Else', copyright: madoka);
      await copyrights.setArtistKind(retired, ArtistKind.person);
      await pin(madoka);

      expect((await tile()).subtitle, '1 character · 0 tracks');
    });
  });

  group('the page follows the franchise', () {
    /// The titles and subtitles the page showed, one entry per time it was read
    /// afresh -- which is what a screen redrawing looks like from here.
    Future<List<String>> watching(Future<void> Function() change) async {
      final seen = <String>[];
      final sub = home.watchHome().listen((page) {
        final one = page.single.items.single;
        seen.add('${one.title} | ${one.subtitle} | ${one.imagePath}');
      });
      await pumpEventQueue();
      await change();
      await pumpEventQueue();
      await sub.cancel();
      return seen;
    }

    test('a rename is on the tile', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);

      final seen = await watching(() async {
        await copyrights.save(madoka, name: 'Puella Magi Madoka Magica');
      });

      expect(seen.first, startsWith('Madoka |'));
      expect(seen.last, startsWith('Puella Magi Madoka Magica |'));
    });

    test('a new picture is on the tile', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);

      final seen = await watching(() => picture(madoka, 'art/new.jpg'));

      expect(seen.last, endsWith('| art/new.jpg'));
    });

    test('a song filed under it is counted at once', () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);
      final song = await track('Magia');

      final seen = await watching(() async {
        await copyrights.setTrackCopyright(song, madoka);
      });

      expect(seen.first, contains('0 tracks'));
      expect(seen.last, contains('1 track'));
    });
  });

  group('when the franchise goes', () {
    test('its tiles go with it, wherever they are', () async {
      final madoka = await franchise('Madoka');
      final box = await collection();
      await pin(madoka);
      await pin(madoka, parentId: box);

      await copyrights.delete(madoka);

      final rows = await db.customSelect(
        "SELECT COUNT(*) AS n FROM home_items WHERE kind = 'copyright'",
      ).getSingle();
      expect(rows.read<int>('n'), 0,
          reason: 'not left behind as rows nothing will ever read');
      expect((await shown()).single.children, isEmpty);
    });

    test('and nothing else on the page does', () async {
      final madoka = await franchise('Madoka');
      final other = await franchise('Genshin');
      // An album whose row id happens to be the franchise's: a tile for it is
      // not a tile for the franchise, however the numbers line up.
      final lookalike = await album('Same number');
      expect(lookalike, madoka);
      await pin(madoka);
      await pin(other);
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: lookalike,
      );

      await copyrights.delete(madoka);

      expect([for (final one in await shown()) one.title], [
        'Genshin',
        'Same number',
      ]);
    });

    test('a tile left pointing at nothing is not shown', () async {
      // Whatever removed the franchise, the page must not draw a tile that
      // opens nothing.
      final madoka = await franchise('Madoka');
      await pin(madoka);
      await db.customStatement('DELETE FROM copyrights WHERE id = $madoka');

      expect(await shown(), isEmpty);
    });

    test('its songs, albums and characters stay in the library', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final disc = await album('Disc One', copyright: madoka);
      final song = await track('Magia', albumId: disc);
      await pin(madoka);

      await copyrights.delete(madoka);

      final library = LibraryRepository(db);
      expect(await library.watchTracks(trackId: song).first, hasLength(1));
      expect(
        await (db.select(db.artists)..where((a) => a.id.equals(kaname)))
            .getSingle()
            .then((a) => a.copyrightId),
        isNull,
      );
    });
  });

  group('playing it', () {
    Future<List<int>> playing(HomeItemView item) {
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          homeRepositoryProvider.overrideWithValue(home),
        ],
      );
      addTearDown(container.dispose);
      return container.read(homeTracksProvider)(item);
    }

    /// Four songs by three routes, in an order that is not the order they were
    /// made in, and two that are not the franchise's at all.
    Future<({int franchise, List<int> songs})> seed() async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final first = await album('Disc One', copyright: madoka);
      final singles = await album('Singles');

      // Made out of order on purpose: the order played is the page's, not the
      // order of the rows.
      final lone = await track('Lone song', copyright: madoka);
      final second = await track('Track Two', albumId: first, trackNo: 2);
      final sung = await track('Sung', albumId: singles, trackNo: 1);
      await credit(sung, kaname);
      final opening = await track('Opening', albumId: first, trackNo: 1);

      final genshin = await franchise('Genshin');
      await track('Someone else\'s', copyright: genshin);
      await track('Nobody\'s');

      return (franchise: madoka, songs: [opening, second, sung, lone]);
    }

    test('queues every song that belongs to it, album by album', () async {
      final seeded = await seed();
      await pin(seeded.franchise);

      expect(await playing(await tile()), seeded.songs);
    });

    test('in the order the franchise\'s own page lists them', () async {
      final seeded = await seed();
      await pin(seeded.franchise);

      final onItsPage = await LibraryRepository(db)
          .watchTracks(
            copyrightId: seeded.franchise,
            sort: LibrarySort.albumThenTrack,
          )
          .first;

      expect(await playing(await tile()), [for (final t in onItsPage) t.id]);
    });

    test('a franchise with nothing filed under it plays nothing', () async {
      final empty = await franchise('Empty');
      await pin(empty);

      expect(await playing(await tile()), isEmpty);
    });

    test('inside a collection it plays with the rest, each song once', () async {
      final seeded = await seed();
      final box = await collection();
      await pin(seeded.franchise, parentId: box);
      // An album that is already all of the franchise's first two songs.
      final disc = (await (db.select(db.albums)
                ..where((a) => a.title.equals('Disc One')))
              .getSingle())
          .id;
      await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.album,
        refId: disc,
      );

      expect(await playing((await shown()).single), seeded.songs);
    });
  });

  group('dropped on the page from the library', () {
    // What the Copyrights grid hands over when a tile is carried to the home
    // page: the franchise, by kind and id, to be placed where it lands.
    HomeAdd carried(int copyrightId, String name) =>
        HomeAdd(kind: HomeItemKind.copyright, refId: copyrightId, title: name);

    test('puts a tile for it in the section', () async {
      final madoka = await franchise('Madoka');

      await applyHomeDrop(home, carried(madoka, 'Madoka'), sectionId: sectionId);

      final item = await tile();
      expect(item.kind, HomeItemKind.copyright);
      expect(item.refId, madoka);
      expect(item.title, 'Madoka');
    });

    test('or inside a collection, ahead of what it was dropped on', () async {
      final madoka = await franchise('Madoka');
      final other = await franchise('Genshin');
      final box = await collection();
      final waiting = await pin(other, parentId: box);

      await applyHomeDrop(
        home,
        carried(madoka, 'Madoka'),
        sectionId: sectionId,
        parentId: box,
        beforeId: waiting,
      );

      expect(
        [for (final one in (await shown()).single.children) one.title],
        ['Madoka', 'Genshin'],
      );
    });
  });

  group('arranging it', () {
    test('sits in a collection like any other tile', () async {
      final madoka = await franchise('Madoka');
      final box = await collection();
      await pin(madoka, parentId: box);

      final inside = (await shown()).single.children.single;

      expect(inside.kind, HomeItemKind.copyright);
      expect(inside.title, 'Madoka');
    });

    test('moves to another section and stays the same franchise', () async {
      final madoka = await franchise('Madoka');
      final tileId = await pin(madoka);
      final elsewhere = await home.addSection(title: 'Elsewhere');

      await home.moveItem(tileId, sectionId: elsewhere);

      expect(await shown(), isEmpty);
      final moved = (await home.itemsOf(elsewhere)).single;
      expect(moved.kind, HomeItemKind.copyright);
      expect(moved.refId, madoka);
    });

    test('is the same item wherever it is found, for leaving out duplicates',
        () async {
      final madoka = await franchise('Madoka');
      await pin(madoka);

      expect((await tile()).identity, 'copyright:$madoka');
    });
  });
}
