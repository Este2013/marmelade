import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/domain/models/home_views.dart';

/// The two questions a search that leaves out duplicates asks of the page: who
/// else is in my container, and what is already there by hand.
void main() {
  HomeItemView item(
    int id,
    HomeItemKind kind, {
    int? ref,
    List<HomeItemView> children = const [],
  }) =>
      HomeItemView(
        id: id,
        kind: kind,
        title: 'Item $id',
        refId: ref,
        children: children,
      );

  HomeSectionView section(List<HomeItemView> items, {int id = 1}) =>
      HomeSectionView(
        id: id,
        title: 'Section $id',
        layout: HomeLayout.grid,
        source: HomeSectionSource.curated,
        items: items,
      );

  group('what an item is', () {
    test('the kind and the row it points at', () {
      expect(item(1, HomeItemKind.album, ref: 7).identity, 'album:7');
    });

    test('an album and a song with the same number are different things', () {
      // The same id on two different shelves, which is exactly what the
      // identity has to keep apart.
      expect(
        item(1, HomeItemKind.album, ref: 7).identity,
        isNot(item(2, HomeItemKind.track, ref: 7).identity),
      );
    });

    test('two tiles for one album are the same item', () {
      expect(
        item(1, HomeItemKind.album, ref: 7).identity,
        item(99, HomeItemKind.album, ref: 7).identity,
        reason: 'however each came to be on the page',
      );
    });
  });

  group('what has been placed by hand', () {
    test('a tile is itself', () {
      expect(
        item(1, HomeItemKind.album, ref: 7).handPickedIdentities(),
        {'album:7'},
      );
    });

    test('a collection is what is in it, not itself', () {
      final box = item(1, HomeItemKind.collection, children: [
        item(2, HomeItemKind.album, ref: 7),
        item(3, HomeItemKind.track, ref: 8),
      ]);

      expect(box.handPickedIdentities(), {'album:7', 'track:8'});
    });

    test('and what is in a collection inside it', () {
      final box = item(1, HomeItemKind.collection, children: [
        item(2, HomeItemKind.collection, children: [
          item(3, HomeItemKind.artist, ref: 4),
        ]),
      ]);

      expect(box.handPickedIdentities(), {'artist:4'});
    });

    test('a search is nobody having placed anything', () {
      final box = item(1, HomeItemKind.collection, children: [
        item(2, HomeItemKind.query),
        item(3, HomeItemKind.album, ref: 7),
      ]);

      expect(item(2, HomeItemKind.query).handPickedIdentities(), isEmpty);
      expect(box.handPickedIdentities(), {'album:7'},
          reason: 'what it finds is not something anybody put there');
    });

    test('a tile pointing at nothing contributes nothing', () {
      expect(item(1, HomeItemKind.album).handPickedIdentities(), isEmpty);
    });

    test('an empty collection contributes nothing', () {
      expect(item(1, HomeItemKind.collection).handPickedIdentities(), isEmpty);
    });
  });

  group('who shares a container', () {
    test('at the top of a section, the section\'s own items, in order', () {
      final a = item(1, HomeItemKind.album, ref: 1);
      final s = item(2, HomeItemKind.query);
      final b = item(3, HomeItemKind.album, ref: 2);
      final page = [section([a, s, b])];

      expect(page.siblingsOf(2), [a, s, b]);
    });

    test('inside a collection, that collection\'s children', () {
      final inside = item(5, HomeItemKind.query);
      final other = item(6, HomeItemKind.album, ref: 1);
      final box = item(4, HomeItemKind.collection, children: [inside, other]);
      final page = [
        section([box, item(7, HomeItemKind.album, ref: 2)]),
      ];

      expect(page.siblingsOf(5), [inside, other],
          reason: 'not the section it is nested in');
    });

    test('however deep it is nested', () {
      final deep = item(9, HomeItemKind.query);
      final page = [
        section([
          item(1, HomeItemKind.collection, children: [
            item(2, HomeItemKind.collection, children: [deep]),
          ]),
        ]),
      ];

      expect(page.siblingsOf(9), [deep]);
    });

    test('found in whichever section holds it', () {
      final target = item(20, HomeItemKind.query);
      final page = [
        section([item(10, HomeItemKind.album, ref: 1)], id: 1),
        section([target], id: 2),
      ];

      expect(page.siblingsOf(20), [target]);
    });

    test('nothing for an item that is not on the page', () {
      final page = [section([item(1, HomeItemKind.album, ref: 1)])];

      expect(page.siblingsOf(404), isNull);
    });

    test('nothing for a computed item, whose number names no row', () {
      // -1 is the first tile of *every* computed section, so looking it up
      // would find whichever came first and be wrong about the rest.
      final page = [
        section([item(-1, HomeItemKind.track, ref: 5)]),
      ];

      expect(page.siblingsOf(-1), isNull);
    });

    test('nothing for a page that has not been read', () {
      expect(<HomeSectionView>[].siblingsOf(1), isNull);
    });
  });

  group('finding an item on the page', () {
    test('wherever it sits, however deep', () {
      final deep = item(9, HomeItemKind.query);
      final page = [
        section([
          item(1, HomeItemKind.album, ref: 1),
          item(2, HomeItemKind.collection, children: [
            item(3, HomeItemKind.collection, children: [deep]),
          ]),
        ]),
      ];

      expect(page.itemById(9), same(deep));
      expect(page.itemById(3)!.children, [deep]);
    });

    test('nothing for one that is not there, or one that is computed', () {
      final page = [
        section([item(-1, HomeItemKind.track, ref: 5)]),
      ];

      expect(page.itemById(404), isNull);
      expect(page.itemById(-1), isNull,
          reason: '-1 is the first tile of every computed section');
    });
  });

  group('who a search measures itself against', () {
    HomeItemView search(int id) => item(id, HomeItemKind.query);
    HomeItemView album(int id, int ref) =>
        item(id, HomeItemKind.album, ref: ref);
    HomeItemView box(int id, List<HomeItemView> children) =>
        item(id, HomeItemKind.collection, children: children);

    test('what was placed by hand counts, above it and below it', () {
      final me = search(5);
      final near = neighboursOf(me, [album(1, 10), me, album(2, 20)]);

      expect(near.placed, {'album:10', 'album:20'});
      expect(near.searches, isEmpty);
    });

    test('a search above counts, one below does not', () {
      final above = search(1);
      final me = search(2);
      final below = search(3);

      final near = neighboursOf(me, [above, me, below]);

      expect(near.searches, [above]);
    });

    test('a collection beside it counts for what is in it by hand, recursively',
        () {
      final me = search(5);
      final near = neighboursOf(me, [
        box(1, [
          album(2, 10),
          box(3, [album(4, 20)]),
        ]),
        me,
      ]);

      expect(near.placed, {'album:10', 'album:20'});
    });

    test('a collection above counts for the searches inside it, however deep',
        () {
      final inner = search(2);
      final deeper = search(4);
      final me = search(9);

      final near = neighboursOf(me, [
        box(1, [
          inner,
          box(3, [deeper]),
        ]),
        me,
      ]);

      expect(near.searches, [inner, deeper]);
    });

    test('a collection below counts for what it holds by hand, not by rule',
        () {
      // Counting its searches would have two rules each leaving out the
      // other's answers; its hand-picked tiles are on the page whichever side
      // of the rule they sit.
      final me = search(1);
      final near = neighboursOf(me, [
        me,
        box(2, [album(3, 10), search(4)]),
      ]);

      expect(near.placed, {'album:10'});
      expect(near.searches, isEmpty);
    });

    test('the search itself, and what is outside its container, is not asked',
        () {
      final me = search(1);

      final near = neighboursOf(me, [me]);

      expect(near.placed, isEmpty);
      expect(near.searches, isEmpty);
    });

    test('a tile pointing at nothing contributes nothing', () {
      final me = search(1);

      expect(neighboursOf(me, [item(2, HomeItemKind.album), me]).placed, isEmpty);
    });
  });

  group('what a search was found for', () {
    HomeItemView search(
      int id, {
      String query = 'tag:a',
      bool exclude = false,
      HomeQueryGroup group = HomeQueryGroup.none,
    }) =>
        HomeItemView(
          id: id,
          kind: HomeItemKind.query,
          title: 'Untitled',
          query: query,
          queryExcludeDuplicates: exclude,
          queryGroup: group,
        );

    test('every part of its rule is in the key', () {
      final base = search(1).ruleKey;

      expect(search(1, query: 'tag:b').ruleKey, isNot(base));
      expect(search(1, exclude: true).ruleKey, isNot(base));
      expect(search(1, group: HomeQueryGroup.album).ruleKey, isNot(base));
    });

    test('its neighbours are not, unless it leaves out duplicates', () {
      final me = search(1);
      final siblings = [item(2, HomeItemKind.album, ref: 1), me];
      final other = [item(2, HomeItemKind.album, ref: 2), me];

      expect(me.keyAmong(siblings), me.keyAmong(other),
          reason: 'it does not care what else is there');
    });

    test('they are, once it does', () {
      final me = search(1, exclude: true);

      expect(
        me.keyAmong([item(2, HomeItemKind.album, ref: 1), me]),
        isNot(me.keyAmong([item(2, HomeItemKind.album, ref: 2), me])),
      );
    });

    test('and so is a search inside a collection above, by its rule', () {
      final me = search(1, exclude: true);
      HomeItemView above(String query) => item(2, HomeItemKind.collection,
          children: [search(3, query: query)]);

      expect(
        me.keyAmong([above('tag:x'), me]),
        isNot(me.keyAmong([above('tag:y'), me])),
        reason: 'rewriting it changes what this one should show',
      );
    });
  });

  group('how a search is shown', () {
    test('a block lists its answers, a tile opens into them', () {
      const block = HomeItemView(id: 1, kind: HomeItemKind.query, title: 'x');
      const tile = HomeItemView(
          id: 2, kind: HomeItemKind.query, title: 'x', queryAsTile: true);

      expect(block.isSearchBlock, isTrue);
      expect(tile.isSearchBlock, isFalse);
      expect(tile.isSearch, isTrue);
    });

    test('nothing but a search is a block', () {
      const box = HomeItemView(id: 1, kind: HomeItemKind.collection, title: 'x');

      expect(box.isSearchBlock, isFalse);
      expect(box.isSearch, isFalse);
    });

    test('the flag survives being placed under a heading', () {
      const tile = HomeItemView(
          id: 2, kind: HomeItemKind.query, title: 'x', queryAsTile: true);

      expect(tile.withGroup('A').queryAsTile, isTrue);
    });

    test('a search has a picture to decide, like a collection', () {
      // Whole tile: the picture somebody chose, not "whatever it inherits" --
      // a search has nothing to inherit from.
      const chosen = HomeItemView(
        id: 1,
        kind: HomeItemKind.query,
        title: 'x',
        queryAsTile: true,
        imagePath: 'a.png',
        artworkMode: HomeArtworkMode.single,
      );
      const none = HomeItemView(
          id: 2, kind: HomeItemKind.query, title: 'x', queryAsTile: true);

      expect(chosen.paintedCovers().map((c) => c.path), ['a.png']);
      expect(none.paintedCovers(), isEmpty);
    });
  });
}
