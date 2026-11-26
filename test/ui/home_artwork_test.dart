import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/features/home/home_artwork.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/widgets/artwork.dart';

/// What a collection's picture looks like for however many covers it has.
///
/// The rule: only as many cells as there are covers, never an empty one. One is
/// the whole picture, two sit side by side in the middle, three are two and one
/// centred beneath, four are the quadrant.
///
/// Checked by where each cover is drawn rather than by how it looks: the
/// placeholders these tests get for want of real files are the same boxes, and
/// where a box is is the whole question.
void main() {
  late Directory artRoot;

  setUp(() => artRoot = Directory.systemTemp.createTempSync('marmelade_art_'));
  tearDown(() {
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  HomeItemView album(int n, {String? path}) => HomeItemView(
        id: n,
        kind: HomeItemKind.album,
        title: 'Album $n',
        refId: n,
        imagePath: path ?? 'covers/$n.jpg',
      );

  HomeItemView artist(int n) => HomeItemView(
        id: 100 + n,
        kind: HomeItemKind.artist,
        title: 'Artist $n',
        refId: n,
        imagePath: 'faces/$n.jpg',
      );

  HomeItemView box(List<HomeItemView> children) => HomeItemView(
        id: 90,
        kind: HomeItemKind.collection,
        title: 'Yay',
        children: children,
      );

  Future<void> pump(
    WidgetTester tester,
    HomeItemView item, {
    double side = 200,
    double? size,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [artStoreProvider.overrideWithValue(ArtStore(artRoot))],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              // A tile that is told its own size is left to be that size: wrapped
              // in a tight box it would be forced to the box's instead.
              child: size != null
                  ? HomeArtwork(item: item, size: size)
                  : SizedBox(
                      width: side,
                      height: side,
                      child: HomeArtwork(item: item),
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  List<Rect> cells(WidgetTester tester) => [
        for (var i = 0; i < find.byType(Artwork).evaluate().length; i++)
          tester.getRect(find.byType(Artwork).at(i)),
      ];

  Rect tile(WidgetTester tester) => tester.getRect(find.byType(HomeArtwork));

  group('one cover', () {
    testWidgets('is the whole picture', (tester) async {
      await pump(tester, box([album(1)]));

      final all = cells(tester);
      expect(all, hasLength(1));
      expect(all.single, tile(tester));
    });

    testWidgets('and so is one that three albums share', (tester) async {
      // The same picture three times is one picture.
      await pump(tester, box([
        album(1, path: 'covers/same.jpg'),
        album(2, path: 'covers/same.jpg'),
        album(3, path: 'covers/same.jpg'),
      ]));

      expect(cells(tester).single, tile(tester));
    });
  });

  group('two covers', () {
    testWidgets('sit side by side, one after the other', (tester) async {
      await pump(tester, box([album(1), album(2)]));

      final [first, second] = cells(tester);
      expect(first.top, second.top, reason: 'on one row');
      expect(first.left, lessThan(second.left));
      expect(first.left, tile(tester).left, reason: 'flush with the tile');
      expect(second.right, tile(tester).right);
      expect(second.left - first.right, 2, reason: 'the mosaic gap');
    });

    testWidgets('are squares, the same size, and as big as they can be',
        (tester) async {
      await pump(tester, box([album(1), album(2)]));

      for (final cell in cells(tester)) {
        expect(cell.width, 99);
        expect(cell.height, 99);
      }
    });

    testWidgets('are in the middle, with the space above and below left empty',
        (tester) async {
      await pump(tester, box([album(1), album(2)]));

      final first = cells(tester).first;
      final whole = tile(tester);
      expect(first.top - whole.top, 50.5);
      expect(whole.bottom - first.bottom, 50.5);
    });

    testWidgets('are not stretched into two tall halves', (tester) async {
      // What it used to draw.
      await pump(tester, box([album(1), album(2)]));

      for (final cell in cells(tester)) {
        expect(cell.height, lessThan(tile(tester).height * 0.75));
      }
    });
  });

  group('three covers', () {
    testWidgets('are two on a row, and the third centred beneath',
        (tester) async {
      await pump(tester, box([album(1), album(2), album(3)]));

      final [first, second, third] = cells(tester);
      final whole = tile(tester);
      expect(first.top, whole.top);
      expect(second.top, whole.top);
      expect(first.left, whole.left);
      expect(second.right, whole.right);
      expect(third.top, first.bottom + 2, reason: 'under both, past the gap');
      expect(third.center.dx, whole.center.dx, reason: 'centred');
      expect(third.bottom, whole.bottom, reason: 'fills the tile\'s height');
    });

    testWidgets('are all the same size', (tester) async {
      await pump(tester, box([album(1), album(2), album(3)]));

      for (final cell in cells(tester)) {
        expect(cell.size, const Size(99, 99));
      }
    });

    testWidgets('leave no empty slot where a fourth would be', (tester) async {
      // The report this covers: three covers, and a placeholder box in the
      // fourth quarter that looked like a cover that had failed to load.
      await pump(tester, box([album(1), album(2), album(3)]));

      final drawn = tester.widgetList<Artwork>(find.byType(Artwork)).toList();
      expect(drawn, hasLength(3));
      expect(drawn.every((a) => a.storedPath != null), isTrue);
    });

    testWidgets('keep their own shape: a person is round, in a square of '
        'their own', (tester) async {
      await pump(tester, box([artist(1), artist(2), album(3)]));

      final drawn = tester.widgetList<Artwork>(find.byType(Artwork)).toList();
      expect(drawn[0].borderRadius, 999);
      expect(drawn[1].borderRadius, 999);
      expect(drawn[2].borderRadius, lessThan(999));
      // Inset a little so the circle does not touch its neighbours.
      expect(cells(tester)[0].size, const Size(93, 93));
      expect(cells(tester)[2].size, const Size(99, 99));
    });
  });

  group('four covers', () {
    testWidgets('are the quadrant', (tester) async {
      await pump(tester, box([album(1), album(2), album(3), album(4)]));

      final [a, b, c, d] = cells(tester);
      final whole = tile(tester);
      expect(a.topLeft, whole.topLeft);
      expect(b.topRight, whole.topRight);
      expect(c.bottomLeft, whole.bottomLeft);
      expect(d.bottomRight, whole.bottomRight);
      for (final cell in [a, b, c, d]) {
        expect(cell.size, const Size(99, 99));
      }
    });

    testWidgets('are flush, rounded by the tile and not one by one',
        (tester) async {
      await pump(tester, box([album(1), album(2), album(3), album(4)]));

      final drawn = tester.widgetList<Artwork>(find.byType(Artwork)).toList();
      expect(drawn.every((a) => a.borderRadius == 0), isTrue);
    });
  });

  group('whatever the size', () {
    testWidgets('a small thumbnail lays out the same way', (tester) async {
      await pump(tester, box([album(1), album(2), album(3)]), size: 44);

      final [first, second, third] = cells(tester);
      expect(first.size, const Size(21, 21));
      expect(third.center.dx, second.left - 1,
          reason: 'centred under the pair: on the gap between them');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a pair lays out in a tile that is not square', (tester) async {
      // Squares sized by the shorter side, centred in the longer.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [artStoreProvider.overrideWithValue(ArtStore(artRoot))],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  height: 200,
                  child: HomeArtwork(item: box([album(1), album(2)])),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final [first, second] = cells(tester);
      expect(first.size, const Size(99, 99));
      expect(second.left - first.right, 2);
      expect(first.center.dx + second.center.dx, tile(tester).center.dx * 2);
    });
  });

  group('what counts as a cover', () {
    testWidgets('three albums with two pictures between them are a pair',
        (tester) async {
      await pump(tester, box([
        album(1, path: 'covers/a.jpg'),
        album(2, path: 'covers/a.jpg'),
        album(3, path: 'covers/b.jpg'),
      ]));

      expect(cells(tester), hasLength(2));
    });

    testWidgets('a collection with no pictures is a placeholder, whole',
        (tester) async {
      await pump(
        tester,
        box([
          const HomeItemView(
            id: 1,
            kind: HomeItemKind.album,
            title: 'Bare',
            refId: 1,
          ),
        ]),
      );

      expect(cells(tester).single, tile(tester));
    });
  });
}
