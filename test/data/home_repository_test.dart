import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/services/art/art_store.dart';

/// The home page's storage: a tree of items somebody arranged by hand.
///
/// Everything here is about the two things that make it different from the
/// rest of the library -- it is a tree, and its items point at four different
/// tables -- because those are where it can go wrong in ways a flat list of
/// albums never could.
void main() {
  late MarmeladeDatabase db;
  late HomeRepository home;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    home = HomeRepository(db);
    // The fresh-database seed puts one section there already. Starting from a
    // known-empty page keeps each test's own arrangement legible.
    await db.delete(db.homeSections).go();
  });
  tearDown(() => db.close());

  Future<int> artist(String name) =>
      db.into(db.artists).insert(ArtistsCompanion.insert(
            name: name,
            nameKey: name.toLowerCase(),
          ));

  Future<int> album(String title, {int? artistId}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumArtistId: Value(artistId),
          ));

  Future<int> track(String title, {int? albumId}) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumId: Value(albumId),
          ));

  Future<int> section({
    String title = 'Mine',
    HomeLayout layout = HomeLayout.grid,
    HomeSectionSource source = HomeSectionSource.curated,
  }) =>
      home.addSection(title: title, layout: layout, source: source);

  group('reading a page', () {
    test('resolves an item to what it points at', () async {
      final artistId = await artist('PinocchioP');
      final albumId = await album('Antenna', artistId: artistId);
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );

      final page = await home.watchHome().first;

      expect(page.single.items.single.title, 'Antenna');
      expect(page.single.items.single.subtitle, 'PinocchioP');
    });

    test('a user label wins over the name of the thing it points at', () async {
      // The point of being able to rename: a tile is somebody's shorthand for
      // a thing, not a second copy of the library's name for it.
      final albumId = await album('Comic and Cosmic');
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: albumId,
        label: 'Saturday music',
      );

      final page = await home.watchHome().first;

      expect(page.single.items.single.title, 'Saturday music');
    });

    test('drops an item whose target is gone rather than showing a ghost',
        () async {
      final albumId = await album('Temporary');
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );
      await (db.delete(db.albums)..where((a) => a.id.equals(albumId))).go();

      final page = await home.watchHome().first;

      expect(page.single.items, isEmpty);
    });

    test('nests a collection inside a section, and one inside that', () async {
      final sectionId = await section();
      final outer = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Soundtracks',
      );
      final inner = await home.addItem(
        sectionId: sectionId,
        parentId: outer,
        kind: HomeItemKind.collection,
        label: 'Games',
      );
      final albumId = await album('Rain World');
      await home.addItem(
        sectionId: sectionId,
        parentId: inner,
        kind: HomeItemKind.album,
        refId: albumId,
      );

      final page = await home.watchHome().first;

      final top = page.single.items.single;
      expect(top.title, 'Soundtracks');
      expect(top.children.single.title, 'Games');
      expect(top.children.single.children.single.title, 'Rain World');
      expect(page.single.items, hasLength(1),
          reason: 'nested items are not also listed at the top level');
    });

    test('a collection says how many things are in it', () async {
      final sectionId = await section();
      final collection = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );
      for (final title in ['One', 'Two']) {
        await home.addItem(
          sectionId: sectionId,
          parentId: collection,
          kind: HomeItemKind.album,
          refId: await album(title),
        );
      }

      final page = await home.watchHome().first;

      expect(page.single.items.single.subtitle, '2 items');
    });

    test('a collection counts a search apart from what was hand-picked',
        () async {
      // It stands for however many things it matches today, which the tile
      // cannot know without running it -- so folding it into the count would
      // produce the one number that is certainly wrong.
      final sectionId = await section();
      final collection = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );
      await home.addItem(
        sectionId: sectionId,
        parentId: collection,
        kind: HomeItemKind.album,
        refId: await album('One'),
      );
      await home.addItem(
        sectionId: sectionId,
        parentId: collection,
        kind: HomeItemKind.query,
        label: 'Recent',
        query: 'tag:hardcore',
      );

      final page = await home.watchHome().first;

      expect(page.single.items.single.subtitle, '1 item and 1 search');
    });

    test('a query item keeps its query and needs no library row', () async {
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Recent hardcore',
        query: 'tag:hardcore added:<30d',
      );

      final page = await home.watchHome().first;

      expect(page.single.items.single.title, 'Recent hardcore');
      expect(page.single.items.single.query, 'tag:hardcore added:<30d');
    });
  });

  group('the page refreshes itself', () {
    test('an item added to a section shows up without anything else changing',
        () async {
      // The bug this covers: adding through the dialog wrote the row and the
      // page never showed it. Only the outer query is watched, and it listed
      // just `home_sections` -- so adding an *item* gave the stream no reason
      // to re-run, and the row sat there unread.
      final sectionId = await section();
      final page = home.watchHome();
      expect((await page.first).single.items, isEmpty);

      final updated = page.firstWhere((s) => s.single.items.isNotEmpty);
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: await album('Antenna'),
      );

      expect((await updated).single.items.single.title, 'Antenna');
    });

    test('removing an item updates the page too', () async {
      final sectionId = await section();
      final itemId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: await album('Antenna'),
      );

      final page = home.watchHome();
      expect((await page.first).single.items, hasLength(1));

      final updated = page.firstWhere((s) => s.single.items.isEmpty);
      await home.removeItem(itemId);

      expect((await updated).single.items, isEmpty);
    });

    test('renaming the album behind a tile renames the tile', () async {
      // Nothing a home table owns changes here, which is exactly why the
      // library tables have to be in the watched set.
      final albumId = await album('Antena');
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );

      final page = home.watchHome();
      expect((await page.first).single.items.single.title, 'Antena');

      final updated = page.firstWhere(
        (s) => s.single.items.single.title == 'Antenna',
      );
      await (db.update(db.albums)..where((a) => a.id.equals(albumId)))
          .write(const AlbumsCompanion(title: Value('Antenna')));

      expect((await updated).single.items.single.title, 'Antenna');
    });
  });

  group('recently played', () {
    test('is newest first, one row per track however often it was played',
        () async {
      final older = await track('Older');
      final newer = await track('Newer');
      await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
            trackId: older,
            startedAt: DateTime.utc(2026, 1, 1),
          ));
      // Played twice: it should appear once, at its most recent time.
      await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
            trackId: newer,
            startedAt: DateTime.utc(2026, 1, 2),
          ));
      await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
            trackId: newer,
            startedAt: DateTime.utc(2026, 1, 3),
          ));

      final found = await home.recentlyPlayed(10);

      expect([for (final one in found) one.title], ['Newer', 'Older']);
    });

    test('its items are marked as not the user\'s to rearrange', () async {
      await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
            trackId: await track('Something'),
            startedAt: DateTime.utc(2026, 1, 1),
          ));

      final found = await home.recentlyPlayed(10);

      expect(found.single.isComputed, isTrue);
    });

    test('fills a computed section without anything being added to it',
        () async {
      await section(source: HomeSectionSource.recentlyPlayed);
      await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
            trackId: await track('Heard it'),
            startedAt: DateTime.utc(2026, 1, 1),
          ));

      final page = await home.watchHome().first;

      expect(page.single.items.single.title, 'Heard it');
    });

    test('honours the section\'s own limit', () async {
      await section(source: HomeSectionSource.recentlyPlayed);
      await home.setSectionLimit(
        (await home.watchHome().first).single.id,
        2,
      );
      for (var i = 0; i < 5; i++) {
        await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
              trackId: await track('Track $i'),
              startedAt: DateTime.utc(2026, 1, i + 1),
            ));
      }

      final page = await home.watchHome().first;

      expect(page.single.items, hasLength(2));
    });
  });

  group('arranging', () {
    test('sections come back in the order they were put in', () async {
      await section(title: 'First');
      await section(title: 'Second');
      await section(title: 'Third');

      final page = await home.watchHome().first;

      expect([for (final s in page) s.title], ['First', 'Second', 'Third']);
    });

    test('a section can be moved before another', () async {
      await section(title: 'First');
      final second = await section(title: 'Second');
      final third = await section(title: 'Third');

      await home.moveSection(third, beforeId: second);

      final page = await home.watchHome().first;
      expect([for (final s in page) s.title], ['First', 'Third', 'Second']);
    });

    test('an item can be moved into a group', () async {
      final sectionId = await section();
      final collection = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Box',
      );
      final item = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: await album('Loose'),
      );

      await home.moveItem(item, sectionId: sectionId, newParentId: collection);

      final page = await home.watchHome().first;
      expect(page.single.items, hasLength(1));
      expect(page.single.items.single.children.single.title, 'Loose');
    });

    test('a collection cannot be moved inside itself', () async {
      final sectionId = await section();
      final collection = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Box',
      );

      await home.moveItem(collection, sectionId: sectionId, newParentId: collection);

      final page = await home.watchHome().first;
      expect(page.single.items.single.title, 'Box',
          reason: 'still where it was, rather than lost');
    });

    test('a collection cannot be moved inside its own descendant', () async {
      // The arrangement that would otherwise detach a whole branch from the
      // page and leave it unreachable.
      final sectionId = await section();
      final outer = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Outer',
      );
      final inner = await home.addItem(
        sectionId: sectionId,
        parentId: outer,
        kind: HomeItemKind.collection,
        label: 'Inner',
      );

      await home.moveItem(outer, sectionId: sectionId, newParentId: inner);

      final page = await home.watchHome().first;
      expect(page.single.items.single.title, 'Outer');
      expect(page.single.items.single.children.single.title, 'Inner');
    });

    test('removing a collection takes what was inside it', () async {
      final sectionId = await section();
      final collection = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Box',
      );
      await home.addItem(
        sectionId: sectionId,
        parentId: collection,
        kind: HomeItemKind.album,
        refId: await album('Inside'),
      );

      await home.removeItem(collection);

      final page = await home.watchHome().first;
      expect(page.single.items, isEmpty);
    });
  });

  group('making a collection out of two items', () {
    test('the collection stands where the target did, and swallows it',
        () async {
      final sectionId = await section();
      final first = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: await album('First'),
      );
      final target = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: await album('Target'),
      );

      final made = await home.wrapInCollection(
        sectionId: sectionId,
        targetId: target,
      );

      final page = await home.watchHome().first;
      expect(made, isNotNull);
      // Still two things at the top level, in the same order -- the
      // collection is standing exactly where the target was.
      expect([for (final i in page.single.items) i.title],
          ['First', 'New collection']);
      expect(page.single.items.last.children.single.title, 'Target');
      expect(first, isNotNull);
    });

    test('made inside a collection, it nests one level deeper', () async {
      final sectionId = await section();
      final outer = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Outer',
      );
      final target = await home.addItem(
        sectionId: sectionId,
        parentId: outer,
        kind: HomeItemKind.album,
        refId: await album('Target'),
      );

      await home.wrapInCollection(sectionId: sectionId, targetId: target);

      final page = await home.watchHome().first;
      final made = page.single.items.single.children.single;
      expect(made.title, 'New collection');
      expect(made.children.single.title, 'Target');
    });

    test('a target that has gone leaves nothing behind', () async {
      final sectionId = await section();

      expect(
        await home.wrapInCollection(sectionId: sectionId, targetId: 999),
        isNull,
      );
      final page = await home.watchHome().first;
      expect(page.single.items, isEmpty, reason: 'no stray collection');
    });
  });

  group('a search inside a collection', () {
    test('resolves to items in the order it was given', () async {
      final sectionId = await section();
      final one = await track('One');
      final two = await track('Two');

      final items = await home.trackItems([two, one], sectionId);

      expect([for (final i in items) i.title], ['Two', 'One'],
          reason: "a search's own ranking is why it was asked");
    });

    test('its results are not for the user to rearrange', () async {
      final sectionId = await section();
      final items = await home.trackItems([await track('One')], sectionId);

      expect(items.single.isComputed, isTrue);
    });

    test('a track that has gone is skipped, not rendered empty', () async {
      final sectionId = await section();
      final real = await track('Real');

      final items = await home.trackItems([real, 999], sectionId);

      expect(items, hasLength(1));
      expect(items.single.title, 'Real');
    });
  });

  group('what a search is looking for', () {
    test('albums come back for the records a matching song sits on', () async {
      // The rule always describes a song -- "albums where" is the question of
      // which records contain one.
      final sectionId = await section();
      final albumId = await album('Antenna');
      final other = await album('Comic and Cosmic');
      final onIt = await track('A hardcore one', albumId: albumId);
      await track('Nothing to do with it', albumId: other);

      final items = await home.albumItemsFor([onIt], sectionId);

      expect([for (final one in items) one.title], ['Antenna']);
      expect(items.single.kind, HomeItemKind.album);
      expect(items.single.refId, albumId);
    });

    test('an album is named once however many of its songs matched', () async {
      final sectionId = await section();
      final albumId = await album('Antenna');
      final first = await track('One', albumId: albumId);
      final second = await track('Two', albumId: albumId);

      final items = await home.albumItemsFor([first, second], sectionId);

      expect(items, hasLength(1));
    });

    test('albums keep the order the songs matched in', () async {
      // A rule carries its own sort, which is the reason it was written that
      // way round -- re-alphabetising the answer throws that away.
      final sectionId = await section();
      final first = await album('Zebra');
      final second = await album('Antenna');
      final onFirst = await track('One', albumId: first);
      final onSecond = await track('Two', albumId: second);

      final items = await home.albumItemsFor([onFirst, onSecond], sectionId);

      expect([for (final one in items) one.title], ['Zebra', 'Antenna']);
    });

    test('a song on no album contributes no album', () async {
      final sectionId = await section();
      final loose = await track('A single');

      expect(await home.albumItemsFor([loose], sectionId), isEmpty);
    });

    test('artists come back for anyone credited, guests included', () async {
      final sectionId = await section();
      final main = await artist('Camellia');
      final guest = await artist('Nanahira');
      final trackId = await track('Together');
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: trackId, artistId: main),
          );
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(
              trackId: trackId,
              artistId: guest,
              role: const Value(CreditRole.featured),
              sortOrder: const Value(1),
            ),
          );

      final items = await home.artistItemsFor([trackId], sectionId);

      expect([for (final one in items) one.title], ['Camellia', 'Nanahira']);
      expect(items.first.kind, HomeItemKind.artist);
    });

    test('playlists come back for the ones listing a matching song', () async {
      final sectionId = await section();
      final trackId = await track('Listed');
      final playlistId = await db.into(db.playlists).insert(
            PlaylistsCompanion.insert(name: 'Mine', nameKey: 'mine'),
          );
      await db.into(db.playlistItems).insert(
            PlaylistItemsCompanion.insert(
              playlistId: playlistId,
              trackId: Value(trackId),
              position: 1000,
            ),
          );

      final items = await home.playlistItemsFor([trackId], sectionId);

      expect(items.single.title, 'Mine');
      expect(items.single.kind, HomeItemKind.playlist);
    });

    test('nothing matched means nothing comes back, of any type', () async {
      final sectionId = await section();

      expect(await home.albumItemsFor(const [], sectionId), isEmpty);
      expect(await home.artistItemsFor(const [], sectionId), isEmpty);
      expect(await home.playlistItemsFor(const [], sectionId), isEmpty);
      expect(await home.trackItems(const [], sectionId), isEmpty);
    });

    test('generated items are never the user’s to rearrange', () async {
      // Same rule as a computed section: they are not rows in `home_items`.
      final sectionId = await section();
      final albumId = await album('Antenna');
      final onIt = await track('One', albumId: albumId);

      final items = await home.albumItemsFor([onIt], sectionId);

      expect(items.single.isComputed, isTrue);
    });

    test('a stored search remembers what it was looking for', () async {
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Recent',
        query: 'tag:hardcore',
        queryType: HomeQueryType.artist,
      );

      final page = await home.watchHome().first;

      expect(page.single.items.single.queryType, HomeQueryType.artist);
      expect(
        page.single.items.single.querySentence,
        'Artists where tag:hardcore',
      );
    });

    test('a search defaults to albums when no type is given', () async {
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Recent',
        query: 'tag:hardcore',
      );

      final page = await home.watchHome().first;

      expect(page.single.items.single.queryType, HomeQueryType.album);
    });

    test('changing the type is stored, and the sentence follows', () async {
      final sectionId = await section();
      final id = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Recent',
        query: 'tag:hardcore',
      );

      await home.setItemQuery(id, 'tag:remix', type: HomeQueryType.track);

      final page = await home.watchHome().first;
      expect(
        page.single.items.single.querySentence,
        'Songs where tag:remix',
      );
    });
  });

  group('how a search orders what it found', () {
    test('as found means the order the rule produced', () async {
      final sectionId = await section();
      final zebra = await album('Zebra');
      final antenna = await album('Antenna');
      final onZebra = await track('One', albumId: zebra);
      final onAntenna = await track('Two', albumId: antenna);

      final items = await home.albumItemsFor([onZebra, onAntenna], sectionId);

      expect([for (final one in items) one.title], ['Zebra', 'Antenna']);
    });

    test('by name overrides it', () async {
      final sectionId = await section();
      final zebra = await album('Zebra');
      final antenna = await album('Antenna');
      final onZebra = await track('One', albumId: zebra);
      final onAntenna = await track('Two', albumId: antenna);

      final items = await home.albumItemsFor(
        [onZebra, onAntenna],
        sectionId,
        sort: HomeQuerySort.name,
      );

      expect([for (final one in items) one.title], ['Antenna', 'Zebra']);
    });

    test('by name backwards is the other way round', () async {
      final sectionId = await section();
      final antenna = await album('Antenna');
      final zebra = await album('Zebra');
      final onAntenna = await track('One', albumId: antenna);
      final onZebra = await track('Two', albumId: zebra);

      final items = await home.albumItemsFor(
        [onAntenna, onZebra],
        sectionId,
        sort: HomeQuerySort.name,
        inverted: true,
      );

      expect([for (final one in items) one.title], ['Zebra', 'Antenna']);
    });

    test('by release year puts the newest first', () async {
      final sectionId = await section();
      final older = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Older',
              nameKey: 'older',
              releaseYear: const Value(2001),
            ),
          );
      final newer = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Newer',
              nameKey: 'newer',
              releaseYear: const Value(2023),
            ),
          );
      final onOlder = await track('One', albumId: older);
      final onNewer = await track('Two', albumId: newer);

      final items = await home.albumItemsFor(
        [onOlder, onNewer],
        sectionId,
        sort: HomeQuerySort.releaseYear,
      );

      expect([for (final one in items) one.title], ['Newer', 'Older']);
    });

    test('by number of songs counts the whole album, not the matches',
        () async {
      // "Albums where X" answers with records; how big a record is is a fact
      // about the record, not about how much of it tripped the rule.
      final sectionId = await section();
      final small = await album('Small');
      final big = await album('Big');
      final onSmall = await track('Only one', albumId: small);
      final onBig = await track('First', albumId: big);
      await track('Second', albumId: big);
      await track('Third', albumId: big);

      final items = await home.albumItemsFor(
        [onSmall, onBig],
        sectionId,
        sort: HomeQuerySort.trackCount,
      );

      expect([for (final one in items) one.title], ['Big', 'Small']);
    });

    test('songs can be ordered by how often they were played', () async {
      final sectionId = await section();
      final rare = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Rare',
              nameKey: 'rare',
              playCount: const Value(2),
            ),
          );
      final often = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Often',
              nameKey: 'often',
              playCount: const Value(90),
            ),
          );

      final items = await home.trackItems(
        [rare, often],
        sectionId,
        sort: HomeQuerySort.mostPlayed,
      );

      expect([for (final one in items) one.title], ['Often', 'Rare']);
    });

    test('artists can be ordered by name', () async {
      final sectionId = await section();
      final zed = await artist('Zed');
      final amy = await artist('Amy');
      final first = await track('One');
      final second = await track('Two');
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: first, artistId: zed),
          );
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: second, artistId: amy),
          );

      final items = await home.artistItemsFor(
        [first, second],
        sectionId,
        sort: HomeQuerySort.name,
      );

      expect([for (final one in items) one.title], ['Amy', 'Zed']);
    });

    test('a sort the kind cannot obey falls through to as found', () async {
      // The backstop behind HomeQuerySort.forType, which is what stops the UI
      // offering it. An artist has no release year to order by.
      final sectionId = await section();
      final zed = await artist('Zed');
      final amy = await artist('Amy');
      final first = await track('One');
      final second = await track('Two');
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: first, artistId: zed),
          );
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: second, artistId: amy),
          );

      final items = await home.artistItemsFor(
        [first, second],
        sectionId,
        sort: HomeQuerySort.releaseYear,
      );

      expect([for (final one in items) one.title], ['Zed', 'Amy']);
    });

    test('reversing the release year puts the oldest first', () async {
      // The reason the flag exists rather than a second enum value per
      // order: every order has an opposite, and this is how you ask for it.
      final sectionId = await section();
      final older = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Older',
              nameKey: 'older',
              releaseYear: const Value(2001),
            ),
          );
      final newer = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Newer',
              nameKey: 'newer',
              releaseYear: const Value(2023),
            ),
          );
      final onOlder = await track('One', albumId: older);
      final onNewer = await track('Two', albumId: newer);

      final items = await home.albumItemsFor(
        [onOlder, onNewer],
        sectionId,
        sort: HomeQuerySort.releaseYear,
        inverted: true,
      );

      expect([for (final one in items) one.title], ['Older', 'Newer']);
    });

    test('reversing songs by play count puts the least played first',
        () async {
      final sectionId = await section();
      final rare = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Rare',
              nameKey: 'rare',
              playCount: const Value(2),
            ),
          );
      final often = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Often',
              nameKey: 'often',
              playCount: const Value(90),
            ),
          );

      final items = await home.trackItems(
        [rare, often],
        sectionId,
        sort: HomeQuerySort.mostPlayed,
        inverted: true,
      );

      expect([for (final one in items) one.title], ['Rare', 'Often']);
    });

    test('reversing "as found" reads the ranking backwards',
        () async {
      // There is no column to turn around here, so this is the one case the
      // reversal happens in Dart -- and the one it would be easiest to leave
      // doing nothing at all.
      final sectionId = await section();
      final first = await track('One');
      final second = await track('Two');
      final third = await track('Three');

      final items = await home.trackItems(
        [first, second, third],
        sectionId,
        inverted: true,
      );

      expect([for (final one in items) one.title], ['Three', 'Two', 'One']);
    });

    test('reversing "as found" reaches the kinds a song stands in for',
        () async {
      // Albums, artists and playlists come back through a different path
      // from songs, and that path does its own ordering.
      final sectionId = await section();
      final antenna = await album('Antenna');
      final zebra = await album('Zebra');
      final onAntenna = await track('One', albumId: antenna);
      final onZebra = await track('Two', albumId: zebra);

      final items = await home.albumItemsFor(
        [onAntenna, onZebra],
        sectionId,
        inverted: true,
      );

      expect([for (final one in items) one.title], ['Zebra', 'Antenna']);
    });

    test('a shuffle has no reverse to ask for', () async {
      // Offered nowhere in the UI, and harmless if it arrives anyway: the
      // alternative is an ORDER BY of RANDOM() DESC, which is neither more
      // nor less random but does look like somebody meant something by it.
      expect(HomeQuerySort.random.canInvert, isFalse);
      expect(HomeQuerySort.releaseYear.canInvert, isTrue);
    });

    test('the options offered depend on what is being looked for', () async {
      // A release year means nothing for an artist and a track count means
      // nothing for one song.
      expect(
        HomeQuerySort.forType(HomeQueryType.artist),
        isNot(contains(HomeQuerySort.releaseYear)),
      );
      expect(
        HomeQuerySort.forType(HomeQueryType.track),
        isNot(contains(HomeQuerySort.trackCount)),
      );
      expect(
        HomeQuerySort.forType(HomeQueryType.album),
        contains(HomeQuerySort.releaseYear),
      );
      // A mixed answer can only be ordered by what every kind in it shares.
      expect(
        HomeQuerySort.forType(HomeQueryType.any),
        [
          HomeQuerySort.matched,
          HomeQuerySort.name,
          HomeQuerySort.random,
        ],
      );
      // "As found" is always available, because it is always meaningful.
      for (final type in HomeQueryType.values) {
        expect(
          HomeQuerySort.forType(type),
          contains(HomeQuerySort.matched),
          reason: type.name,
        );
      }
    });

    test('the sentence mentions the order only when there is one', () async {
      final sectionId = await section();
      final plain = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
      );
      await home.setItemQuery(
        plain,
        'tag:hardcore',
        type: HomeQueryType.album,
        sort: HomeQuerySort.matched,
      );

      var page = await home.watchHome().first;
      expect(
        page.single.items.single.querySentence,
        'Albums where tag:hardcore',
      );

      await home.setItemQuery(
        plain,
        'tag:hardcore',
        type: HomeQueryType.album,
        sort: HomeQuerySort.releaseYear,
      );

      page = await home.watchHome().first;
      expect(
        page.single.items.single.querySentence,
        'Albums where tag:hardcore, by release year',
      );

      await home.setItemQuery(
        plain,
        'tag:hardcore',
        type: HomeQueryType.album,
        sort: HomeQuerySort.releaseYear,
        inverted: true,
      );

      page = await home.watchHome().first;
      expect(
        page.single.items.single.querySentence,
        'Albums where tag:hardcore, by release year, reversed',
      );
    });

    test('a reversed "as found" says so, where a plain one says nothing',
        () async {
      // The sort is normally left out when it is the default, because it
      // tells the reader nothing. Reversed it is the only sign the list is
      // deliberately back to front rather than simply strange.
      final sectionId = await section();
      final item = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.album,
        queryInverted: true,
      );
      expect(item, isPositive);

      final page = await home.watchHome().first;
      expect(
        page.single.items.single.querySentence,
        'Albums where tag:hardcore, last match first',
      );
    });
  });

  group('a section filled from favourites', () {
    Future<void> heart(int id) =>
        (db.update(db.tracks)..where((t) => t.id.equals(id)))
            .write(const TracksCompanion(isFavorite: Value(true)));
    Future<void> heartAlbum(int id) =>
        (db.update(db.albums)..where((a) => a.id.equals(id)))
            .write(const AlbumsCompanion(isFavorite: Value(true)));
    Future<void> heartArtist(int id) =>
        (db.update(db.artists)..where((a) => a.id.equals(id)))
            .write(const ArtistsCompanion(isFavorite: Value(true)));

    test('songs: only the ones with a heart, A to Z whatever the case',
        () async {
      final bravo = await track('Bravo');
      final alpha = await track('alpha');
      await track('Nobody hearted me');
      await heart(bravo);
      await heart(alpha);

      final found = await home.favourites(HomeItemKind.track, 10);

      expect([for (final one in found) one.title], ['alpha', 'Bravo']);
      expect(found.every((one) => one.kind == HomeItemKind.track), isTrue);
      expect(found.first.refId, alpha, reason: 'it points at the real song');
    });

    test('albums come with their artist on the second line', () async {
      final who = await artist('PinocchioP');
      final loved = await album('Antenna', artistId: who);
      await album('Not this one', artistId: who);
      await heartAlbum(loved);

      final found = await home.favourites(HomeItemKind.album, 10);

      expect(found.single.title, 'Antenna');
      expect(found.single.subtitle, 'PinocchioP');
      expect(found.single.kind, HomeItemKind.album);
    });

    test('artists are listed by name', () async {
      final zed = await artist('Zed');
      final amy = await artist('Amy');
      await artist('Unloved');
      await heartArtist(zed);
      await heartArtist(amy);

      final found = await home.favourites(HomeItemKind.artist, 10);

      expect([for (final one in found) one.title], ['Amy', 'Zed']);
      expect(found.first.kind, HomeItemKind.artist);
    });

    test('they stop at the limit, from the start of the alphabet', () async {
      for (final name in ['Echo', 'Bravo', 'Delta', 'Alpha', 'Charlie']) {
        await heart(await track(name));
      }

      final found = await home.favourites(HomeItemKind.track, 3);

      expect([for (final one in found) one.title], ['Alpha', 'Bravo', 'Charlie']);
    });

    test('its items are marked as not the user\'s to rearrange', () async {
      await heart(await track('Loved'));

      final found = await home.favourites(HomeItemKind.track, 10);

      expect(found.single.isComputed, isTrue);
    });

    test('taking the heart away takes it off the list', () async {
      final id = await track('Fickle');
      await heart(id);
      expect(await home.favourites(HomeItemKind.track, 10), hasLength(1));

      await (db.update(db.tracks)..where((t) => t.id.equals(id)))
          .write(const TracksCompanion(isFavorite: Value(false)));

      expect(await home.favourites(HomeItemKind.track, 10), isEmpty);
    });

    test('each source fills its section with its own kind', () async {
      await heart(await track('A song'));
      await heartAlbum(await album('An album'));
      await heartArtist(await artist('An artist'));
      for (final source in [
        HomeSectionSource.favouriteTracks,
        HomeSectionSource.favouriteAlbums,
        HomeSectionSource.favouriteArtists,
      ]) {
        await section(title: source.label, source: source);
      }

      final page = await home.watchHome().first;

      expect({for (final s in page) s.title: s.items.single.title}, {
        'Favourite songs': 'A song',
        'Favourite albums': 'An album',
        'Favourite artists': 'An artist',
      });
    });

    test('a kind with no heart to look at lists nothing', () async {
      expect(await home.favourites(HomeItemKind.playlist, 10), isEmpty);
      expect(await home.favourites(HomeItemKind.collection, 10), isEmpty);
    });
  });

  group('gathering a search\'s answers under headings', () {
    /// A song with a year of its own, which `track` cannot give.
    Future<int> song(String title, {int? albumId, int? year}) =>
        db.into(db.tracks).insert(TracksCompanion.insert(
              title: title,
              nameKey: title.toLowerCase(),
              albumId: Value(albumId),
              releaseYear: Value(year),
            ));

    Future<void> credit(int trackId, int artistId) =>
        db.into(db.trackCredits).insert(
              TrackCreditsCompanion.insert(trackId: trackId, artistId: artistId),
            );

    test('by album: one heading per album, however the order cut it',
        () async {
      // Songs from two albums arriving interleaved, as a sort by name would
      // leave them. A heading wherever the album changed would be four
      // headings and two pairs of them with the same name.
      final sectionId = await section();
      final first = await album('First Light');
      final second = await album('Second Wind');
      final a1 = await song('Alpha', albumId: first);
      final b1 = await song('Bravo', albumId: second);
      final a2 = await song('Charlie', albumId: first);
      final b2 = await song('Delta', albumId: second);

      final items = await home.trackItems([a1, b1, a2, b2], sectionId);
      final grouped = await home.grouped(items, HomeQueryGroup.album);

      expect([for (final one in grouped) one.title],
          ['Alpha', 'Charlie', 'Bravo', 'Delta'],
          reason: 'each album gathered, in the order it was first met');
      expect([for (final one in grouped) one.group],
          ['First Light', 'First Light', 'Second Wind', 'Second Wind']);
    });

    test('a song with no album sits under the same words a playlist uses',
        () async {
      final sectionId = await section();
      final loose = await song('Loose');

      final grouped = await home.grouped(
        await home.trackItems([loose], sectionId),
        HomeQueryGroup.album,
      );

      expect(grouped.single.group, 'No album');
    });

    test('by artist: under whoever is credited as the main artist', () async {
      final sectionId = await section();
      final amy = await artist('Amy');
      final zed = await artist('Zed');
      final one = await song('One');
      final two = await song('Two');
      final three = await song('Three');
      await credit(one, zed);
      await credit(two, amy);
      await credit(three, zed);

      final grouped = await home.grouped(
        await home.trackItems([one, two, three], sectionId),
        HomeQueryGroup.artist,
      );

      expect([for (final s in grouped) s.title], ['One', 'Three', 'Two']);
      expect([for (final s in grouped) s.group], ['Zed', 'Zed', 'Amy']);
    });

    test('a song nobody is credited on is "Unknown artist"', () async {
      final sectionId = await section();
      final orphan = await song('Orphan');

      final grouped = await home.grouped(
        await home.trackItems([orphan], sectionId),
        HomeQueryGroup.artist,
      );

      expect(grouped.single.group, 'Unknown artist');
    });

    test('by year: the song\'s own, else its album\'s, else unknown', () async {
      final sectionId = await section();
      final from2005 = await db.into(db.albums).insert(AlbumsCompanion.insert(
            title: 'Old',
            nameKey: 'old',
            releaseYear: const Value(2005),
          ));
      final own = await song('Own year', year: 2020);
      final inherited = await song('Inherited', albumId: from2005);
      final none = await song('Undated');

      final grouped = await home.grouped(
        await home.trackItems([own, inherited, none], sectionId),
        HomeQueryGroup.releaseYear,
      );

      expect([for (final s in grouped) s.group], ['2020', '2005', 'Unknown year']);
    });

    test('albums gather under an artist or a year', () async {
      final sectionId = await section();
      final amy = await artist('Amy');
      final zed = await artist('Zed');
      final x = await db.into(db.albums).insert(AlbumsCompanion.insert(
            title: 'X',
            nameKey: 'x',
            albumArtistId: Value(zed),
            releaseYear: const Value(1999),
          ));
      final y = await db.into(db.albums).insert(AlbumsCompanion.insert(
            title: 'Y',
            nameKey: 'y',
            albumArtistId: Value(amy),
            releaseYear: const Value(1999),
          ));
      final z = await db.into(db.albums).insert(AlbumsCompanion.insert(
            title: 'Z',
            nameKey: 'z',
            albumArtistId: Value(zed),
            releaseYear: const Value(2010),
          ));
      final onX = await song('on x', albumId: x);
      final onY = await song('on y', albumId: y);
      final onZ = await song('on z', albumId: z);
      final albums = await home.albumItemsFor([onX, onY, onZ], sectionId);

      final byArtist = await home.grouped(albums, HomeQueryGroup.artist);
      expect([for (final a in byArtist) a.title], ['X', 'Z', 'Y']);
      expect([for (final a in byArtist) a.group], ['Zed', 'Zed', 'Amy']);

      final byYear = await home.grouped(albums, HomeQueryGroup.releaseYear);
      expect([for (final a in byYear) a.title], ['X', 'Y', 'Z']);
      expect([for (final a in byYear) a.group], ['1999', '1999', '2010']);
    });

    test('an album is not gathered under itself, and is handed back as it was',
        () async {
      final sectionId = await section();
      final record = await album('Alone');
      final on = await song('On it', albumId: record);
      final albums = await home.albumItemsFor([on], sectionId);

      final grouped = await home.grouped(albums, HomeQueryGroup.album);

      expect(grouped.single.group, isNull);
    });

    test('no grouping hands the list back untouched', () async {
      final sectionId = await section();
      final items = await home.trackItems([await song('One')], sectionId);

      expect(identical(await home.grouped(items, HomeQueryGroup.none), items),
          isTrue);
    });

    test('artists and playlists have nothing to be gathered by', () async {
      final sectionId = await section();
      final who = await artist('Amy');
      final on = await song('On');
      await credit(on, who);
      final artists = await home.artistItemsFor([on], sectionId);

      final grouped = await home.grouped(artists, HomeQueryGroup.album);

      expect(grouped.single.group, isNull);
    });

    test('nothing in, nothing out', () async {
      expect(await home.grouped(const [], HomeQueryGroup.album), isEmpty);
    });

    test('a group keeps the order its songs were given in', () async {
      final sectionId = await section();
      final record = await album('One Record');
      final zulu = await song('Zulu', albumId: record);
      final alpha = await song('Alpha', albumId: record);

      final grouped = await home.grouped(
        await home.trackItems([zulu, alpha], sectionId),
        HomeQueryGroup.album,
      );

      expect([for (final s in grouped) s.title], ['Zulu', 'Alpha'],
          reason: 'the sort is the search\'s to decide, not the grouping\'s');
    });
  });

  group('what a search stores about grouping and duplicates', () {
    test('a new search starts ungrouped and leaving nothing out', () async {
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
      );

      final item = (await home.watchHome().first).single.items.single;

      expect(item.queryGroup, HomeQueryGroup.none);
      expect(item.queryExcludeDuplicates, isFalse);
    });

    test('both are stored when the search is added, and read back', () async {
      final sectionId = await section();
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryGroup: HomeQueryGroup.album,
        queryExcludeDuplicates: true,
      );

      final item = (await home.watchHome().first).single.items.single;

      expect(item.queryGroup, HomeQueryGroup.album);
      expect(item.queryExcludeDuplicates, isTrue);
    });

    test('rewriting a search changes them, and omitting them leaves them',
        () async {
      final sectionId = await section();
      final id = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryGroup: HomeQueryGroup.artist,
        queryExcludeDuplicates: true,
      );

      // Not mentioned: what was there stays, the way sort does.
      await home.setItemQuery(id, 'tag:ambient', type: HomeQueryType.track);
      var item = (await home.watchHome().first).single.items.single;
      expect(item.queryGroup, HomeQueryGroup.artist);
      expect(item.queryExcludeDuplicates, isTrue);

      await home.setItemQuery(
        id,
        'tag:ambient',
        type: HomeQueryType.track,
        group: HomeQueryGroup.releaseYear,
        excludeDuplicates: false,
      );
      item = (await home.watchHome().first).single.items.single;
      expect(item.queryGroup, HomeQueryGroup.releaseYear);
      expect(item.queryExcludeDuplicates, isFalse);
    });

    test('an unrecognised grouping reads back as none, not as a crash',
        () async {
      final sectionId = await section();
      final id = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
      );
      await db.customStatement(
        "UPDATE home_items SET query_group = 'byMood' WHERE id = $id",
      );

      final item = (await home.watchHome().first).single.items.single;

      expect(item.queryGroup, HomeQueryGroup.none);
    });
  });

  group('a search as a tile or as a block', () {
    Future<int> collection(int sectionId) => home.addItem(
          sectionId: sectionId,
          kind: HomeItemKind.collection,
          label: 'Box',
        );

    Future<HomeItemView> only(int id) async {
      HomeItemView? walk(List<HomeItemView> items) {
        for (final item in items) {
          if (item.id == id) return item;
          final inner = walk(item.children);
          if (inner != null) return inner;
        }
        return null;
      }

      final page = await home.watchHome().first;
      return walk([for (final s in page) ...s.items])!;
    }

    test('one inside a collection is a block unless it is asked to be a tile',
        () async {
      final sectionId = await section();
      final box = await collection(sectionId);
      final block = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );
      final tile = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:b',
        queryAsTile: true,
      );

      expect((await only(block)).queryAsTile, isFalse);
      expect((await only(block)).isSearchBlock, isTrue);
      expect((await only(tile)).queryAsTile, isTrue);
      expect((await only(tile)).isSearchBlock, isFalse);
    });

    test('one at the top of a section is a tile whatever was asked', () async {
      // There is no inline listing to be had in a section's grid, so the
      // flag is kept true for it -- which is what lets it arrive in a
      // collection as the tile it was.
      final sectionId = await section();
      final plain = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );
      final refused = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:b',
        queryAsTile: false,
      );

      expect((await only(plain)).queryAsTile, isTrue);
      expect((await only(refused)).queryAsTile, isTrue);
    });

    test('nothing but a search has the flag set for it', () async {
      final sectionId = await section();
      final box = await collection(sectionId);

      expect((await only(box)).queryAsTile, isFalse);
    });

    test('a search can be turned into a tile and back, in place', () async {
      final sectionId = await section();
      final box = await collection(sectionId);
      final id = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );

      await home.setQueryAsTile(id, true);
      expect((await only(id)).queryAsTile, isTrue);

      await home.setQueryAsTile(id, false);
      expect((await only(id)).queryAsTile, isFalse);
    });

    test('moving a search says how it shows where it lands', () async {
      final sectionId = await section();
      final box = await collection(sectionId);
      final id = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );

      await home.moveItem(id, sectionId: sectionId, newParentId: box, asTile: true);
      expect((await only(id)).queryAsTile, isTrue);

      await home.moveItem(id, sectionId: sectionId, newParentId: box, asTile: false);
      expect((await only(id)).queryAsTile, isFalse);

      // Silent about it: left as it was, which is how a drop onto a
      // collection carries the search in as whatever it already was.
      await home.setQueryAsTile(id, true);
      await home.moveItem(id, sectionId: sectionId, newParentId: box);
      expect((await only(id)).queryAsTile, isTrue);
    });

    test('moving a search to the top of a section makes it a tile', () async {
      final sectionId = await section();
      final box = await collection(sectionId);
      final id = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );

      // Even asked to be a block: a section's grid has nowhere to list one.
      await home.moveItem(id, sectionId: sectionId, asTile: false);

      expect((await only(id)).queryAsTile, isTrue);
    });

    test('moving anything else leaves the flag alone', () async {
      final sectionId = await section();
      final box = await collection(sectionId);
      final other = await collection(sectionId);

      await home.moveItem(other, sectionId: sectionId, newParentId: box, asTile: true);

      expect((await only(other)).queryAsTile, isFalse);
    });

    test('a search carried into a collection arrives as the tile it was',
        () async {
      final sectionId = await section();
      final box = await collection(sectionId);
      final id = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );

      await home.moveItem(id, sectionId: sectionId, newParentId: box);

      final moved = await only(id);
      expect(moved.queryAsTile, isTrue);
      expect(moved.isSearchBlock, isFalse);
    });
  });

  group('a collection holding only a search', () {
    Future<List<HomeItemView>> top() async =>
        (await home.watchHome().first).single.items;

    test('is replaced by that search, in its own place', () async {
      final sectionId = await section();
      final first = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'First',
      );
      final box = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'The Shimmering Voyage',
      );
      final last = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Last',
      );
      final search = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:voyage',
      );

      expect(await home.unwrapSearch(box), isTrue);

      final items = await top();
      expect([for (final i in items) i.id], [first, search, last],
          reason: 'where the collection was, between its neighbours');
      expect(items[1].kind, HomeItemKind.query);
      expect(items[1].queryAsTile, isTrue);
      expect(items.any((i) => i.id == box), isFalse,
          reason: 'the collection itself is gone');
    });

    test('keeps what the collection\'s tile said: its name and its picture',
        () async {
      final sectionId = await section();
      final imageId = await db.into(db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc',
              storedPath: 'ab/abc.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      final box = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'The Shimmering Voyage',
      );
      await home.setItemImage(box, imageId);
      await home.setItemArtworkMode(box, HomeArtworkMode.single);
      final search = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        label: 'Its own name',
        query: 'tag:voyage',
      );

      await home.unwrapSearch(box);

      final tile = (await top()).singleWhere((i) => i.id == search);
      expect(tile.label, 'The Shimmering Voyage',
          reason: 'what somebody is used to finding it by');
      expect(tile.imagePath, 'ab/abc.jpg');
      expect(tile.artworkMode, HomeArtworkMode.single);
    });

    test('keeps the search\'s own name when the collection had none', () async {
      final sectionId = await section();
      final box = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
      );
      final search = await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        label: 'Its own name',
        query: 'tag:voyage',
      );

      await home.unwrapSearch(box);

      expect((await top()).singleWhere((i) => i.id == search).label,
          'Its own name');
    });

    test('inside another collection, lands in that one', () async {
      final sectionId = await section();
      final outer = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Outer',
      );
      final inner = await home.addItem(
        sectionId: sectionId,
        parentId: outer,
        kind: HomeItemKind.collection,
        label: 'Inner',
      );
      final search = await home.addItem(
        sectionId: sectionId,
        parentId: inner,
        kind: HomeItemKind.query,
        query: 'tag:voyage',
      );

      await home.unwrapSearch(inner);

      final children = (await top()).single.children;
      expect([for (final c in children) c.id], [search]);
    });

    test('is left alone when it holds anything else as well', () async {
      final sectionId = await section();
      final albumId = await album('Antenna');
      final box = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );
      await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        query: 'tag:voyage',
      );
      await home.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.album,
        refId: albumId,
      );

      expect(await home.unwrapSearch(box), isFalse);

      final items = await top();
      expect(items.single.id, box);
      expect(items.single.children, hasLength(2));
    });

    test('is left alone when it holds two searches, or none', () async {
      final sectionId = await section();
      final two = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Two',
      );
      for (final rule in ['tag:a', 'tag:b']) {
        await home.addItem(
          sectionId: sectionId,
          parentId: two,
          kind: HomeItemKind.query,
          query: rule,
        );
      }
      final none = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'None',
      );

      expect(await home.unwrapSearch(two), isFalse);
      expect(await home.unwrapSearch(none), isFalse);
      expect(await top(), hasLength(2));
    });

    test('is not something a search or an album can be asked of', () async {
      final sectionId = await section();
      final search = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:a',
      );

      expect(await home.unwrapSearch(search), isFalse);
      expect(await home.unwrapSearch(9999), isFalse);
      expect(await top(), hasLength(1));
    });
  });

  group('what a search says it is, with grouping and duplicates', () {
    HomeItemView search({
      HomeQueryType type = HomeQueryType.track,
      HomeQuerySort sort = HomeQuerySort.matched,
      bool inverted = false,
      HomeQueryGroup group = HomeQueryGroup.none,
      bool exclude = false,
    }) =>
        HomeItemView(
          id: 1,
          kind: HomeItemKind.query,
          title: 'Untitled',
          query: 'tag:hardcore',
          queryType: type,
          querySort: sort,
          queryInverted: inverted,
          queryGroup: group,
          queryExcludeDuplicates: exclude,
        );

    test('a plain search says only what it looks for', () {
      expect(search().querySentence, 'Songs where tag:hardcore');
    });

    test('a grouped one says so, after the order', () {
      expect(search(group: HomeQueryGroup.album).querySentence,
          'Songs where tag:hardcore, grouped by album');
      expect(
        search(sort: HomeQuerySort.name, group: HomeQueryGroup.artist)
            .querySentence,
        'Songs where tag:hardcore, by name, grouped by artist',
      );
      expect(search(group: HomeQueryGroup.releaseYear).querySentence,
          'Songs where tag:hardcore, grouped by year');
    });

    test('one that leaves out duplicates says that last', () {
      expect(search(exclude: true).querySentence,
          'Songs where tag:hardcore, without duplicates');
      expect(
        search(
          sort: HomeQuerySort.name,
          inverted: true,
          group: HomeQueryGroup.album,
          exclude: true,
        ).querySentence,
        'Songs where tag:hardcore, by name, reversed, grouped by album, '
        'without duplicates',
      );
    });

    test('a grouping the type cannot obey is not claimed', () {
      // The column may still hold one from before the type changed; a
      // sentence saying it was applied would describe something not happening.
      expect(
        search(type: HomeQueryType.artist, group: HomeQueryGroup.album)
            .querySentence,
        'Artists where tag:hardcore',
      );
      expect(
        search(type: HomeQueryType.album, group: HomeQueryGroup.album)
            .querySentence,
        'Albums where tag:hardcore',
      );
    });
  });

  group('what each type can be grouped by', () {
    test('songs: an album, an artist or a year', () {
      expect(HomeQueryGroup.forType(HomeQueryType.track), [
        HomeQueryGroup.none,
        HomeQueryGroup.album,
        HomeQueryGroup.artist,
        HomeQueryGroup.releaseYear,
      ]);
    });

    test('albums: an artist or a year, but not themselves', () {
      expect(HomeQueryGroup.forType(HomeQueryType.album), [
        HomeQueryGroup.none,
        HomeQueryGroup.artist,
        HomeQueryGroup.releaseYear,
      ]);
    });

    test('everything else has nothing to be gathered by', () {
      for (final type in [
        HomeQueryType.artist,
        HomeQueryType.playlist,
        HomeQueryType.any,
      ]) {
        expect(HomeQueryGroup.forType(type), [HomeQueryGroup.none],
            reason: type.name);
      }
    });

    test('every type can be left ungrouped', () {
      for (final type in HomeQueryType.values) {
        expect(HomeQueryGroup.forType(type), contains(HomeQueryGroup.none),
            reason: type.name);
      }
    });
  });

  group('what a collection tile shows', () {
    /// An item with a picture, of whichever kind.
    HomeItemView pictured(
      String title, {
      required int id,
      required String path,
      HomeItemKind kind = HomeItemKind.album,
    }) =>
        HomeItemView(
          id: id,
          kind: kind,
          title: title,
          refId: id,
          imagePath: path,
        );

    test('the first four of its contents, in order', () async {
      final collection = HomeItemView(
        id: 1,
        kind: HomeItemKind.collection,
        title: 'Mixed',
        children: [
          for (var i = 0; i < 6; i++)
            pictured('Album $i', id: i + 10, path: 'cover-$i.jpg'),
        ],
      );

      expect(
        [for (final cover in collection.covers()) cover.path],
        ['cover-0.jpg', 'cover-1.jpg', 'cover-2.jpg', 'cover-3.jpg'],
      );
    });

    test('an artist among them is marked round', () async {
      // Round means a person everywhere else in the app, and a quartered
      // tile would be the one place it did not.
      final collection = HomeItemView(
        id: 1,
        kind: HomeItemKind.collection,
        title: 'Mixed',
        children: [
          pictured('An album', id: 10, path: 'a.jpg'),
          pictured(
            'A person',
            id: 11,
            path: 'b.jpg',
            kind: HomeItemKind.artist,
          ),
        ],
      );

      final covers = collection.covers();
      expect(covers.map((c) => c.round).toList(), [false, true]);
    });

    test('the same picture twice counts once', () async {
      // Six albums by one artist should not offer that face six times.
      final collection = HomeItemView(
        id: 1,
        kind: HomeItemKind.collection,
        title: 'Mixed',
        children: [
          pictured('One', id: 10, path: 'same.jpg'),
          pictured('Two', id: 11, path: 'same.jpg'),
          pictured('Three', id: 12, path: 'other.jpg'),
        ],
      );

      expect(
        [for (final cover in collection.covers()) cover.path],
        ['same.jpg', 'other.jpg'],
      );
    });

    test('a picture of its own wins over composing one', () async {
      final collection = HomeItemView(
        id: 1,
        kind: HomeItemKind.collection,
        title: 'Mixed',
        imagePath: 'chosen.jpg',
        children: [pictured('One', id: 10, path: 'ignored.jpg')],
      );

      expect(collection.covers().first.path, 'chosen.jpg');
    });

    test('it reaches into a nested collection for them', () async {
      // A collection of collections whose own tiles are mosaics would
      // otherwise compose a mosaic of nothing.
      final collection = HomeItemView(
        id: 1,
        kind: HomeItemKind.collection,
        title: 'Outer',
        children: [
          HomeItemView(
            id: 2,
            kind: HomeItemKind.collection,
            title: 'Inner',
            children: [pictured('Deep', id: 10, path: 'deep.jpg')],
          ),
        ],
      );

      expect([for (final c in collection.covers()) c.path], ['deep.jpg']);
    });

    // What a collection *inside* another one lends it. The tile of the outer one
    // is made of one picture for each item in it, so a change to the picture of
    // any of the first four has to show -- which it did not, because the first
    // collection's whole contents used to be poured in and took every cell.
    group('what a collection inside lends', () {
      HomeItemView box(
        String title,
        List<HomeItemView> inside, {
        required int id,
        String? chosen,
        HomeArtworkMode mode = HomeArtworkMode.quadrant,
        List<String?> pins = const [],
      }) =>
          HomeItemView(
            id: id,
            kind: HomeItemKind.collection,
            title: title,
            children: inside,
            imagePath: chosen,
            artworkMode: mode,
            quadrantPaths: pins,
          );

      List<String> made(HomeItemView item) =>
          [for (final c in item.covers()) c.path];
      List<String> shown(HomeItemView item) =>
          [for (final c in item.paintedCovers()) c.path];

      test('is one picture for each, however much each one holds', () {
        // Four collections, each with a picture chosen for it and three albums
        // of its own. Poured in whole, the first took all four cells.
        final outer = box(
          'Outer',
          [
            for (var k = 1; k <= 4; k++)
              box(
                'Kid $k',
                [
                  for (var a = 1; a <= 3; a++)
                    pictured('Album $k.$a',
                        id: k * 10 + a, path: 'album-$k-$a.jpg'),
                ],
                id: 100 + k,
                chosen: 'chosen-$k.jpg',
                mode: HomeArtworkMode.single,
              ),
          ],
          id: 1,
        );

        expect(shown(outer),
            ['chosen-1.jpg', 'chosen-2.jpg', 'chosen-3.jpg', 'chosen-4.jpg']);
      });

      test('one that holds a lot cannot take the cells of those after it', () {
        final outer = box(
          'Outer',
          [
            box(
              'First',
              [
                for (var a = 1; a <= 4; a++)
                  pictured('In first $a', id: 10 + a, path: 'first-$a.jpg'),
              ],
              id: 2,
            ),
            box('Second', const [],
                id: 3, chosen: 'second.jpg', mode: HomeArtworkMode.single),
          ],
          id: 1,
        );

        expect(shown(outer), ['first-1.jpg', 'second.jpg']);
      });

      test('is the picture chosen for it, and not what it holds', () {
        final outer = box(
          'Outer',
          [
            box(
              'Inner',
              [pictured('Inside', id: 10, path: 'inside.jpg')],
              id: 2,
              chosen: 'chosen.jpg',
              mode: HomeArtworkMode.single,
            ),
            pictured('After', id: 11, path: 'after.jpg'),
          ],
          id: 1,
        );

        expect(made(outer), ['chosen.jpg', 'after.jpg']);
      });

      test('is the first picture it shows, when nothing was chosen for it', () {
        final outer = box(
          'Outer',
          [
            box(
              'Inner',
              [
                pictured('X', id: 10, path: 'x.jpg'),
                pictured('Y', id: 11, path: 'y.jpg'),
              ],
              id: 2,
            ),
            pictured('Z', id: 12, path: 'z.jpg'),
          ],
          id: 1,
        );

        expect(made(outer), ['x.jpg', 'z.jpg']);
      });

      test('is a picture pinned to one of its quarters, wherever the quarter is',
          () {
        // Pinning is choosing: the tile may show the pin in its third quarter, but
        // it is still the picture somebody picked for it.
        final outer = box(
          'Outer',
          [
            box(
              'Inner',
              [pictured('X', id: 10, path: 'x.jpg')],
              id: 2,
              pins: const [null, null, 'pin.jpg', null],
            ),
          ],
          id: 1,
        );

        expect(made(outer), ['pin.jpg']);
      });

      test('is the first of several pinned pictures', () {
        final outer = box(
          'Outer',
          [
            box(
              'Inner',
              [pictured('X', id: 10, path: 'x.jpg')],
              id: 2,
              pins: const [null, 'second.jpg', 'third.jpg', null],
            ),
          ],
          id: 1,
        );

        expect(made(outer), ['second.jpg']);
      });

      test('ignores pins when it shows one whole picture', () {
        // They are dormant in Picture mode: what the tile shows is one picture,
        // and the first it would have composed is the one it falls back to.
        final outer = box(
          'Outer',
          [
            box(
              'Inner',
              [pictured('X', id: 10, path: 'x.jpg')],
              id: 2,
              mode: HomeArtworkMode.single,
              pins: const ['pin.jpg'],
            ),
          ],
          id: 1,
        );

        expect(made(outer), ['x.jpg']);
      });

      test('keeps the shape of a person, whether found or pinned', () {
        final artist = pictured('A person',
            id: 10, path: 'face.jpg', kind: HomeItemKind.artist);
        final found = box('Found', [artist], id: 2);
        final pinned = box('Pinned', [artist],
            id: 3, pins: const ['face.jpg']);

        expect(box('Outer', [found], id: 1).covers().single.round, isTrue);
        expect(box('Outer', [pinned], id: 1).covers().single.round, isTrue);
      });

      test('a search tile lends the picture chosen for it', () {
        final outer = box(
          'Outer',
          [
            const HomeItemView(
              id: 2,
              kind: HomeItemKind.query,
              title: 'A search',
              queryAsTile: true,
              imagePath: 'search.jpg',
              artworkMode: HomeArtworkMode.single,
            ),
            pictured('After', id: 11, path: 'after.jpg'),
          ],
          id: 1,
        );

        expect(made(outer), ['search.jpg', 'after.jpg']);
      });

      test('one with nothing to lend is skipped, and the next takes its cell',
          () {
        final outer = box(
          'Outer',
          [
            const HomeItemView(
              id: 2,
              kind: HomeItemKind.query,
              title: 'A search',
              queryAsTile: true,
            ),
            box('Empty', const [], id: 3),
            pictured('A', id: 11, path: 'a.jpg'),
            pictured('B', id: 12, path: 'b.jpg'),
          ],
          id: 1,
        );

        expect(made(outer), ['a.jpg', 'b.jpg']);
      });

      test('two lending the same picture count once', () {
        final outer = box(
          'Outer',
          [
            box('One', const [],
                id: 2, chosen: 'same.jpg', mode: HomeArtworkMode.single),
            pictured('Two', id: 11, path: 'same.jpg'),
            pictured('Three', id: 12, path: 'other.jpg'),
          ],
          id: 1,
        );

        expect(made(outer), ['same.jpg', 'other.jpg']);
      });

      test('nesting past the bound is left alone rather than followed forever',
          () {
        // Nothing can build a collection inside itself, and twelve deep is not
        // an arrangement anybody makes; the point is that it comes back.
        var inner = pictured('Deep', id: 10, path: 'deep.jpg');
        for (var level = 0; level < 12; level++) {
          inner = box('Level $level', [inner], id: 100 + level);
        }

        expect(made(inner), isEmpty);
      });
    });
  });

  group('choosing a collection picture', () {
    test('one of its own items can be made the picture', () async {
      final sectionId = await section();
      final imageId = await db.into(db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc',
              storedPath: 'ab/abc.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      final collectionId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );

      final ok = await home.setItemImageFromPath(collectionId, 'ab/abc.jpg');

      expect(ok, isTrue);
      final page = await home.watchHome().first;
      expect(page.single.items.single.imagePath, 'ab/abc.jpg');
      expect(imageId, isNotNull);
    });

    test('a path nothing is stored under is refused, not guessed at',
        () async {
      final sectionId = await section();
      final collectionId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );

      expect(
        await home.setItemImageFromPath(collectionId, 'nope/missing.jpg'),
        isFalse,
      );
    });

    test('clearing it goes back to composing one', () async {
      final sectionId = await section();
      await db.into(db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc',
              storedPath: 'ab/abc.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      final collectionId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );
      await home.setItemImageFromPath(collectionId, 'ab/abc.jpg');

      await home.setItemImage(collectionId, null);

      final page = await home.watchHome().first;
      expect(page.single.items.single.imagePath, isNull);
    });

    test('a custom file needs a store, and says so rather than half-working',
        () async {
      // This repository is built without one in tests that only read and
      // rearrange; the real provider always passes it.
      final sectionId = await section();
      final collectionId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );

      expect(
        await home.setItemPicture(collectionId, File('nothing.png')),
        isFalse,
      );
    });
  });

  group('a picture cut out of a larger one', () {
    late Directory root;
    late HomeRepository withStore;

    setUp(() {
      root = Directory.systemTemp.createTempSync('marmelade_cut_');
      withStore = HomeRepository(db, artStore: ArtStore(root));
    });
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold a file a moment longer.
      }
    });

    /// A PNG of [size] by [size], as far as the store can tell: its header is
    /// all that is read, which is why a few bytes of padding stand in for the
    /// picture. [noise] makes two of the same size differ.
    Uint8List png(int size, {int noise = 0}) {
      final bytes = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final ihdr = Uint8List(25);
      final view = ByteData.view(ihdr.buffer);
      view.setUint32(0, 13);
      ihdr.setRange(4, 8, 'IHDR'.codeUnits);
      view.setUint32(8, size);
      view.setUint32(12, size);
      bytes
        ..add(ihdr)
        ..add(List.filled(64 + noise, noise & 0xFF));
      return bytes.toBytes();
    }

    test('is stored, and recorded as a picture chosen by hand', () async {
      final path = await withStore.storePictureBytes(png(300));

      expect(path, isNotNull);
      expect(ArtStore(root).fileFor(path!).existsSync(), isTrue);
      final row = await db.select(db.images).getSingle();
      expect(row.storedPath, path);
      expect(row.kind, ImageKind.userProvided);
      expect((row.width, row.height), (300, 300));
      expect(row.sourceDescription, contains('cut out by hand'));
    });

    test('can be put on a collection straight away', () async {
      final sectionId = await section();
      final collectionId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );

      final path = await withStore.storePictureBytes(png(300));
      final ok = await withStore.setItemImageFromPath(collectionId, path!);

      expect(ok, isTrue);
      final page = await withStore.watchHome().first;
      expect(page.single.items.single.imagePath, path);
    });

    test('the same cut twice is stored once, under the same path', () async {
      final first = await withStore.storePictureBytes(png(300));
      final second = await withStore.storePictureBytes(png(300));

      expect(second, first);
      expect(await db.select(db.images).get(), hasLength(1));
    });

    test('a different cut is a picture of its own', () async {
      final first = await withStore.storePictureBytes(png(300));
      final second = await withStore.storePictureBytes(png(300, noise: 1));

      expect(second, isNot(first));
      expect(await db.select(db.images).get(), hasLength(2));
    });

    test('something that is not a picture is refused, and nothing is recorded',
        () async {
      final path = await withStore.storePictureBytes(
        Uint8List.fromList(List.filled(40, 3)),
      );

      expect(path, isNull);
      expect(await db.select(db.images).get(), isEmpty);
    });

    test('needs a store, and says so rather than half-working', () async {
      expect(await home.storePictureBytes(png(300)), isNull);
      expect(await db.select(db.images).get(), isEmpty);
    });
  });

  group('playing an item', () {
    test('an album plays in running order, not alphabetical', () async {
      final albumId = await album('Antenna');
      final second = await db.into(db.tracks).insert(TracksCompanion.insert(
            title: 'A second song',
            nameKey: 'a second song',
            albumId: Value(albumId),
            discNo: const Value(1),
            trackNo: const Value(2),
          ));
      final first = await db.into(db.tracks).insert(TracksCompanion.insert(
            title: 'Zebra',
            nameKey: 'zebra',
            albumId: Value(albumId),
            discNo: const Value(1),
            trackNo: const Value(1),
          ));

      expect(await home.tracksOfAlbum(albumId), [first, second]);
    });

    test('an artist plays everything they are credited on, guest spots too',
        () async {
      final who = await artist('Nanahira');
      final main = await track('Theirs');
      final guest = await track('Someone else\'s');
      await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: main,
            artistId: who,
          ));
      await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: guest,
            artistId: who,
            role: const Value(CreditRole.featured),
          ));

      expect(
        (await home.tracksOfArtist(who)).toSet(),
        {main, guest},
      );
    });
  });
}
