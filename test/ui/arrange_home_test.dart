import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/app/theme/app_theme.dart';
import 'package:marmelade/core/os/platform_support.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/home/arrange_home.dart';
import 'package:marmelade/features/home/home_places.dart';
import 'package:marmelade/features/home/home_view.dart';
import 'package:marmelade/l10n/tr.dart';
import 'package:path/path.dart' as p;

import '../support/phone_screen.dart';

/// Changing the home page with a finger: names, order, and what is on it.
void main() {
  late MarmeladeDatabase db;
  late _Writes writes;
  late Directory artRoot;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    writes = _Writes(db);
    artRoot = Directory.systemTemp.createTempSync('marmelade_arrange_');
    debugTouch = true;
  });
  tearDown(() async {
    debugTouch = null;
    appLanguage = AppLanguage.english;
    await db.close();
    artRoot.deleteSync(recursive: true);
  });
  setUpAll(loadPhoneFonts);

  HomeItemView album(String title, int id, {int section = 1}) => HomeItemView(
        id: id,
        kind: HomeItemKind.album,
        title: title,
        refId: id,
        sectionId: section,
        subtitle: 'PinocchioP',
      );
  HomeSectionView section(
    int id,
    String title,
    List<HomeItemView> items, {
    HomeSectionSource source = HomeSectionSource.curated,
  }) =>
      HomeSectionView(
        id: id,
        title: title,
        layout: HomeLayout.grid,
        source: source,
        items: items,
      );

  const search = HomeItemView(
    id: 21,
    kind: HomeItemKind.query,
    title: 'Untitled',
    sectionId: 1,
    query: 'tag:live',
  );
  final collection = HomeItemView(
    id: 20,
    kind: HomeItemKind.collection,
    title: 'Late night',
    sectionId: 1,
    subtitle: '3 items',
    children: [album('Rain World', 30), album('Celeste', 31), search],
  );
  final page = [
    section(1, 'Pinned', [
      album('Antenna', 10),
      collection,
      const HomeItemView(
        id: 22,
        kind: HomeItemKind.query,
        title: 'Untitled',
        sectionId: 1,
        query: 'tag:hardcore',
      ),
      album('Shoutmoon', 11),
    ]),
    section(2, 'Recently played', [album('Meikyoku', -1, section: 2)],
        source: HomeSectionSource.recentlyPlayed),
    section(3, 'Soundtracks', [
      album('Outer Wilds', 12, section: 3),
      album('Hades', 13, section: 3),
    ]),
  ];

  Future<void> open(WidgetTester tester, Widget child,
      {Size size = phoneSize}) async {
    usePhoneScreen(tester, size);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        artStoreProvider.overrideWithValue(ArtStore(artRoot)),
        homeRepositoryProvider.overrideWithValue(writes),
        homeProvider.overrideWith((ref) => Stream.value(page)),
        taggedProvider.overrideWith((ref) => Stream.value(const [])),
        homeQueryItemsProvider.overrideWithValue((_) async => const []),
        albumsProvider.overrideWith((ref) => Stream.value(const [
              AlbumCard(id: 10, title: 'Antenna', artistName: 'PinocchioP', artistId: 1, imagePath: null, trackCount: 9),
              AlbumCard(id: 77, title: 'Humanity', artistName: 'PinocchioP', artistId: 1, imagePath: null, trackCount: 12),
              AlbumCard(id: -5, title: 'A single', artistName: 'PinocchioP', artistId: 1, imagePath: null, trackCount: 1),
            ])),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(seed: marmeladeSeed, brightness: Brightness.dark),
        builder: (context, child) => RepaintBoundary(child: child),
        home: child,
      ),
    ));
    await tester.pumpAndSettle();
  }

  Widget home() => Scaffold(
        appBar: AppBar(title: const HomeToolbar()),
        body: HomeView(
          onOpenAlbum: (_) {},
          onOpenArtist: (_) {},
          onOpenCopyright: (_) {},
          onOpenPlaylist: (_) {},
        ),
      );

  /// Saves the screen when asked for pictures, as app_render_test does.
  Future<void> capture(WidgetTester tester, String name) async {
    final dir = Platform.environment['MARMELADE_SHOTS'];
    if (dir == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      image.dispose();
      File(p.join(dir, '$name.png'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> hold(WidgetTester tester, Finder finder,
      {bool trembling = false}) async {
    final press = await tester.startGesture(tester.getCenter(finder));
    await tester.pump(const Duration(milliseconds: 600));
    if (trembling) {
      for (var i = 0; i < 20; i++) {
        await press.moveBy(Offset(i.isEven ? 3 : -3, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
    }
    await press.up();
    await tester.pumpAndSettle();
  }

  Finder handleOf(String title) => find.descendant(
        of: find.ancestor(of: find.text(title), matching: find.byType(ListTile)),
        matching: find.byIcon(Icons.drag_handle),
      );

  Future<void> dragTo(WidgetTester tester, Finder from, Offset to) async {
    final press = await tester.startGesture(tester.getCenter(from));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 1; i <= 8; i++) {
      await press.moveTo(Offset.lerp(tester.getCenter(from), to, i / 8)!);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await press.up();
    await tester.pumpAndSettle();
  }

  group('where a line lands', () {
    final rows = arrangeRows(page);
    // Pinned, Antenna, Late night, the search, Shoutmoon, Soundtracks, Outer
    // Wilds, Hades. The section that fills itself is left out.
    test('the lines', () => expect(rows, hasLength(8)));
    test('before the next one', () => expect(arrangeDrop(rows, 4, 1), (sectionId: 1, beforeId: 10)));
    test('at the end of a section', () => expect(arrangeDrop(rows, 1, 4), (sectionId: 1, beforeId: null)));
    test('under another title', () => expect(arrangeDrop(rows, 1, 5), (sectionId: 3, beforeId: 12)));
    test('last of all', () => expect(arrangeDrop(rows, 1, 7), (sectionId: 3, beforeId: null)));
    test('above the first title', () => expect(arrangeDrop(rows, 7, 0), (sectionId: 1, beforeId: 10)));
    test('inside a collection, which has no titles', () {
      final inside = <ArrangeRow>[
        for (final child in collection.children)
          (sectionId: 1, section: null, item: child),
      ];
      expect(arrangeDrop(inside, 2, 0), (sectionId: 1, beforeId: 30));
      expect(arrangeDrop(inside, 0, 2), (sectionId: 1, beforeId: null));
    });
  });

  for (final language in [AppLanguage.english, AppLanguage.french]) {
    for (final size in [phoneSize, smallPhoneSize]) {
      testWidgets('it all fits, ${language.name} ${size.width}', (tester) async {
        appLanguage = language;
        final tag = '${language.name}-${size.width.toInt()}';
        await open(tester, home(), size: size);
        await capture(tester, 'home-$tag');

        await hold(tester, find.text('Late night'));
        expect(tester.takeException(), isNull);
        await capture(tester, 'collection-menu-$tag');
        await tester.tap(find.text(tr('Move to...')));
        await tester.pumpAndSettle();
        await capture(tester, 'move-to-$tag');
        await tester.tap(find.text(tr('Cancel')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Late night'));
        await tester.pumpAndSettle();
        await capture(tester, 'collection-$tag');
        await tester.tap(find.byTooltip(tr('Edit')));
        await tester.pumpAndSettle();
        await capture(tester, 'collection-edit-$tag');
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(tr('Close')).last);
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip(tr('Arrange Home')));
        await tester.pumpAndSettle();
        await capture(tester, 'arrange-$tag');
        await tester.tap(find.text(tr('Sections')));
        await tester.pumpAndSettle();
        await capture(tester, 'arrange-sections-$tag');
        await tester.tap(find.byTooltip(tr('Close')).last);
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip(tr('Add items to "{0}"', ['Pinned'])));
        await tester.pumpAndSettle();
        await capture(tester, 'add-$tag');
        for (final kind in [HomeItemKind.collection, HomeItemKind.query]) {
          await tester.ensureVisible(find.widgetWithText(ChoiceChip, kind.label));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ChoiceChip, kind.label));
          await tester.pumpAndSettle();
          await capture(tester, 'add-${kind.name}-$tag');
        }
        await tester.tap(find.byTooltip(tr('Close')).last);
        await tester.pumpAndSettle();

        // The search's own dialog, with the keyboard up.
        await tester.tap(find.byTooltip(tr('Arrange Home')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('tag:hardcore').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('Edit the search')));
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pumpAndSettle();
        await capture(tester, 'edit-search-$tag');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('holding a collection renames it, even with a trembling finger',
      (tester) async {
    await open(tester, home());
    await hold(tester, find.text('Late night'), trembling: true);
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  Early morning ');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(writes.log, ['rename 20 Early morning']);
  });

  testWidgets('with a mouse, a collection renames from its menu and its name',
      (tester) async {
    debugTouch = null;
    await open(tester, home(), size: const Size(1200, 900));
    expect(find.byTooltip('Arrange Home'), findsNothing);
    await tester.tapAt(tester.getCenter(find.text('Late night')), buttons: 2);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await capture(tester, 'windows-menu');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Late night'));
    await tester.pumpAndSettle();
    await capture(tester, 'windows-collection');
    await tester.tap(find.byTooltip('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(writes.log, isEmpty, reason: 'a collection has to be called something');
  });

  testWidgets('a search emptied of its name shows its rule again', (tester) async {
    await open(tester, home());
    await hold(tester, find.textContaining('tag:hardcore'));
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' ');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(writes.log, ['rename 22 null']);
  });

  testWidgets('a search listed in a collection has a menu to touch', (tester) async {
    await open(tester, home());
    await tester.tap(find.text('Late night'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Edit the search'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await hold(tester, find.textContaining('tag:live'));
    expect(find.text('Edit the search'), findsOneWidget);
  });

  testWidgets('moves a tile into a collection picked by name', (tester) async {
    await open(tester, home());
    await hold(tester, find.text('Antenna'));
    await tester.tap(find.text('Move to...'));
    await tester.pumpAndSettle();
    // Not where it is, nor into a section that fills itself.
    expect(tester.widget<ListTile>(find.widgetWithText(ListTile, 'Pinned')).enabled, isFalse);
    expect(find.widgetWithText(ListTile, 'Recently played'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Late night'));
    await tester.pumpAndSettle();
    expect(writes.log, ['move 10 to 1 in 20 before null']);
  });

  testWidgets('a collection cannot be moved into itself', (tester) async {
    await open(tester, home());
    await hold(tester, find.text('Late night'));
    await tester.tap(find.text('Move to...'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Late night'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'New section'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(writes.log, ['section Late night', 'move 20 to 900 in null before null']);
  });

  testWidgets('a handle drags a tile to another section', (tester) async {
    await open(tester, const ArrangeHomeView());
    expect(find.text('Meikyoku'), findsNothing);
    await dragTo(tester, handleOf('Antenna'),
        tester.getCenter(find.text('Outer Wilds')) + const Offset(0, 10));
    expect(writes.log, ['move 10 to 3 in null before 13']);
    // Where it was put, though the page has not said so yet.
    expect(tester.getTopLeft(find.text('Antenna')).dy,
        greaterThan(tester.getTopLeft(find.text('Outer Wilds')).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a handle drags a section', (tester) async {
    await open(tester, const ArrangeHomeView());
    await tester.tap(find.text('Sections'));
    await tester.pumpAndSettle();
    await dragTo(tester, handleOf('Soundtracks'),
        tester.getCenter(find.text('Pinned')) + const Offset(0, -30));
    expect(writes.log, ['section 3 before 1']);
  });

  testWidgets('orders the inside of a collection', (tester) async {
    await open(tester, const ArrangeHomeView());
    await tester.tap(find.text('Late night'));
    await tester.pumpAndSettle();
    await dragTo(tester, handleOf('Celeste'),
        tester.getCenter(find.text('Rain World')) + const Offset(0, -30));
    expect(writes.log, ['move 31 to 1 in 20 before 30']);
  });

  testWidgets('adding stays open, and a second tap takes it off again',
      (tester) async {
    await open(tester, home());
    await tester.tap(find.byTooltip('Add items to "Pinned"'));
    await tester.pumpAndSettle();
    // A list before anything is typed, with what is there already marked.
    expect(find.text('A single'), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    await tester.tap(find.text('Humanity'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
    await tester.tap(find.text('Humanity'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(writes.log, ['add album 77 to 1 in null', 'remove 901']);
  });

  testWidgets('the library puts something on the page', (tester) async {
    await open(
      tester,
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => addToHome(context, ref, name: 'Humanity', items: [
              (kind: HomeItemKind.album, refId: 77),
              (kind: HomeItemKind.track, refId: 5),
            ]),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Soundtracks'));
    await tester.pumpAndSettle();
    expect(writes.log, ['add album 77 to 3 in null', 'add track 5 to 3 in null']);
    expect(find.text('Added to "Soundtracks"'), findsOneWidget);
  });
}

/// Writes down what it is asked to change instead of changing it: the page in
/// these tests is a fixed one.
class _Writes extends HomeRepository {
  _Writes(super.db);

  final log = <String>[];

  @override
  Future<void> renameItem(int itemId, String? label) async =>
      log.add('rename $itemId $label');

  @override
  Future<void> removeItem(int itemId) async => log.add('remove $itemId');

  @override
  Future<int> addSection({
    required String title,
    HomeLayout layout = HomeLayout.grid,
    HomeSectionSource source = HomeSectionSource.curated,
  }) async {
    log.add('section $title');
    return 900;
  }

  @override
  Future<void> moveSection(int sectionId, {int? beforeId}) async =>
      log.add('section $sectionId before $beforeId');

  @override
  Future<void> moveItem(
    int itemId, {
    required int sectionId,
    int? newParentId,
    int? beforeId,
    bool? asTile,
  }) async =>
      log.add('move $itemId to $sectionId in $newParentId before $beforeId');

  @override
  Future<int> addItem({
    required int sectionId,
    required HomeItemKind kind,
    int? parentId,
    int? refId,
    String? label,
    String? query,
    HomeQueryType? queryType,
    HomeQuerySort? querySort,
    bool? queryInverted,
    HomeQueryGroup? queryGroup,
    bool? queryExcludeDuplicates,
    bool? queryAsTile,
  }) async {
    log.add('add ${kind.name} $refId to $sectionId in $parentId');
    return 901;
  }
}
