import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/data/repositories/smart_playlist_resolver.dart';
import 'package:marmelade/domain/models/home_views.dart';

/// What a search shows and plays once it has been told to leave out what is
/// already beside it, or to gather its answers under headings.
///
/// Through the real provider rather than the repository, because that is where
/// the two happen: the repository answers "which songs match" and "which
/// heading is this under", and it is the provider that knows what else is in
/// the container and in what order.
///
/// Every rule here is a bare word, which the resolver hands to a function
/// instead of the search index, so a test says exactly what "tag:hardcore"
/// finds without building an index to find it in. And every search is sorted
/// by name, since the resolver's own order is the album running order and a
/// test about *which* songs should not depend on it.
void main() {
  late MarmeladeDatabase db;
  late HomeRepository home;
  late int sectionId;

  /// What each rule finds, by its text.
  final finds = <String, List<int>>{};

  setUp(() async {
    finds.clear();
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    home = HomeRepository(db);
    await db.delete(db.homeSections).go();
    sectionId = await home.addSection(title: 'Mine');
  });
  tearDown(() => db.close());

  Future<int> album(String title) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
          ));

  Future<int> song(String title, {int? albumId}) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumId: Value(albumId),
          ));

  /// Puts a search in the section, or in a collection when [parentId] is set.
  Future<int> search(
    String rule, {
    int? parentId,
    bool exclude = false,
    HomeQueryType type = HomeQueryType.track,
    HomeQueryGroup group = HomeQueryGroup.none,
    bool asTile = false,
  }) =>
      home.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: HomeItemKind.query,
        query: rule,
        queryType: type,
        querySort: HomeQuerySort.name,
        queryGroup: group,
        queryExcludeDuplicates: exclude,
        queryAsTile: asTile,
      );

  /// Puts something in by hand.
  Future<int> pick(HomeItemKind kind, int refId, {int? parentId}) =>
      home.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: kind,
        refId: refId,
      );

  Future<int> collection({int? parentId}) => home.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: HomeItemKind.collection,
        label: 'A collection',
      );

  /// A container fed the page as it stands right now.
  ///
  /// A fixed page rather than the live stream: a search finds its neighbours
  /// in the page that was last read, so a test says which page that was by
  /// building it after the arrangement is made.
  Future<ProviderContainer> open() async {
    final page = await home.watchHome().first;
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        homeRepositoryProvider.overrideWithValue(home),
        smartPlaylistResolverProvider.overrideWithValue(
          SmartPlaylistResolver(
            db: db,
            searchTracks: (query, {int limit = 20000}) async =>
                finds[query] ?? const [],
          ),
        ),
        homeProvider.overrideWith((ref) => Stream.value(page)),
      ],
    );
    addTearDown(container.dispose);
    // Listened to, not merely read: a stream provider nobody is listening to is
    // paused, and its first value is never delivered. The page always has a
    // listener -- the home view itself -- which is why this is a test's
    // problem and not the provider's.
    container.listen(homeProvider, (_, _) {});
    await container.read(homeProvider.future);
    return container;
  }

  HomeItemView itemNamed(ProviderContainer container, int id) => container
      .read(homeProvider)
      .value!
      .siblingsOf(id)!
      .firstWhere((one) => one.id == id);

  /// The titles a search shows.
  Future<List<String>> shown(int searchId) async {
    final container = await open();
    final items = await container.read(homeQueryItemsProvider)(
      itemNamed(container, searchId),
    );
    return [for (final one in items) one.title];
  }

  group('leaving out duplicates', () {
    test('off, a search shows everything it finds', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      final box = await collection();
      await pick(HomeItemKind.track, one, parentId: box);
      final id = await search('rule', parentId: box);

      expect(await shown(id), ['One', 'Two']);
    });

    test('a song placed by hand beside it is left out', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      final box = await collection();
      await pick(HomeItemKind.track, one, parentId: box);
      final id = await search('rule', parentId: box, exclude: true);

      expect(await shown(id), ['Two']);
    });

    test('and so is one placed *below* it: by hand, position does not matter',
        () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      final box = await collection();
      final id = await search('rule', parentId: box, exclude: true);
      await pick(HomeItemKind.track, two, parentId: box);

      expect(await shown(id), ['One']);
    });

    test('an album placed by hand is left out of an album search', () async {
      final kept = await album('Kept');
      final placed = await album('Placed');
      finds['rule'] = [
        await song('on kept', albumId: kept),
        await song('on placed', albumId: placed),
      ];
      final box = await collection();
      await pick(HomeItemKind.album, placed, parentId: box);
      final id = await search(
        'rule',
        parentId: box,
        exclude: true,
        type: HomeQueryType.album,
      );

      expect(await shown(id), ['Kept']);
    });

    test('a song is not left out because its album is beside it', () async {
      // Different things: an album tile and a song tile are two items, and
      // neither stands in for the other. Which is the line "duplicate" is
      // drawn along.
      final record = await album('The Album');
      final inside = await song('Inside', albumId: record);
      finds['rule'] = [inside];
      final box = await collection();
      await pick(HomeItemKind.album, record, parentId: box);
      final id = await search('rule', parentId: box, exclude: true);

      expect(await shown(id), ['Inside']);
    });

    test('what a search *above* found is left out of the one below', () async {
      final one = await song('One');
      final two = await song('Two');
      final three = await song('Three');
      finds['first'] = [one, two];
      finds['second'] = [two, three];
      final box = await collection();
      await search('first', parentId: box);
      final below = await search('second', parentId: box, exclude: true);

      expect(await shown(below), ['Three']);
    });

    test('a search *below* is not counted, or two of them would empty each other',
        () async {
      final one = await song('One');
      final two = await song('Two');
      finds['first'] = [one, two];
      finds['second'] = [one, two];
      final box = await collection();
      final above = await search('first', parentId: box, exclude: true);
      await search('second', parentId: box, exclude: true);

      expect(await shown(above), ['One', 'Two']);
    });

    test('the one above counts for what it found, not for what it showed',
        () async {
      // The first search leaves out a hand-picked song, so it does not *show*
      // it. The second must still leave it out -- it is on the page either
      // way -- and still leave out what the first did show.
      final picked = await song('Picked');
      final found = await song('Found');
      final fresh = await song('Fresh');
      finds['first'] = [picked, found];
      finds['second'] = [picked, found, fresh];
      final box = await collection();
      await pick(HomeItemKind.track, picked, parentId: box);
      await search('first', parentId: box, exclude: true);
      final second = await search('second', parentId: box, exclude: true);

      expect(await shown(second), ['Fresh']);
    });

    test('what is inside a collection placed beside it counts as being there',
        () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      final outer = await collection();
      final inner = await collection(parentId: outer);
      await pick(HomeItemKind.track, one, parentId: inner);
      final id = await search('rule', parentId: outer, exclude: true);

      expect(await shown(id), ['Two']);
    });

    test('a search inside a collection above counts, for what it found',
        () async {
      final one = await song('One');
      final two = await song('Two');
      final three = await song('Three');
      finds['inner'] = [one, two];
      finds['rule'] = [one, two, three];
      final box = await collection();
      final above = await collection(parentId: box);
      await search('inner', parentId: above);
      final id = await search('rule', parentId: box, exclude: true);

      expect(await shown(id), ['Three']);
    });

    test('however deep inside the collections above it sits', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['inner'] = [one];
      finds['rule'] = [one, two];
      final box = await collection();
      final outer = await collection(parentId: box);
      final deeper = await collection(parentId: outer);
      await search('inner', parentId: deeper);
      final id = await search('rule', parentId: box, exclude: true);

      expect(await shown(id), ['Two']);
    });

    test('a search shown as a tile counts just the same', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['inner'] = [one];
      finds['rule'] = [one, two];
      final box = await collection();
      final above = await collection(parentId: box);
      await search('inner', parentId: above, asTile: true);
      final id = await search('rule', parentId: box, exclude: true);

      expect(await shown(id), ['Two']);
    });

    test('a search inside a collection *below* does not count', () async {
      // The same reason a search below does not: two rules each leaving out the
      // other's answers would find nothing at all.
      final one = await song('One');
      final two = await song('Two');
      finds['inner'] = [one, two];
      finds['rule'] = [one, two];
      final box = await collection();
      final id = await search('rule', parentId: box, exclude: true);
      final below = await collection(parentId: box);
      await search('inner', parentId: below);

      expect(await shown(id), ['One', 'Two']);
    });

    test('though what a collection below holds by hand still does', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      final box = await collection();
      final id = await search('rule', parentId: box, exclude: true);
      final below = await collection(parentId: box);
      await pick(HomeItemKind.track, one, parentId: below);

      expect(await shown(id), ['Two']);
    });

    test('at the top of a section, a collection above holding a search counts',
        () async {
      final one = await song('One');
      final two = await song('Two');
      finds['inner'] = [one];
      finds['rule'] = [one, two];
      final above = await collection();
      await search('inner', parentId: above);
      final id = await search('rule', exclude: true);

      expect(await shown(id), ['Two']);
    });

    test('and the searches inside it do not look outside it', () async {
      // Its container is the collection it is in. What sits beside *that*
      // collection is not beside the search.
      final one = await song('One');
      finds['inner'] = [one];
      final above = await collection();
      final id = await search('inner', parentId: above, exclude: true);
      await pick(HomeItemKind.track, one);

      expect(await shown(id), ['One']);
    });

    test('a search at the top of a section looks at that section', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      await pick(HomeItemKind.track, one);
      final id = await search('rule', exclude: true);

      expect(await shown(id), ['Two']);
    });

    test('and not at a different section', () async {
      final one = await song('One');
      finds['rule'] = [one];
      final elsewhere = await home.addSection(title: 'Elsewhere');
      await home.addItem(
        sectionId: elsewhere,
        kind: HomeItemKind.track,
        refId: one,
      );
      final id = await search('rule', exclude: true);

      expect(await shown(id), ['One']);
    });

    test('not at a different collection, even in the same section', () async {
      // A search in one collection looks at that collection. A song in the
      // collection *next to it* is not beside the search -- it is inside
      // something else, which is a different container.
      final one = await song('One');
      finds['rule'] = [one];
      final here = await collection();
      final there = await collection();
      await pick(HomeItemKind.track, one, parentId: there);
      final id = await search('rule', parentId: here, exclude: true);

      expect(await shown(id), ['One']);
    });

    test('a search that is not on the page leaves out nothing, and does not fail',
        () async {
      final one = await song('One');
      finds['rule'] = [one];
      final box = await collection();
      await pick(HomeItemKind.track, one, parentId: box);
      final container = await open();

      // Not a row on the page: what a search handed in from somewhere else
      // would look like.
      const stray = HomeItemView(
        id: 9999,
        kind: HomeItemKind.query,
        title: 'Stray',
        query: 'rule',
        queryType: HomeQueryType.track,
        queryExcludeDuplicates: true,
      );
      final items = await container.read(homeQueryItemsProvider)(stray);

      expect([for (final i in items) i.title], ['One']);
    });
  });

  group('playing a search that leaves out duplicates', () {
    test('plays what it shows, and nothing it left out', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      final box = await collection();
      await pick(HomeItemKind.track, one, parentId: box);
      final id = await search('rule', parentId: box, exclude: true);
      final container = await open();

      final played =
          await container.read(homeTracksProvider)(itemNamed(container, id));

      expect(played, [two]);
    });

    test('a search tile at the top of a section plays the same way', () async {
      final one = await song('One');
      final two = await song('Two');
      finds['rule'] = [one, two];
      await pick(HomeItemKind.track, one);
      final id = await search('rule', exclude: true);
      final container = await open();

      final played =
          await container.read(homeTracksProvider)(itemNamed(container, id));

      expect(played, [two]);
    });
  });

  group('gathering under headings', () {
    test('the songs come back gathered, each carrying its heading', () async {
      final first = await album('First Light');
      final second = await album('Second Wind');
      final a1 = await song('Alpha', albumId: first);
      final b1 = await song('Bravo', albumId: second);
      final a2 = await song('Charlie', albumId: first);
      finds['rule'] = [a1, b1, a2];
      final id = await search('rule', group: HomeQueryGroup.album);
      final container = await open();

      final items = await container.read(homeQueryItemsProvider)(
        itemNamed(container, id),
      );

      expect([for (final one in items) one.title],
          ['Alpha', 'Charlie', 'Bravo']);
      expect([for (final one in items) one.group],
          ['First Light', 'First Light', 'Second Wind']);
    });

    test('playing it follows the headings, not the order it was found in',
        () async {
      final first = await album('First Light');
      final second = await album('Second Wind');
      final a1 = await song('Alpha', albumId: first);
      final b1 = await song('Bravo', albumId: second);
      final a2 = await song('Charlie', albumId: first);
      finds['rule'] = [a1, b1, a2];
      final id = await search('rule', group: HomeQueryGroup.album);
      final container = await open();

      final played =
          await container.read(homeTracksProvider)(itemNamed(container, id));

      expect(played, [a1, a2, b1],
          reason: 'what it shows and what it plays are the same list');
    });

    test('a grouping the type cannot obey is ignored, not applied badly',
        () async {
      final record = await album('An album');
      finds['rule'] = [await song('One', albumId: record)];
      final id = await search(
        'rule',
        type: HomeQueryType.artist,
        group: HomeQueryGroup.album,
      );
      final container = await open();

      final items = await container.read(homeQueryItemsProvider)(
        itemNamed(container, id),
      );

      expect(items.every((one) => one.group == null), isTrue);
    });

    test('without one the results carry no heading at all', () async {
      finds['rule'] = [await song('One')];
      final id = await search('rule');
      final container = await open();

      final items = await container.read(homeQueryItemsProvider)(
        itemNamed(container, id),
      );

      expect(items.single.group, isNull);
    });

    test('duplicates go first, so no heading is left over nothing', () async {
      final record = await album('Only Album');
      final one = await song('One', albumId: record);
      final two = await song('Two', albumId: record);
      finds['rule'] = [one, two];
      final box = await collection();
      await pick(HomeItemKind.track, one, parentId: box);
      await pick(HomeItemKind.track, two, parentId: box);
      final id = await search(
        'rule',
        parentId: box,
        exclude: true,
        group: HomeQueryGroup.album,
      );
      final container = await open();

      final items = await container.read(homeQueryItemsProvider)(
        itemNamed(container, id),
      );

      expect(items, isEmpty);
    });
  });
}
