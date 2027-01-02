import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/home/home_drag.dart' show HomeAdd;
import 'package:marmelade/features/library/copyrights_view.dart';

import '../support/silent_player.dart';
import '../support/phone_screen.dart';

/// The franchises, as a grid: what is on each tile, how it is narrowed, what the
/// right-click menu offers, and making a new one.
///
/// What the repository does is covered against a real schema in
/// test/data/copyright_repository_test.dart; here it is faked, which is also what
/// keeps a live drift stream from leaving a cleanup timer behind when the scope
/// is torn down.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  const madoka = CopyrightCard(
    id: 1,
    name: 'Puella Magi Madoka Magica',
    characterCount: 5,
    albumCount: 3,
    trackCount: 42,
    aliases: ['Mahou Shoujo Madoka Magica'],
  );
  const fate = CopyrightCard(id: 2, name: 'Fate/stay night', trackCount: 1);

  final opened = <int>[];
  final edited = <int>[];
  final created = <int>[];
  late _FakeCopyrights fake;

  Future<void> pump(
    WidgetTester tester, {
    List<CopyrightCard> items = const [madoka, fate],
    double width = 1100,
  }) async {
    opened.clear();
    edited.clear();
    created.clear();
    fake = _FakeCopyrights(db);
    // Only the strip is drawn. The window it is in has the rail and its own
    // buttons beside it.
    usePhoneScreen(tester, Size(width + 220, 800));
    await tester.binding.setSurfaceSize(Size(width, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
          copyrightsProvider.overrideWith((ref) => Stream.value(items)),
          copyrightRepositoryProvider.overrideWithValue(fake),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                CopyrightsToolbar(onCreated: created.add),
                Expanded(
                  child: CopyrightsView(
                    onOpenCopyright: opened.add,
                    onEditCopyright: edited.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('the grid', () {
    testWidgets('has a tile for each, saying how much is in it',
        (tester) async {
      await pump(tester);

      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('5 characters · 42 tracks'), findsOneWidget);
      expect(find.text('Fate/stay night'), findsOneWidget);
      // No characters, so no mention of them.
      expect(find.text('1 track'), findsOneWidget);
    });

    testWidgets('is counted in the toolbar', (tester) async {
      await pump(tester);

      expect(find.text('2 copyrights'), findsOneWidget);
    });

    testWidgets('opens one when it is tapped', (tester) async {
      await pump(tester);

      await tester.tap(find.text('Fate/stay night'));
      await tester.pumpAndSettle();

      expect(opened, [2]);
    });

    testWidgets('says what a copyright is when there are none',
        (tester) async {
      await pump(tester, items: const []);

      expect(find.text('No copyrights yet'), findsOneWidget);
      expect(find.textContaining('franchise'), findsWidgets);
      // And offers to make one, from the page as well as from the toolbar.
      expect(find.widgetWithText(FilledButton, 'New copyright'), findsNWidgets(2));
    });
  });

  group('the filter', () {
    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    testWidgets('narrows the grid by name, and says how many are left',
        (tester) async {
      await pump(tester);

      await type(tester, 'madoka');

      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('Fate/stay night'), findsNothing);
      expect(find.text('1 of 2 copyrights'), findsOneWidget);
    });

    testWidgets('finds one by another title it goes by', (tester) async {
      await pump(tester);

      await type(tester, 'mahou');

      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('Fate/stay night'), findsNothing);
    });

    testWidgets('says so when nothing matches, and clears', (tester) async {
      await pump(tester);

      await type(tester, 'zzz');

      expect(find.text('No copyright matches "zzz"'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Clear'));
      await tester.pumpAndSettle();

      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('Fate/stay night'), findsOneWidget);
    });
  });

  group('the menu on a tile', () {
    Future<void> rightClick(WidgetTester tester, String name) async {
      await tester.tap(find.text(name), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
    }

    testWidgets('offers to open, play, queue, file, edit and delete',
        (tester) async {
      await pump(tester);

      await rightClick(tester, 'Fate/stay night');

      for (final label in [
        'Open',
        'Play all',
        'Add to the queue',
        'Add to a playlist',
        'Edit',
        'Delete',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
    });

    testWidgets('edits the one it was opened on', (tester) async {
      await pump(tester);

      await rightClick(tester, 'Fate/stay night');
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      expect(edited, [2]);
    });

    testWidgets('asks before deleting, and says what stays', (tester) async {
      await pump(tester);

      await rightClick(tester, 'Fate/stay night');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Fate/stay night?'), findsOneWidget);
      expect(find.textContaining('characters, albums and songs stay'),
          findsOneWidget);
      expect(find.textContaining('tile for it on the home page goes too'),
          findsOneWidget,
          reason: 'a franchise pinned there goes with it, and it says so');
      expect(fake.deleted, isEmpty, reason: 'nothing happens until it is said');

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(fake.deleted, isEmpty);
    });

    testWidgets('deletes once it is confirmed', (tester) async {
      await pump(tester);

      await rightClick(tester, 'Fate/stay night');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(fake.deleted, [2]);
    });
  });

  group('pinning one to the home page', () {
    /// Holds a tile for [hold] and moves a little, the way somebody carrying it
    /// off would -- a long press picks it up, and nothing is carried before it.
    Future<TestGesture> pickUp(
      WidgetTester tester,
      String name, {
      Duration hold = const Duration(milliseconds: 300),
    }) async {
      final gesture = await tester.startGesture(tester.getCenter(find.text(name)));
      await tester.pump(hold);
      await gesture.moveBy(const Offset(40, 40));
      await tester.pump(const Duration(milliseconds: 100));
      return gesture;
    }

    ProviderContainer containerOf(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(CopyrightsView)));

    testWidgets('a long press picks a tile up as a franchise to add',
        (tester) async {
      await pump(tester);

      final gesture = await pickUp(tester, 'Fate/stay night');

      final carried = containerOf(tester).read(homeDragProvider);
      expect(carried, isA<HomeAdd>());
      final add = carried! as HomeAdd;
      expect(add.kind, HomeItemKind.copyright);
      expect(add.refId, 2);
      expect(add.title, 'Fate/stay night');
      // What follows the pointer says what is being carried, and wears the
      // franchise's own mark -- the grid itself only ever draws the solid one.
      expect(find.byIcon(Icons.copyright_outlined), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(containerOf(tester).read(homeDragProvider), isNull,
          reason: 'let go, nothing is in hand any more');
    });

    testWidgets('and it is the franchise that was held, not the first one',
        (tester) async {
      await pump(tester);

      final gesture = await pickUp(tester, 'Puella Magi Madoka Magica');

      final add = containerOf(tester).read(homeDragProvider)! as HomeAdd;
      expect(add.refId, 1);
      expect(add.title, 'Puella Magi Madoka Magica');
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a quick press and move is a scroll, not a pick-up',
        (tester) async {
      await pump(tester);

      final gesture = await pickUp(
        tester,
        'Fate/stay night',
        hold: const Duration(milliseconds: 20),
      );

      expect(containerOf(tester).read(homeDragProvider), isNull);
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('opening one by tapping it is unchanged', (tester) async {
      await pump(tester);

      await tester.tap(find.text('Fate/stay night'));
      await tester.pumpAndSettle();

      expect(opened, [2]);
      expect(containerOf(tester).read(homeDragProvider), isNull);
    });
  });

  group('the toolbar', () {
    // The window's narrowest allowed size leaves the strip somewhere near 600
    // pixels, beside the caption buttons; these straddle the point where the
    // strip gives up its words. (Widget tests draw in a font far wider than the
    // app's, so "roomy" is roomy even for that.)
    const narrow = 640.0;
    const roomy = 800.0;

    testWidgets('says it all when there is room for it', (tester) async {
      await pump(tester, width: roomy);

      expect(tester.takeException(), isNull);
      expect(find.widgetWithText(FilledButton, 'New copyright'), findsOneWidget);
      expect(find.byTooltip('New copyright'), findsNothing);
      expect(find.text('2 copyrights'), findsOneWidget);
    });

    testWidgets('keeps only the icon and the numbers when there is not',
        (tester) async {
      await pump(tester, width: narrow);

      expect(tester.takeException(), isNull);
      expect(find.byTooltip('New copyright'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'New copyright'), findsNothing);
      expect(find.text('New copyright'), findsNothing);
      // The title beside it says what is counted.
      expect(find.text('Copyrights'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('2 copyrights'), findsNothing);
    });

    testWidgets('narrows the numbers too once it is filtered', (tester) async {
      await pump(tester, width: narrow);

      await tester.enterText(find.byType(TextField), 'madoka');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('1 of 2'), findsOneWidget);
      expect(find.text('1 of 2 copyrights'), findsNothing);
    });

    testWidgets('and says so in words when it is filtered in a roomy one',
        (tester) async {
      // Wider than "roomy": the words of a filtered count are the longest the
      // strip ever has to hold.
      await pump(tester, width: 1000);

      await tester.enterText(find.byType(TextField), 'madoka');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('1 of 2 copyrights'), findsOneWidget);
    });

    testWidgets('makes one from the icon just the same', (tester) async {
      await pump(tester, width: narrow);

      await tester.tap(find.byTooltip('New copyright'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Touhou Project');
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();

      expect(fake.made, ['Touhou Project']);
      expect(created, [99]);
    });

    for (final width in [narrow, roomy, 1100.0]) {
      testWidgets('ends flush with its right edge at $width wide',
          (tester) async {
        // What a flexible count would break: the share of the room it does not
        // use goes unclaimed, and the button is left standing off the edge.
        await pump(tester, width: width);

        final toolbar = tester.getRect(find.byType(CopyrightsToolbar));
        final button = tester.getRect(
          find.byWidgetPredicate(
            (widget) =>
                widget is FilledButton ||
                (widget is IconButton && widget.tooltip == 'New copyright'),
          ),
        );

        expect(button.right, closeTo(toolbar.right, 0.01));
      });
    }
  });

  group('making one', () {
    Future<void> create(WidgetTester tester, String name) async {
      await tester.tap(find.widgetWithText(FilledButton, 'New copyright'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
    }

    testWidgets('asks for a name, and opens what it made', (tester) async {
      await pump(tester);

      await create(tester, 'Touhou Project');

      expect(fake.made, ['Touhou Project']);
      expect(created, [99]);
    });

    testWidgets('does not make one of a name that is nothing', (tester) async {
      await pump(tester);
      fake.nextId = null;

      await create(tester, '???');

      expect(fake.made, ['???']);
      expect(created, isEmpty);
      expect(find.text('That name has nothing in it to go by.'), findsOneWidget);
    });

    testWidgets('makes nothing when the name is left empty', (tester) async {
      await pump(tester);

      await create(tester, '   ');

      expect(fake.made, isEmpty);
      expect(created, isEmpty);
    });

    testWidgets('can be backed out of', (tester) async {
      await pump(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'New copyright'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(fake.made, isEmpty);
      expect(created, isEmpty);
    });
  });
}

/// Records what is asked of it, and answers without a database.
class _FakeCopyrights extends CopyrightRepository {
  _FakeCopyrights(MarmeladeDatabase db)
      : super(db: db, searchIndexer: SearchIndexer(db));

  final made = <String>[];
  final deleted = <int>[];
  int? nextId = 99;

  @override
  Future<int?> create(String name) async {
    made.add(name);
    return nextId;
  }

  @override
  Future<void> delete(int id) async => deleted.add(id);
}
