import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/features/edit/crop_picture.dart';
import 'package:marmelade/features/edit/picture_section.dart' show imageFilePickerProvider;
import 'package:marmelade/features/home/home_drag.dart';
import 'package:marmelade/features/home/home_overlay.dart';
import 'package:marmelade/features/home/drag_scroll.dart';
import 'package:marmelade/features/library/album_detail_view.dart';
import 'package:marmelade/features/library/artist_detail_view.dart';
import 'package:marmelade/features/library/copyright_detail_view.dart';
import 'package:marmelade/features/home/home_artwork.dart';
import 'package:marmelade/features/home/home_tile.dart';
import 'package:marmelade/features/home/home_view.dart';
import 'package:marmelade/features/home/query_fields.dart';
import 'package:marmelade/widgets/artwork.dart';
import 'package:marmelade/features/home/section_header.dart';
import 'package:marmelade/features/playlists/smart_query_field.dart';
import 'package:marmelade/services/art/art_store.dart';

import '../support/phone_screen.dart';
import '../support/silent_player.dart';

/// The home page, as a page rather than as storage.
///
/// What is checked here is the behaviour the brief asked for and nothing
/// else: a list stops at ten and says so, a grid does not, a group opens into
/// its contents, and the whole arranging surface stays out of the way until
/// it is asked for.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_home_art_');
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  HomeItemView album(String title, {int id = 1}) => HomeItemView(
        id: id,
        kind: HomeItemKind.album,
        title: title,
        refId: id,
        subtitle: 'PinocchioP',
      );

  HomeItemView collectionItem(String title, List<HomeItemView> children,
          {int id = 90}) =>
      HomeItemView(
        id: id,
        kind: HomeItemKind.collection,
        title: title,
        children: children,
        subtitle: '${children.length} items',
      );

  HomeSectionView sectionOf(
    List<HomeItemView> items, {
    String title = 'Mine',
    HomeLayout layout = HomeLayout.grid,
  }) =>
      HomeSectionView(
        id: 1,
        title: title,
        layout: layout,
        source: HomeSectionSource.curated,
        items: items,
      );

  /// The opacity an AnimatedOpacity is currently showing [finder] at.
  double opacityOf(WidgetTester tester, Finder finder) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: finder, matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;

  Future<void> open(
    WidgetTester tester,
    List<HomeSectionView> sections, {
    Size size = const Size(1200, 900),
    void Function(int id, int? beforeId, int? parentId)? onMove,
    void Function(int targetId)? onCombine,
    void Function(bool collapsed)? onCollapse,
    void Function(int itemId, bool collapsed)? onCollapseItem,
    void Function(int albumId)? onOpenAlbum,
    void Function(int artistId)? onOpenArtist,
    void Function(int copyrightId)? onOpenCopyright,
    void Function(int playlistId)? onOpenPlaylist,
    void Function(int albumId)? onEditAlbum,
    void Function(int artistId)? onEditArtist,
    void Function(int copyrightId)? onEditCopyright,
    void Function(int trackId)? onEditTrack,
    HomeRepository? repository,
    IdlePlayer? player,
    List<Override> overrides = const [],
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => player ?? IdlePlayer(db)),
          ...overrides,
          // A live drift stream here posts a cleanup timer after the scope is
          // torn down, which fails the test with "a Timer is still pending".
          homeProvider.overrideWith((ref) => Stream.value(sections)),
          // The page is fed a fixed list, so a real move would write to a
          // database nothing here reads back. Recording the call is what the
          // assertion is actually about: that the gesture resolved to the
          // right move, before/into and all.
          if (repository != null)
            homeRepositoryProvider.overrideWithValue(repository)
          else if (onMove != null ||
              onCombine != null ||
              onCollapse != null ||
              onCollapseItem != null)
            homeRepositoryProvider.overrideWith(
              (ref) => _RecordingHome(
                db,
                onMove,
                onCombine,
                onCollapse,
                onCollapseItem,
              ),
            ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HomeView(
              onOpenAlbum: onOpenAlbum ?? (_) {},
              onOpenArtist: onOpenArtist ?? (_) {},
              onOpenCopyright: onOpenCopyright ?? (_) {},
              onOpenPlaylist: onOpenPlaylist ?? (_) {},
              onEditAlbum: onEditAlbum,
              onEditArtist: onEditArtist,
              onEditCopyright: onEditCopyright,
              onEditTrack: onEditTrack,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Right-clicks the tile or row titled [title].
  Future<void> rightClick(WidgetTester tester, String title) async {
    await tester.tapAt(
      tester.getCenter(find.text(title)),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows a section and what is in it', (tester) async {
    await open(tester, [sectionOf([album('Antenna')])]);

    expect(find.text('Mine'), findsOneWidget);
    expect(find.text('Antenna'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a list stops at ten and offers the rest', (tester) async {
    // The brief's number. A list longer than a glance stops being a glance.
    await open(tester, [
      sectionOf(
        [for (var i = 0; i < 14; i++) album('Album $i', id: i + 1)],
        layout: HomeLayout.list,
      ),
    ]);

    expect(find.text('Album 0'), findsOneWidget);
    expect(find.text('Album 9'), findsOneWidget);
    expect(find.text('Album 10'), findsNothing);
    expect(find.text('View all 14'), findsOneWidget);
  });

  testWidgets('a list row stays reachable in a wide window', (tester) async {
    // A row is a thumbnail, a name and a play button. Stretched across a
    // maximised window, the button ends up most of a screen from the name it
    // belongs to, which is a long way to travel to press play.
    await open(
      tester,
      [
        sectionOf([album('Antenna')], layout: HomeLayout.list),
      ],
      size: const Size(1900, 900),
    );

    final row = tester.getSize(find.byType(HomeRow));

    expect(row.width, lessThanOrEqualTo(720));
  });

  testWidgets('a grid is not capped the way a list is', (tester) async {
    await open(tester, [
      sectionOf([for (var i = 0; i < 14; i++) album('Album $i', id: i + 1)]),
    ]);

    expect(find.text('View all 14'), findsNothing);
    expect(find.text('Album 11'), findsOneWidget);
  });

  group('columns', () {
    /// The rows' rectangles, in the order the section holds them.
    List<Rect> rows(WidgetTester tester) => [
          for (var i = 0; i < find.byType(HomeRow).evaluate().length; i++)
            tester.getRect(find.byType(HomeRow).at(i)),
        ];

    testWidgets('rows sit side by side, left to right then down, and fill the '
        'width between them', (tester) async {
      await open(tester, [
        sectionOf(
          [for (var i = 0; i < 6; i++) album('Album $i', id: i + 1)],
          layout: HomeLayout.columns,
        ),
      ]);

      final all = rows(tester);
      expect(all, hasLength(6));
      // 1200 wide holds more than one column, and the second row is beside the
      // first, not under it.
      expect(all[1].top, all[0].top);
      expect(all[1].left, greaterThan(all[0].right));
      // Every column the same width.
      for (final row in all) {
        expect(row.width, closeTo(all[0].width, 0.5));
      }
      // The last column on the first line reaches the section's right edge: no
      // ragged margin as a list's 720 cap leaves.
      final firstLine = all.where((r) => r.top == all[0].top).toList();
      final header = tester.getRect(find.byType(SectionHeader));
      expect(firstLine.last.right, closeTo(header.right, firstLine.length + 1.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('as many columns as the width holds', (tester) async {
      Future<int> columnsAt(double width) async {
        await open(
          tester,
          [
            sectionOf(
              [for (var i = 0; i < 12; i++) album('Album $i', id: i + 1)],
              layout: HomeLayout.columns,
            ),
          ],
          size: Size(width, 900),
        );
        final all = rows(tester);
        return all.where((r) => r.top == all[0].top).length;
      }

      final narrow = await columnsAt(560);
      final middle = await columnsAt(1200);
      final wide = await columnsAt(1900);

      expect(narrow, 1);
      expect(middle, greaterThan(narrow));
      expect(wide, greaterThan(middle));
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows everything, as a grid does, with no "View all"',
        (tester) async {
      await open(tester, [
        sectionOf(
          [for (var i = 0; i < 14; i++) album('Album $i', id: i + 1)],
          layout: HomeLayout.columns,
        ),
      ]);

      expect(find.text('View all 14'), findsNothing);
      expect(find.byType(HomeRow), findsNWidgets(14));
    });
  });

  group('the edit button', () {
    final edit = find.byKey(const Key('section-edit'));

    testWidgets('sits at the right end of the bar, shown on hover',
        (tester) async {
      await open(tester, [sectionOf([album('One')])]);

      final bar = tester.getRect(find.byType(SectionHeader));
      expect(tester.getRect(edit).right, closeTo(bar.right, 12));
      expect(opacityOf(tester, edit), 0);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Mine')));
      await tester.pumpAndSettle();

      expect(opacityOf(tester, edit), 1);
    });

    testWidgets('offers the three layouts at once, the one in use selected, '
        "and the section's settings", (tester) async {
      await open(tester, [sectionOf([album('One')], layout: HomeLayout.list)]);

      await tester.tap(edit);
      await tester.pumpAndSettle();

      final picker = tester.widget<SegmentedButton<HomeLayout>>(
          find.byType(SegmentedButton<HomeLayout>));
      expect([for (final s in picker.segments) s.value],
          [HomeLayout.grid, HomeLayout.columns, HomeLayout.list]);
      expect(picker.selected, {HomeLayout.list});
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Remove section'), findsOneWidget);
    });

    testWidgets('choosing a layout sets it and closes the menu',
        (tester) async {
      final repository = _RecordingHome(db, null, null, null, null);
      await open(tester, [sectionOf([album('One')])], repository: repository);

      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Columns'));
      await tester.pumpAndSettle();

      expect(repository.layouts, [(id: 1, layout: HomeLayout.columns)]);
      expect(find.byType(SegmentedButton<HomeLayout>), findsNothing);
    });

    testWidgets('choosing the layout already in use writes nothing',
        (tester) async {
      final repository = _RecordingHome(db, null, null, null, null);
      await open(tester, [sectionOf([album('One')])], repository: repository);

      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grid'));
      await tester.pumpAndSettle();

      expect(repository.layouts, isEmpty);
    });
  });

  testWidgets('"View all" opens the whole list', (tester) async {
    await open(tester, [
      sectionOf(
        [for (var i = 0; i < 12; i++) album('Album $i', id: i + 1)],
        layout: HomeLayout.list,
      ),
    ]);

    await tester.tap(find.text('View all 12'));
    await tester.pumpAndSettle();

    // The eleventh item is past both the list's ten-row preview and the
    // dialog's own height, so finding it means the dialog really does hold
    // the whole section rather than a longer slice of it.
    await tester.scrollUntilVisible(
      find.text('Album 11'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();

    expect(find.text('Album 11'), findsOneWidget);
  });

  testWidgets('a collection opens into its contents', (tester) async {
    await open(tester, [
      sectionOf([
        collectionItem('Soundtracks', [album('Rain World', id: 2)]),
      ]),
    ]);

    expect(find.text('Rain World'), findsNothing, reason: 'closed to begin with');

    await tester.tap(find.text('Soundtracks'));
    await tester.pumpAndSettle();

    expect(find.text('Rain World'), findsOneWidget);
    expect(find.text('Play all'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a collection of two covers opens from the empty space around '
      'them too', (tester) async {
    // Two covers sit in the middle of their tile with nothing above or below.
    // That space is still the tile: clicking it has to open the collection, or
    // the corners would be dead.
    await open(tester, [
      sectionOf([
        collectionItem(
          'Pair',
          const [
            HomeItemView(
              id: 1,
              kind: HomeItemKind.album,
              title: 'One',
              refId: 1,
              imagePath: 'covers/one.jpg',
            ),
            HomeItemView(
              id: 2,
              kind: HomeItemKind.album,
              title: 'Two',
              refId: 2,
              imagePath: 'covers/two.jpg',
            ),
          ],
        ),
      ]),
    ]);
    final tile = tester.getRect(find.byType(HomeArtwork));

    await tester.tapAt(tile.topLeft + const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(find.text('Play all'), findsOneWidget);
  });

  testWidgets('a collection inside a collection opens again, with no special case',
      (tester) async {
    await open(tester, [
      sectionOf([
        collectionItem(
          'Outer',
          [
            collectionItem('Inner', [album('Deep', id: 3)], id: 91),
          ],
        ),
      ]),
    ]);

    await tester.tap(find.text('Outer'));
    await tester.pumpAndSettle();
    expect(find.text('Inner'), findsOneWidget);

    await tester.tap(find.text('Inner'));
    await tester.pumpAndSettle();

    expect(find.text('Deep'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  
  
  testWidgets('a computed section offers no way to add to it', (tester) async {
    // Its contents are a fact about what was played, so there is nothing to
    // put in it by hand and no plus to offer.
    await open(tester, [
      HomeSectionView(
        id: 2,
        title: 'Recently played',
        layout: HomeLayout.grid,
        source: HomeSectionSource.recentlyPlayed,
        items: [
          const HomeItemView(
            id: -1,
            kind: HomeItemKind.track,
            title: 'Heard it',
            refId: 5,
          ),
        ],
      ),
    ]);

    expect(find.byTooltip('Add items to "Recently played"'), findsNothing);
  });

  testWidgets('an empty page says so and offers the way out of it',
      (tester) async {
    await open(tester, const []);

    expect(find.text('Nothing here yet'), findsOneWidget);
    expect(find.text('New section'), findsOneWidget);
  });

  group('a section header carries its own settings', () {
    testWidgets('the plus appears on hover and nowhere else', (tester) async {
      // What the arranging mode used to reveal, attached to the thing it
      // acts on instead of to a toggle somewhere else.
      await open(tester, [
        sectionOf([album('One')]),
      ]);

      final plus = find.byTooltip('Add items to "Mine"');
      expect(plus, findsOneWidget, reason: 'built, so it can be reached');
      expect(opacityOf(tester, plus), 0, reason: 'but invisible at rest');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Mine')));
      await tester.pumpAndSettle();

      expect(opacityOf(tester, plus), 1);
    });

    testWidgets('the whole bar collapses, not just the title', (tester) async {
      // Hitting the few characters of a short word is a worse target than
      // the row it sits in.
      final collapses = <bool>[];
      await open(
        tester,
        [
          sectionOf([album('One')], title: 'Hi'),
        ],
        onCollapse: collapses.add,
      );

      // Far to the right of a two-letter title, where there is nothing but
      // empty header -- short of the edit button at the very end.
      final bar = tester.getRect(find.byType(SectionHeader));
      await tester.tapAt(Offset(bar.right - 80, bar.center.dy));
      await tester.pumpAndSettle();

      expect(collapses, [true]);
    });

    testWidgets('right-clicking the empty part of the bar still opens the menu',
        (tester) async {
      await open(tester, [
        sectionOf([album('One')], title: 'Hi'),
      ]);

      final bar = tester.getRect(find.byType(SectionHeader));
      await tester.tapAt(
        Offset(bar.right - 24, bar.center.dy),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();

      expect(find.text('Rename'), findsOneWidget);
    });

    testWidgets('the bar stretches the full width it is given', (tester) async {
      await open(
        tester,
        [
          sectionOf([album('One')], title: 'Hi'),
        ],
        size: const Size(1600, 900),
      );

      final bar = tester.getSize(find.byType(SectionHeader));

      // The page pads 28 each side; anything much narrower than that means
      // the row collapsed to its content and most of it is not a target.
      expect(bar.width, greaterThan(1600 - 28 * 2 - 80));
    });

    testWidgets('right-clicking offers rename and removal, not the layout',
        (tester) async {
      await open(tester, [
        sectionOf([album('One')]),
      ]);

      await tester.tapAt(
        tester.getCenter(find.text('Mine')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();

      // The layout is the edit button's, where all three show at once.
      expect(find.text('Layout'), findsNothing);
      expect(find.text('Columns'), findsNothing);
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Give it an icon'), findsOneWidget);
      expect(find.text('Remove section'), findsOneWidget);
    });

    testWidgets('a collapsed section shows its header and nothing else',
        (tester) async {
      await open(tester, [
        HomeSectionView(
          id: 1,
          title: 'Mine',
          layout: HomeLayout.grid,
          source: HomeSectionSource.curated,
          collapsed: true,
          items: [album('One')],
        ),
      ]);

      expect(find.text('Mine'), findsOneWidget);
      expect(find.text('One'), findsNothing);
      expect(find.byTooltip('Expand'), findsOneWidget);
    });

    testWidgets('an icon stands in for the chevron without replacing its job',
        (tester) async {
      await open(tester, [
        HomeSectionView(
          id: 1,
          title: 'Mine',
          layout: HomeLayout.grid,
          source: HomeSectionSource.curated,
          icon: 0xe3af,
          items: [album('One')],
        ),
      ]);

      // Still the collapse control -- it has only been given a face.
      expect(find.byTooltip('Collapse'), findsOneWidget);
    });
  });

  group('dragging', () {
    /// Starts a drag on [from] and releases it over [to].
    ///
    /// Stepped rather than dropped in one move: a LongPressDraggable needs
    /// the press held before it picks anything up, and DragTarget only
    /// recomputes which part of a tile is under the pointer on movement.
    Future<void> drag(WidgetTester tester, Finder from, Offset to) async {
      final gesture = await tester.startGesture(tester.getCenter(from));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(to);
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveTo(to);
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('every item is draggable, with no mode to switch on',
        (tester) async {
      await open(tester, [
        sectionOf([album('One', id: 1), album('Two', id: 2)]),
      ]);

      expect(find.byType(LongPressDraggable<HomeDrag>), findsNWidgets(2));
    });

    testWidgets('a computed section is still not draggable', (tester) async {
      await open(tester, [
        HomeSectionView(
          id: 3,
          title: 'Recently played',
          layout: HomeLayout.grid,
          source: HomeSectionSource.recentlyPlayed,
          items: [
            const HomeItemView(
              id: -1,
              kind: HomeItemKind.track,
              title: 'Heard it',
              refId: 5,
            ),
          ],
        ),
      ]);

      expect(find.byType(LongPressDraggable<HomeDrag>), findsNothing);
    });

    testWidgets('dropping one item on another reorders them', (tester) async {
      final moves = <({int id, int? before, int? parent})>[];
      await open(
        tester,
        [
          sectionOf([album('One', id: 1), album('Two', id: 2)]),
        ],
        onMove: (id, before, parent) =>
            moves.add((id: id, before: before, parent: parent)),
      );

      final target = tester.getTopLeft(find.text('One'));
      await drag(tester, find.text('Two'), target + const Offset(6, -40));

      expect(moves.single.id, 2);
      expect(moves.single.before, 1);
      expect(moves.single.parent, isNull);
    });

    testWidgets('dropping an item on the middle of a collection puts it inside',
        (tester) async {
      final moves = <({int id, int? before, int? parent})>[];
      await open(
        tester,
        [
          sectionOf([
            album('Loose', id: 1),
            collectionItem('Box', const [], id: 9),
          ]),
        ],
        onMove: (id, before, parent) =>
            moves.add((id: id, before: before, parent: parent)),
      );

      await drag(
        tester,
        find.text('Loose'),
        tester.getCenter(
          find.ancestor(
            of: find.text('Box'),
            matching: find.byType(HomeDraggable),
          ),
        ),
      );

      expect(moves.single.parent, 9, reason: 'into it, not beside it');
    });

    testWidgets('dropping on the middle of a plain tile combines them',
        (tester) async {
      final combines = <int>[];
      await open(
        tester,
        [
          sectionOf([album('One', id: 1), album('Two', id: 2)]),
        ],
        onCombine: combines.add,
      );

      await drag(
        tester,
        find.text('Two'),
        tester.getCenter(
          find.ancestor(
            of: find.text('One'),
            matching: find.byType(HomeDraggable),
          ),
        ),
      );

      expect(combines, [1], reason: 'wrapped around the tile aimed at');
    });

    testWidgets('gaps for a new section appear only while dragging',
        (tester) async {
      await open(tester, [
        sectionOf([album('One', id: 1)]),
      ]);
      expect(find.text('New section here'), findsNothing);

      // Measured before the drag starts: once it does, the drag chip shows
      // the same title and the finder is ambiguous from then on.
      final start = tester.getCenter(find.text('One'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(start + const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('New section here'), findsNWidgets(2));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('New section here'), findsNothing);
    });

    testWidgets('an end-drop zone appears only while dragging', (tester) async {
      await open(tester, [
        sectionOf([album('One', id: 1)]),
      ]);
      expect(find.byType(HomeDropEnd), findsNothing);

      final start = tester.getCenter(find.text('One'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(start + const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(HomeDropEnd), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a long press on a tile does not move its section',
        (tester) async {
      // Only the header starts a section drag. Wrapping the whole block
      // would have made a long press on a tile race the tile's own drag,
      // and which won would come down to whose delay was shorter.
      await open(tester, [
        sectionOf([album('One', id: 1)]),
      ]);

      final tile = find.ancestor(
        of: find.text('One'),
        matching: find.byType(HomeDraggable),
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.byType(ReorderableDelayedDragStartListener),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(SectionHeader),
          matching: find.byType(ReorderableDelayedDragStartListener),
        ),
        findsNothing,
        reason: 'the listener is around the header, not inside it',
      );
      expect(
        find.ancestor(
          of: find.byType(SectionHeader),
          matching: find.byType(ReorderableDelayedDragStartListener),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the slot after the last item is reachable', (tester) async {
      // Every other target means "before this one", which leaves the end of
      // a run with nothing to aim at.
      final moves = <({int id, int? before, int? parent})>[];
      await open(
        tester,
        [
          sectionOf([album('One', id: 1), album('Two', id: 2)]),
        ],
        onMove: (id, before, parent) =>
            moves.add((id: id, before: before, parent: parent)),
      );

      final start = tester.getCenter(find.text('One'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(start + const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 100));

      final end = tester.getCenter(find.byType(HomeDropEnd));
      await gesture.moveTo(end);
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(moves.single.id, 1);
      expect(moves.single.before, isNull, reason: 'last means no anchor');
    });

    testWidgets('a collection always shows its badge', (tester) async {
      await open(tester, [
        sectionOf([collectionItem('Box', const [], id: 9)]),
      ]);

      expect(find.byTooltip('0 inside'), findsOneWidget);
    });
  });

  group('a search inside a collection', () {
    /// A collection holding a hand-picked album, a search, and another album
    /// -- the shape the brief asks for: A, all of Q, then B.
    HomeItemView mixed() => collectionItem(
          'Mixed',
          [
            album('Hand-picked A', id: 1),
            const HomeItemView(
              id: 2,
              kind: HomeItemKind.query,
              title: 'Some search',
              query: 'tag:hardcore',
              queryType: HomeQueryType.track,
            ),
            album('Hand-picked B', id: 3),
          ],
          id: 9,
        );

    testWidgets('shows what it matches, in its place between the others',
        (tester) async {
      final trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Found by search', nameKey: 'found'),
          );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
          );

      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(find.text('Hand-picked A'), findsOneWidget);
      expect(find.text('Found by search'), findsOneWidget,
          reason: 'the search became its results');
      expect(find.text('Hand-picked B'), findsOneWidget);
    });

    testWidgets('dragging a search block turns on edge scrolling',
        (tester) async {
      // It announces itself like every other draggable now. It did not, and
      // that one omission is why a search block had no trailing slot to aim
      // past, no gaps between sections, and no scrolling when held at an
      // edge -- three symptoms with one cause.
      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      DragScroll scroller() => tester.widget<DragScroll>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(DragScroll),
                )
                .first,
          );
      expect(find.byType(DragScroll), findsWidgets);

      final start = tester.getCenter(find.text('Songs where tag:hardcore'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(start + const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 100));

      final active = tester
          .widgetList<DragScroll>(find.byType(DragScroll))
          .any((one) => one.active);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(active, isTrue);
      expect(scroller, isNotNull);
    });

    testWidgets('a search sits where it was put, not always first',
        (tester) async {
      // The whole point of making it a block: its position among the
      // hand-picked items is its own, and the grid follows the children.
      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      final a = tester.getTopLeft(find.text('Hand-picked A')).dy;
      final rule = tester.getTopLeft(find.text('Songs where tag:hardcore')).dy;
      final b = tester.getTopLeft(find.text('Hand-picked B')).dy;

      expect(a, lessThan(rule), reason: 'A was placed before it');
      expect(rule, lessThan(b), reason: 'B after it');
    });

    testWidgets('its header can be picked up to move the whole block',
        (tester) async {
      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(
        find.ancestor(
          of: find.text('Songs where tag:hardcore'),
          matching: find.byType(LongPressDraggable<HomeDrag>),
        ),
        findsOneWidget,
      );
    });

    testWidgets('right-clicking the header offers what a rule can have done',
        (tester) async {
      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      await tester.tapAt(
        tester.getCenter(find.text('Songs where tag:hardcore')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit the search'), findsOneWidget);
      expect(find.text('Remove the search'), findsOneWidget);
    });

    testWidgets('what a search found is not itself draggable', (tester) async {
      // Those are not rows anybody placed; moving one would be undone the
      // next time the rule ran.
      final trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Found by search', nameKey: 'found'),
          );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
          );

      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(
        find.ancestor(
          of: find.text('Found by search'),
          matching: find.byType(HomeDraggable),
        ),
        findsNothing,
      );
      // The hand-picked ones beside it still are.
      expect(
        find.ancestor(
          of: find.text('Hand-picked A'),
          matching: find.byType(HomeDraggable),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a title of its own replaces the rule in the heading',
        (tester) async {
      // Optional, and when it is there it is what the block is called --
      // the rule moves to the second line rather than being said twice.
      await open(tester, [
        sectionOf([
          collectionItem(
            'Mixed',
            const [
              HomeItemView(
                id: 2,
                kind: HomeItemKind.query,
                title: 'Loud things',
                label: 'Loud things',
                query: 'tag:hardcore',
                queryType: HomeQueryType.track,
              ),
            ],
            id: 9,
          ),
        ]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(find.text('Loud things'), findsOneWidget);
      expect(find.text('Songs where tag:hardcore'), findsNothing);
    });

    testWidgets('no hint is shown on hover any more', (tester) async {
      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(find.textContaining('hold to move'), findsNothing);
    });

    testWidgets('clicking the heading rolls the block up', (tester) async {
      var collapsed = false;
      await open(
        tester,
        [
          sectionOf([mixed()]),
        ],
        onCollapseItem: (_, to) => collapsed = to,
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Songs where tag:hardcore'));
      await tester.pumpAndSettle();

      expect(collapsed, isTrue);
    });

    testWidgets('a rolled-up block shows its heading and nothing else',
        (tester) async {
      await open(tester, [
        sectionOf([
          collectionItem(
            'Mixed',
            const [
              HomeItemView(
                id: 2,
                kind: HomeItemKind.query,
                title: 'Loud things',
                label: 'Loud things',
                query: 'tag:hardcore',
                queryType: HomeQueryType.track,
                collapsed: true,
              ),
            ],
            id: 9,
          ),
        ]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(find.text('Loud things'), findsOneWidget);
      expect(find.text('Nothing matches it right now.'), findsNothing);
    });

    testWidgets('a search in the first slot can be moved past the run below it',
        (tester) async {
      final moves = <({int id, int? before, int? parent})>[];
      await open(
        tester,
        [
          sectionOf([
            collectionItem(
              'Mixed',
              [
                const HomeItemView(
                  id: 2,
                  kind: HomeItemKind.query,
                  title: 'Loud',
                  label: 'Loud',
                  query: 'tag:hardcore',
                  queryType: HomeQueryType.track,
                ),
                album('First', id: 1),
                album('Second', id: 3),
              ],
              id: 9,
            ),
          ]),
        ],
        onMove: (id, before, parent) =>
            moves.add((id: id, before: before, parent: parent)),
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      // Pick the search up by its heading.
      final start = tester.getCenter(find.text('Loud'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(start + const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 100));

      final slot = find.descendant(
        of: find.ancestor(
          of: find.text('First'),
          matching: find.byType(GridView),
        ),
        matching: find.byType(HomeDropEnd),
      );
      expect(slot, findsOneWidget, reason: 'the run offers an end slot');

      await gesture.moveTo(tester.getCenter(slot));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(moves, hasLength(1), reason: 'the drop landed');
      expect(moves.single.id, 2);
      expect(moves.single.before, isNull, reason: 'past everything below it');
    });

    testWidgets('a collection has a slot after its last hand-picked item',
        (tester) async {
      // The run of picked items inside a collection had no trailing target
      // at all once the panel became a list of blocks.
      final moves = <({int id, int? before, int? parent})>[];
      await open(
        tester,
        [
          sectionOf([
            collectionItem(
              'Mixed',
              [album('First', id: 1), album('Second', id: 2)],
              id: 9,
            ),
          ]),
        ],
        onMove: (id, before, parent) =>
            moves.add((id: id, before: before, parent: parent)),
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      final start = tester.getCenter(find.text('First'));
      final gesture = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(start + const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 100));

      // Scoped to the grid the dragged tile is in: the page behind the
      // dialog has end slots of its own, and the first one in tree order is
      // one of those -- behind the barrier, where no drop can land.
      final slot = find.descendant(
        of: find.ancestor(
          of: find.text('First'),
          matching: find.byType(GridView),
        ),
        matching: find.byType(HomeDropEnd),
      );
      expect(slot, findsOneWidget);
      await gesture.moveTo(tester.getCenter(slot));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(moves, hasLength(1));
      expect(moves.single.id, 1);
      expect(moves.single.parent, 9, reason: 'still inside the collection');
      expect(moves.single.before, isNull, reason: 'last means no anchor');
    });

    testWidgets('the rule heads its own block, in place', (tester) async {
      // A block with a title saying where its contents came from, sitting
      // where it sits among the hand-picked ones -- not a chip in the header
      // describing something spliced invisibly into a flat grid.
      await open(tester, [
        sectionOf([mixed()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(find.text('Songs where tag:hardcore'), findsOneWidget);
      expect(find.byType(InputChip), findsNothing);
    });
  });

  group('the fields a search is built from', () {
    /// Mounts the three fields on their own, which is what both the add
    /// dialog and the rule editor put on screen.
    Future<void> mount(
      WidgetTester tester, {
      HomeQueryType type = HomeQueryType.album,
      HomeQuerySort sort = HomeQuerySort.matched,
      bool inverted = false,
      HomeQueryGroup group = HomeQueryGroup.none,
      required void Function(HomeQueryType) onType,
      required void Function(HomeQuerySort) onSort,
      void Function(bool)? onInverted,
      void Function(HomeQueryGroup)? onGroup,
      double width = 700,
    }) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = TextEditingController();
      final titleController = TextEditingController();
      addTearDown(controller.dispose);
      addTearDown(titleController.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: QueryFields(
                controller: controller,
                titleController: titleController,
                type: type,
                sort: sort,
                onTypeChanged: onType,
                onSortChanged: onSort,
                inverted: inverted,
                onInvertedChanged: onInverted ?? (_) {},
                group: group,
                onGroupChanged: onGroup,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('all four are there, labelled', (tester) async {
      await mount(tester, onType: (_) {}, onSort: (_) {});

      expect(find.text('Find'), findsWidgets);
      expect(find.text('Query title'), findsWidgets);
      expect(find.text('Sorted by'), findsWidgets);
      expect(find.text('Group by'), findsWidgets);
      // The query field itself.
      expect(find.byType(SmartQueryField), findsOneWidget);
    });

    testWidgets('what to find and what to call it share the first row',
        (tester) async {
      await mount(tester, onType: (_) {}, onSort: (_) {});

      final find_ = tester.getRect(find.byType(DropdownMenu<HomeQueryType>));
      final title = tester.getRect(
        find.widgetWithText(TextField, 'Query title'),
      );
      final rule = tester.getRect(find.byType(SmartQueryField));

      expect(title.center.dy, closeTo(find_.center.dy, 1),
          reason: 'one row, not two stacked');
      expect(title.height, closeTo(find_.height, 1),
          reason: 'the same height, so the two read as one row of fields');
      expect(find_.left, lessThan(title.left), reason: 'Find comes first');
      expect(find_.bottom, lessThanOrEqualTo(rule.top),
          reason: 'and both sit above the rule, at the top of the dialog');
    });

    testWidgets('each type wears its own icon in the menu', (tester) async {
      await mount(tester, onType: (_) {}, onSort: (_) {});
      await tester.tap(find.byType(DropdownMenu<HomeQueryType>));
      await tester.pumpAndSettle();

      for (final type in HomeQueryType.values) {
        expect(
          find.descendant(
            of: find.widgetWithText(MenuItemButton, type.label),
            matching: find.byIcon(homeQueryTypeIcon(type)),
          ),
          findsOneWidget,
          reason: type.name,
        );
      }
    });

    testWidgets('the five icons are five different icons', (tester) async {
      // A menu where two types shared a mark would be a menu that could not
      // be read at a glance, which is the point of having them.
      final icons = {
        for (final type in HomeQueryType.values)
          homeQueryTypeIcon(type).codePoint,
      };

      expect(icons, hasLength(HomeQueryType.values.length));
    });

    testWidgets('the chosen type\'s icon is in the field itself',
        (tester) async {
      await mount(
        tester,
        type: HomeQueryType.artist,
        onType: (_) {},
        onSort: (_) {},
      );

      expect(
        find.descendant(
          of: find.byType(DropdownMenu<HomeQueryType>),
          matching: find.byIcon(homeQueryTypeIcon(HomeQueryType.artist)),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Group by sits on the same line as Sorted by', (tester) async {
      await mount(tester, onType: (_) {}, onSort: (_) {});

      final sort = tester.getRect(find.byType(DropdownMenu<HomeQuerySort>));
      final group = tester.getRect(find.byType(DropdownMenu<HomeQueryGroup>));

      expect(group.center.dy, closeTo(sort.center.dy, 1));
      expect(group.height, closeTo(sort.height, 1),
          reason: 'the same height as the menu it sits beside');
      expect(group.left, greaterThan(sort.right),
          reason: 'beside it, and after the reverse button');
    });

    testWidgets('the row of two still fits a dialog\'s width', (tester) async {
      // The rule editor is 460 wide. Four controls across two rows have to
      // fit it without anything running off the end.
      await mount(tester, width: 520, onType: (_) {}, onSort: (_) {});

      expect(tester.takeException(), isNull);
      for (final type in [
        find.byType(DropdownMenu<HomeQueryType>),
        find.byType(DropdownMenu<HomeQuerySort>),
        find.byType(DropdownMenu<HomeQueryGroup>),
      ]) {
        expect(tester.getRect(type).right, lessThanOrEqualTo(520));
      }
    });

    testWidgets('and the rule editor\'s own 460 with the longest choices made',
        (tester) async {
      // "Number of songs" is the longest order there is, and "Playlists" the
      // longest type: the worst case for the two rows sharing that width.
      await mount(
        tester,
        width: 460,
        type: HomeQueryType.playlist,
        sort: HomeQuerySort.trackCount,
        inverted: true,
        onType: (_) {},
        onSort: (_) {},
      );

      expect(tester.takeException(), isNull,
          reason: 'a RenderFlex overflow would be reported here');
      final sort = tester.getRect(find.byType(DropdownMenu<HomeQuerySort>));
      final group = tester.getRect(find.byType(DropdownMenu<HomeQueryGroup>));
      final invert = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.swap_vert),
          matching: find.byType(IconButton),
        ),
      );
      expect(sort.right, lessThan(invert.left));
      expect(invert.right, lessThan(group.left));
      expect(group.right, lessThanOrEqualTo(460));
      expect(group.width, greaterThan(120),
          reason: 'wide enough to read "No groups"');
    });

    testWidgets('songs can be grouped by album, artist or year',
        (tester) async {
      await mount(
        tester,
        type: HomeQueryType.track,
        onType: (_) {},
        onSort: (_) {},
      );
      await tester.tap(find.byType(DropdownMenu<HomeQueryGroup>));
      await tester.pumpAndSettle();

      for (final label in ['No groups', 'Album', 'Artist', 'Year']) {
        expect(find.widgetWithText(MenuItemButton, label), findsOneWidget,
            reason: label);
      }
    });

    testWidgets('albums can be grouped by artist or year, not by themselves',
        (tester) async {
      await mount(
        tester,
        type: HomeQueryType.album,
        onType: (_) {},
        onSort: (_) {},
      );
      await tester.tap(find.byType(DropdownMenu<HomeQueryGroup>));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(MenuItemButton, 'Artist'), findsOneWidget);
      expect(find.widgetWithText(MenuItemButton, 'Year'), findsOneWidget);
      expect(find.widgetWithText(MenuItemButton, 'Album'), findsNothing);
    });

    testWidgets('an artist has nothing to be gathered by', (tester) async {
      await mount(
        tester,
        type: HomeQueryType.artist,
        onType: (_) {},
        onSort: (_) {},
      );
      await tester.tap(find.byType(DropdownMenu<HomeQueryGroup>));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(MenuItemButton, 'No groups'), findsOneWidget);
      expect(find.widgetWithText(MenuItemButton, 'Album'), findsNothing);
      expect(find.widgetWithText(MenuItemButton, 'Artist'), findsNothing);
      expect(find.widgetWithText(MenuItemButton, 'Year'), findsNothing);
    });

    testWidgets('choosing a grouping reports it', (tester) async {
      HomeQueryGroup? chosen;
      await mount(
        tester,
        type: HomeQueryType.track,
        onType: (_) {},
        onSort: (_) {},
        onGroup: (group) => chosen = group,
      );
      await tester.tap(find.byType(DropdownMenu<HomeQueryGroup>));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Artist'));
      await tester.pumpAndSettle();

      expect(chosen, HomeQueryGroup.artist);
    });

    testWidgets('changing the type drops a grouping it could not obey',
        (tester) async {
      HomeQueryGroup? reset;
      await mount(
        tester,
        type: HomeQueryType.track,
        group: HomeQueryGroup.album,
        onType: (_) {},
        onSort: (_) {},
        onGroup: (group) => reset = group,
      );

      await tester.tap(find.byType(DropdownMenu<HomeQueryType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Artists').last);
      await tester.pumpAndSettle();

      expect(reset, HomeQueryGroup.none,
          reason: 'keeping it would store a grouping that is silently ignored');
    });

    testWidgets('a grouping the new type can still obey is left alone',
        (tester) async {
      HomeQueryGroup? reset;
      await mount(
        tester,
        type: HomeQueryType.track,
        group: HomeQueryGroup.artist,
        onType: (_) {},
        onSort: (_) {},
        onGroup: (group) => reset = group,
      );

      await tester.tap(find.byType(DropdownMenu<HomeQueryType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Albums').last);
      await tester.pumpAndSettle();

      expect(reset, isNull, reason: 'albums can be gathered under an artist');
    });

    testWidgets('the Group by menu does not use the old buttons either',
        (tester) async {
      await mount(tester, onType: (_) {}, onSort: (_) {});

      expect(find.byType(DropdownMenu<HomeQueryGroup>), findsOneWidget);
      expect(find.byType(DropdownButton), findsNothing);
    });

    testWidgets('they are the Material 3 menus, not the old buttons',
        (tester) async {
      await mount(tester, onType: (_) {}, onSort: (_) {});

      expect(find.byType(DropdownMenu<HomeQueryType>), findsOneWidget);
      expect(find.byType(DropdownMenu<HomeQuerySort>), findsOneWidget);
      expect(find.byType(DropdownButton), findsNothing);
    });

    testWidgets('the sort options follow the type', (tester) async {
      // Albums have a release year to be ordered by.
      await mount(tester, onType: (_) {}, onSort: (_) {});
      await tester.tap(find.byType(DropdownMenu<HomeQuerySort>));
      await tester.pumpAndSettle();
      expect(find.text('Release year'), findsWidgets);

      // Artists do not.
      await mount(
        tester,
        type: HomeQueryType.artist,
        onType: (_) {},
        onSort: (_) {},
      );
      await tester.tap(find.byType(DropdownMenu<HomeQuerySort>));
      await tester.pumpAndSettle();
      expect(find.text('Release year'), findsNothing);
      expect(find.text('Number of songs'), findsWidgets);
    });

    testWidgets('changing the type drops a sort it could not obey',
        (tester) async {
      // Keeping it would mean storing an order that is silently ignored.
      HomeQuerySort? reset;
      await mount(
        tester,
        sort: HomeQuerySort.releaseYear,
        onType: (_) {},
        onSort: (sort) => reset = sort,
      );

      await tester.tap(find.byType(DropdownMenu<HomeQueryType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Artists').last);
      await tester.pumpAndSettle();

      expect(reset, HomeQuerySort.matched);
    });

    testWidgets('a sort the new type can still obey is left alone',
        (tester) async {
      HomeQuerySort? reset;
      await mount(
        tester,
        sort: HomeQuerySort.name,
        onType: (_) {},
        onSort: (sort) => reset = sort,
      );

      await tester.tap(find.byType(DropdownMenu<HomeQueryType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Artists').last);
      await tester.pumpAndSettle();

      expect(reset, isNull, reason: 'name works for artists too');
    });

    testWidgets('the order can be turned around from beside it',
        (tester) async {
      bool? flipped;
      await mount(
        tester,
        sort: HomeQuerySort.releaseYear,
        onType: (_) {},
        onSort: (_) {},
        onInverted: (value) => flipped = value,
      );

      // Beside the field, not inside the menu: the whole point is that the
      // menu does not carry a second entry for every order.
      await tester.tap(find.byIcon(Icons.swap_vert));
      await tester.pumpAndSettle();

      expect(flipped, isTrue);
    });

    testWidgets('and turned back again', (tester) async {
      bool? flipped;
      await mount(
        tester,
        sort: HomeQuerySort.releaseYear,
        inverted: true,
        onType: (_) {},
        onSort: (_) {},
        onInverted: (value) => flipped = value,
      );

      await tester.tap(find.byIcon(Icons.swap_vert));
      await tester.pumpAndSettle();

      expect(flipped, isFalse);
    });

    testWidgets('the menu offers one Name, not two', (tester) async {
      // What the button replaced: a Z-to-A entry beside the A-to-Z one, and
      // a matching pair for every other order anybody ever asked for.
      await mount(tester, onType: (_) {}, onSort: (_) {});
      await tester.tap(find.byType(DropdownMenu<HomeQuerySort>));
      await tester.pumpAndSettle();

      expect(find.text('Name (Z–A)'), findsNothing);
      expect(find.text('Name'), findsWidgets);
    });

    testWidgets('the button sits on the field, not above or below it',
        (tester) async {
      // It is in a Row with a form field, which is the arrangement most
      // likely to come out a few pixels off and stay that way.
      await mount(tester, onType: (_) {}, onSort: (_) {});

      final field = tester.getRect(find.byType(DropdownMenu<HomeQuerySort>));
      final button = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.swap_vert),
          matching: find.byType(IconButton),
        ),
      );

      expect(button.center.dy, closeTo(field.center.dy, 1));
      expect(button.left, greaterThan(field.right));
    });

    testWidgets('a shuffle reports that it has no reverse', (tester) async {
      // Left pressable rather than disabled on purpose: a button that
      // switches between enabled and disabled as the menu beside it changes
      // is what the Windows accessibility bridge mishandles.
      await mount(
        tester,
        sort: HomeQuerySort.random,
        onType: (_) {},
        onSort: (_) {},
      );

      final button = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.swap_vert),
          matching: find.byType(IconButton),
        ),
      );
      expect(button.onPressed, isNotNull);
      expect(
        tester.widget<Tooltip>(
          find.ancestor(
            of: find.byIcon(Icons.swap_vert),
            matching: find.byType(Tooltip),
          ),
        ).message,
        'A shuffle has no reverse',
      );
    });
  });

  testWidgets('an artist tile is the same size as its neighbours',
      (tester) async {
    // The report this covers: with no second line of text, an artist's tile
    // was handed the spare height and came out bigger and oval beside the
    // albums next to it.
    await open(tester, [
      sectionOf([
        HomeItemView(
          id: 1,
          kind: HomeItemKind.album,
          title: 'An album',
          subtitle: 'With an artist line',
          refId: 1,
        ),
        const HomeItemView(
          id: 2,
          kind: HomeItemKind.artist,
          title: 'A person',
          refId: 2,
        ),
      ]),
    ]);

    Size artworkOf(String title) => tester.getSize(
          find.descendant(
            of: find.ancestor(
              of: find.text(title),
              matching: find.byType(HomeTile),
            ),
            matching: find.byType(HomeArtwork),
          ),
        );

    final album = artworkOf('An album');
    final person = artworkOf('A person');

    expect(person.width, album.width);
    expect(person.height, album.height, reason: 'no spare height to absorb');
    expect(person.width, person.height, reason: 'square, so a circle is round');
  });

  testWidgets('a mosaic draws an artist cell round and an album cell square',
      (tester) async {
    // The library's vocabulary holds inside a quartered tile too: round
    // means a person everywhere, and this would be the one place it did not.
    await open(tester, [
      sectionOf([
        collectionItem(
          'Mixed',
          const [
            HomeItemView(
              id: 10,
              kind: HomeItemKind.album,
              title: 'An album',
              imagePath: 'a.jpg',
            ),
            HomeItemView(
              id: 11,
              kind: HomeItemKind.artist,
              title: 'A person',
              imagePath: 'b.jpg',
            ),
          ],
          id: 9,
        ),
      ]),
    ]);

    final cells = tester
        .widgetList<Artwork>(find.byType(Artwork))
        .where((art) => art.storedPath == 'a.jpg' || art.storedPath == 'b.jpg')
        .toList();

    expect(cells, hasLength(2));
    // A rounded square, which is not a circle: with two covers each is a
    // picture of its own, so it carries its own small corner radius rather than
    // taking the tile's.
    final album = cells.firstWhere((a) => a.storedPath == 'a.jpg');
    expect(album.borderRadius, lessThan(20));
    expect(cells.firstWhere((a) => a.storedPath == 'b.jpg').borderRadius, 999);
  });

  group('opening something from inside a collection', () {
    /// Unmounts deliberately. A detail view watches live drift queries, and
    /// drift posts a zero-duration cleanup timer when one is cancelled -- a
    /// scope torn down by the binding afterwards fails the test with "a
    /// Timer is still pending", which presents as the whole file hanging.
    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      // Zero does not work: the cleanup timer needs a tick to fire.
      await tester.pump(const Duration(milliseconds: 1));
    }

    /// A collection holding one album and one artist.
    HomeItemView mixedTargets() => collectionItem(
          'Mixed',
          [
            album('Antenna', id: 1),
            // Not the album fixture's own artist line, which would make
            // the finder ambiguous rather than the test wrong.
            const HomeItemView(
              id: 2,
              kind: HomeItemKind.artist,
              title: 'Camellia',
              refId: 2,
            ),
          ],
          id: 9,
        );

    testWidgets('an album opens on top, leaving the collection open',
        (tester) async {
      // The report this covers: it used to land in the page behind, under
      // the collection that was still open, so seeing it meant closing the
      // thing you clicked it from.
      var openedInPage = 0;
      await open(
        tester,
        [
          sectionOf([mixedTargets()]),
        ],
        onOpenAlbum: (_) => openedInPage++,
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Antenna'));
      await tester.pumpAndSettle();

      expect(openedInPage, 0, reason: 'not pushed into the page behind');
      expect(find.byType(AlbumDetailView), findsOneWidget);
      // And the collection it came from is still there underneath.
      expect(find.text('Mixed'), findsWidgets);

      await unmount(tester);
    });

    testWidgets('an artist does the same', (tester) async {
      var openedInPage = 0;
      await open(
        tester,
        [
          sectionOf([mixedTargets()]),
        ],
        onOpenArtist: (_) => openedInPage++,
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Camellia'));
      await tester.pumpAndSettle();

      expect(openedInPage, 0);
      expect(find.byType(ArtistDetailView), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('closing it goes back to the collection, not to the page',
        (tester) async {
      await open(tester, [
        sectionOf([mixedTargets()]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Antenna'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Close').first);
      await tester.pumpAndSettle();

      expect(find.byType(AlbumDetailView), findsNothing);
      // Still inside the collection, which is the whole point.
      expect(find.text('Play all'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('a tile on the page itself still opens the full page',
        (tester) async {
      // Unchanged on purpose: that is where editing and the caption strip
      // live, and nothing is covering it.
      var opened = 0;
      await open(
        tester,
        [
          sectionOf([album('Antenna', id: 1)]),
        ],
        onOpenAlbum: (_) => opened++,
      );

      await tester.tap(find.text('Antenna'));
      await tester.pumpAndSettle();

      expect(opened, 1);
      expect(find.byType(AlbumDetailView), findsNothing);
    });
  });

  group('a franchise on the page', () {
    HomeItemView franchise(
      String title, {
      int id = 5,
      String? subtitle = '2 characters · 12 tracks',
    }) =>
        HomeItemView(
          id: id,
          kind: HomeItemKind.copyright,
          title: title,
          refId: id,
          subtitle: subtitle,
        );

    /// Unmounts deliberately. A panel's detail view watches live drift queries,
    /// and drift posts a zero-duration cleanup timer when one is cancelled -- a
    /// scope torn down by the binding afterwards fails the test with "a Timer is
    /// still pending".
    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }

    CopyrightRepository copyrightsOf() =>
        CopyrightRepository(db: db, searchIndexer: SearchIndexer(db));

    testWidgets('is a tile with its name and what it holds', (tester) async {
      await open(tester, [
        sectionOf([franchise('Madoka')]),
      ]);

      expect(find.text('Madoka'), findsOneWidget);
      expect(find.text('2 characters · 12 tracks'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('wears a copyright mark where it has no picture yet',
        (tester) async {
      await open(tester, [
        sectionOf([franchise('Madoka')]),
      ]);

      expect(find.byIcon(Icons.copyright_outlined), findsOneWidget);
    });

    testWidgets('is a rounded square, not a circle', (tester) async {
      // Round is for a person everywhere else in the app.
      await open(tester, [
        sectionOf([franchise('Madoka')]),
      ]);

      final cover = tester.widget<Artwork>(
        find.descendant(
          of: find.byType(HomeTile),
          matching: find.byType(Artwork),
        ),
      );
      expect(cover.borderRadius, lessThan(20));
    });

    testWidgets('a click opens its page', (tester) async {
      final opened = <int>[];
      await open(
        tester,
        [
          sectionOf([franchise('Madoka', id: 7)]),
        ],
        onOpenCopyright: opened.add,
      );

      await tester.tap(find.text('Madoka'));
      await tester.pumpAndSettle();

      expect(opened, [7]);
    });

    testWidgets('a list row says what it holds and opens it too',
        (tester) async {
      final opened = <int>[];
      await open(
        tester,
        [
          sectionOf([franchise('Madoka', id: 7)], layout: HomeLayout.list),
        ],
        onOpenCopyright: opened.add,
      );

      expect(find.text('2 characters · 12 tracks'), findsOneWidget);
      await tester.tap(find.text('Madoka'));
      await tester.pumpAndSettle();

      expect(opened, [7]);
    });

    group('right-click', () {
      testWidgets('offers Play, Edit copyright and Remove, and nothing meant '
          'for a collection', (tester) async {
        await open(
          tester,
          [
            sectionOf([franchise('Madoka')]),
          ],
          onEditCopyright: (_) {},
        );

        await rightClick(tester, 'Madoka');

        final play = tester.getTopLeft(find.text('Play')).dy;
        final edit = tester.getTopLeft(find.text('Edit copyright')).dy;
        final remove = tester.getTopLeft(find.text('Remove from home')).dy;
        expect(play, lessThan(edit));
        expect(edit, lessThan(remove));
        expect(find.text('Change picture'), findsNothing,
            reason: 'its picture is the franchise\'s own, edited there');
      });

      testWidgets('Edit copyright opens its editor', (tester) async {
        int? edited;
        await open(
          tester,
          [
            sectionOf([franchise('Madoka', id: 7)]),
          ],
          onEditCopyright: (id) => edited = id,
        );

        await rightClick(tester, 'Madoka');
        await tester.tap(find.text('Edit copyright'));
        await tester.pumpAndSettle();

        expect(edited, 7);
      });

      testWidgets('no editor handed down means no Edit offered, not a dead '
          'one', (tester) async {
        await open(tester, [
          sectionOf([franchise('Madoka')]),
        ]);

        await rightClick(tester, 'Madoka');

        expect(find.text('Play'), findsOneWidget);
        expect(find.text('Edit copyright'), findsNothing);
      });

      testWidgets('Play queues everything that belongs to it, as that '
          'franchise', (tester) async {
        final madoka = (await copyrightsOf().create('Madoka'))!;
        Future<int> song(String title) =>
            db.into(db.tracks).insert(TracksCompanion.insert(
                  title: title,
                  nameKey: title.toLowerCase(),
                  copyrightId: Value(madoka),
                ));
        // Made in the opposite order to the one they are played in.
        final zed = await song('Zed');
        final alpha = await song('Alpha');
        final player = _RecordingPlayer(db);
        await open(
          tester,
          [
            sectionOf([franchise('Madoka', id: madoka)]),
          ],
          player: player,
        );

        await rightClick(tester, 'Madoka');
        await tester.tap(find.text('Play'));
        await tester.pumpAndSettle();

        expect(player.plays, hasLength(1));
        expect(player.plays.single.tracks, [alpha, zed]);
        expect(player.plays.single.source, QueueSource.copyright,
            reason: 'so the queue says it is from the franchise');
        expect(player.plays.single.refId, madoka);
        await unmount(tester);
      });
    });

    group('from inside a collection', () {
      HomeItemView box(List<HomeItemView> items) =>
          collectionItem('Box', items, id: 9);

      testWidgets('opens on top, leaving the collection open', (tester) async {
        var openedInPage = 0;
        await open(
          tester,
          [
            sectionOf([
              box([franchise('Madoka')]),
            ]),
          ],
          onOpenCopyright: (_) => openedInPage++,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Madoka'));
        await tester.pumpAndSettle();

        expect(openedInPage, 0, reason: 'not pushed into the page behind');
        expect(find.byType(CopyrightDetailView), findsOneWidget);
        expect(find.text('Box'), findsWidgets);

        await unmount(tester);
      });

      testWidgets('closing it goes back to the collection, not to the page',
          (tester) async {
        await open(tester, [
          sectionOf([
            box([franchise('Madoka')]),
          ]),
        ]);
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Madoka'));
        await tester.pumpAndSettle();
        expect(find.byType(CopyrightDetailView), findsOneWidget);

        // The last Close is the top panel's own: the collection's sits under it,
        // where a tap would land on the shade and only seem to work.
        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();

        expect(find.byType(CopyrightDetailView), findsNothing);
        expect(find.text('Play all'), findsOneWidget,
            reason: 'still inside the collection');

        await unmount(tester);
      });

      testWidgets('a tile on the page itself still opens the full page',
          (tester) async {
        var opened = 0;
        await open(
          tester,
          [
            sectionOf([franchise('Madoka')]),
          ],
          onOpenCopyright: (_) => opened++,
        );

        await tester.tap(find.text('Madoka'));
        await tester.pumpAndSettle();

        expect(opened, 1);
        expect(find.byType(CopyrightDetailView), findsNothing);
      });

      testWidgets('its editor closes the panels first, so it can be seen',
          (tester) async {
        int? edited;
        await open(
          tester,
          [
            sectionOf([
              box([franchise('Madoka', id: 7)]),
            ]),
          ],
          onEditCopyright: (id) => edited = id,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        expect(find.byType(HomeOverlayCard), findsOneWidget);

        await rightClick(tester, 'Madoka');
        await tester.tap(find.text('Edit copyright'));
        await tester.pumpAndSettle();

        expect(edited, 7);
        expect(find.byType(HomeOverlayCard), findsNothing,
            reason: 'an editor is a page, and would open under the panel');
      });

      testWidgets('the franchise chip on an album opened there opens the '
          'franchise on top', (tester) async {
        final madoka = (await copyrightsOf().create('Madoka'))!;
        final albumId = await db.into(db.albums).insert(AlbumsCompanion.insert(
              title: 'Disc One',
              nameKey: 'disc one',
              copyrightId: Value(madoka),
            ));
        await open(tester, [
          sectionOf([
            box([album('Disc One', id: albumId)]),
          ]),
        ]);
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Disc One'));
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(find.byType(CopyrightDetailView), findsNothing);

        await tester.tap(find.text('From: Madoka'));
        await tester.pumpAndSettle();

        expect(find.byType(CopyrightDetailView), findsOneWidget);
        await unmount(tester);
      });

      testWidgets('what is inside the franchise opens on top of it as well',
          (tester) async {
        // A franchise's page is made of links -- its characters, its albums --
        // and each is one more panel to walk back out of.
        final copyrights = copyrightsOf();
        final madoka = (await copyrights.create('Madoka'))!;
        final kaname = (await CatalogWriter(db).upsertArtist('Madoka Kaname')).id;
        await copyrights.defineCharacter(kaname);
        await copyrights.setCharacterCopyright(kaname, madoka);
        await db.into(db.albums).insert(AlbumsCompanion.insert(
              title: 'Disc One',
              nameKey: 'disc one',
              copyrightId: Value(madoka),
            ));
        await open(tester, [
          sectionOf([
            box([franchise('Madoka', id: madoka)]),
          ]),
        ]);
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Madoka'));
        await tester.pumpAndSettle();
        expect(find.byType(CopyrightDetailView), findsOneWidget);

        await tester.tap(find.text('Madoka Kaname'));
        await tester.pumpAndSettle();
        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(find.byType(CopyrightDetailView), findsOneWidget,
            reason: 'the franchise is still underneath');

        await tester.tap(find.byTooltip('Close').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Disc One'));
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(find.byType(CopyrightDetailView), findsOneWidget);

        await unmount(tester);
      });

      testWidgets('and so does the one on a character\'s page', (tester) async {
        final copyrights = copyrightsOf();
        final madoka = (await copyrights.create('Madoka'))!;
        final kaname = (await CatalogWriter(db).upsertArtist('Madoka Kaname')).id;
        await copyrights.defineCharacter(kaname);
        await copyrights.setCharacterCopyright(kaname, madoka);
        await open(tester, [
          sectionOf([
            box([
              HomeItemView(
                id: kaname,
                kind: HomeItemKind.artist,
                title: 'Madoka Kaname',
                refId: kaname,
              ),
            ]),
          ]),
        ]);
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Madoka Kaname'));
        await tester.pumpAndSettle();
        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(find.byType(CopyrightDetailView), findsNothing);

        await tester.tap(find.text('From: Madoka'));
        await tester.pumpAndSettle();

        expect(find.byType(CopyrightDetailView), findsOneWidget);
        await unmount(tester);
      });
    });

    testWidgets('can be found and pinned from the Add dialog', (tester) async {
      final copyrights = copyrightsOf();
      final madoka = (await copyrights.create('Puella Magi Madoka Magica'))!;
      final kaname = (await CatalogWriter(db).upsertArtist('Madoka Kaname')).id;
      await copyrights.defineCharacter(kaname);
      await copyrights.setCharacterCopyright(kaname, madoka);
      await db.into(db.tracks).insert(TracksCompanion.insert(
            title: 'Magia',
            nameKey: 'magia',
            copyrightId: Value(madoka),
          ));
      final writes = _RecordingWrites(db);
      await open(
        tester,
        [
          sectionOf([album('One')]),
        ],
        repository: writes,
      );

      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Copyright'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Madoka');
      await tester.pumpAndSettle();

      // Said the way the grid says it, with the picture's place held.
      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('1 character · 1 track'), findsOneWidget);

      await tester.tap(find.text('Puella Magi Madoka Magica'));
      await tester.pumpAndSettle();
      // The dialog reopens for the next one; leaving it is how the loop ends.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(writes.added, hasLength(1));
      expect(writes.added.single['kind'], HomeItemKind.copyright);
      expect(writes.added.single['refId'], madoka);
      await unmount(tester);
    });

    testWidgets('the Add dialog offers it among the kinds, and it is not a '
        'search', (tester) async {
      await open(tester, [
        sectionOf([album('One')]),
      ]);

      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ChoiceChip, 'Copyright'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Copyright'));
      await tester.pumpAndSettle();
      expect(find.byType(ExcludeDuplicatesCheck), findsNothing);
      expect(find.text('Find a copyright'), findsOneWidget,
          reason: 'it is found by name, like an album or an artist');

      await unmount(tester);
    });
  });

  group('a collection picture', () {
    testWidgets('only a collection is offered one', (tester) async {
      // Everything else shows what the library already has for it, and
      // overriding that here would be editing the album from the wrong place.
      await open(tester, [
        sectionOf([
          album('Antenna', id: 1),
          collectionItem('Box', const [], id: 9),
        ]),
      ]);

      await tester.tapAt(
        tester.getCenter(find.text('Antenna')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Change picture'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tester.tapAt(
        tester.getCenter(find.text('Box')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Change picture'), findsOneWidget);
    });

    testWidgets('it opens on the quadrant, with four quarters to aim at',
        (tester) async {
      await open(tester, [
        sectionOf([collectionItem('Box', const [], id: 9)]),
      ]);
      await tester.tapAt(
        tester.getCenter(find.text('Box')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Picture for'), findsOneWidget);
      // The mode lives in the title row, because it decides what the rest of
      // the dialog is asking.
      expect(find.text('Quadrant'), findsOneWidget);
      expect(find.text('Picture'), findsOneWidget);
      expect(find.byTooltip('Whatever comes next'), findsNWidgets(4));
    });

    testWidgets('clicking a quarter offers what is inside, searches included',
        (tester) async {
      // A collection whose contents are a rule still has pictures in it --
      // they just have to be asked for first.
      final albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Found', nameKey: 'found'),
          );
      final imageId = await db.into(db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc',
              storedPath: 'ab/abc.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      await (db.update(db.albums)..where((a) => a.id.equals(albumId)))
          .write(AlbumsCompanion(imageId: Value(imageId)));
      final trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'A song',
              nameKey: 'a song',
              albumId: Value(albumId),
            ),
          );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
          );

      await open(tester, [
        sectionOf([
          collectionItem(
            'Rules only',
            const [
              HomeItemView(
                id: 2,
                kind: HomeItemKind.query,
                title: 'Hardcore',
                query: 'tag:hardcore',
              ),
            ],
            id: 9,
          ),
        ]),
      ]);

      await tester.tapAt(
        tester.getCenter(find.text('Rules only')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Whatever comes next').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('first quarter'), findsOneWidget);
      expect(find.byTooltip('Found'), findsOneWidget);
    });

    testWidgets('switching to Picture offers one whole image instead',
        (tester) async {
      await open(tester, [
        sectionOf([collectionItem('Box', const [], id: 9)]),
      ]);
      await tester.tapAt(
        tester.getCenter(find.text('Box')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Picture'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Whatever comes next'), findsNothing);
      expect(find.text('Change it'), findsOneWidget);
    });

    testWidgets('a quarter with nothing to offer cannot be clicked',
        (tester) async {
      // Rather than opening a chooser with an empty grid in it.
      await open(tester, [
        sectionOf([collectionItem('Empty', const [], id: 9)]),
      ]);
      await tester.tapAt(
        tester.getCenter(find.text('Empty')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Whatever comes next').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('first quarter'), findsNothing);
      // Choosing a file is still the way out, from the whole-picture side.
      expect(find.text('Picture'), findsOneWidget);
    });

    testWidgets('the picture currently in use wears a check', (tester) async {
      // Opening the chooser should say what the answer is now, not only
      // offer to change it.
      final albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Cover', nameKey: 'cover'),
          );
      final imageId = await db.into(db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc',
              storedPath: 'ab/abc.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      await (db.update(db.albums)..where((a) => a.id.equals(albumId)))
          .write(AlbumsCompanion(imageId: Value(imageId)));

      await open(tester, [
        sectionOf([
          collectionItem(
            'Box',
            [
              const HomeItemView(
                id: 10,
                kind: HomeItemKind.album,
                title: 'Cover',
                imagePath: 'ab/abc.jpg',
              ),
            ],
            id: 9,
          ),
        ]),
      ]);

      await tester.tapAt(
        tester.getCenter(find.text('Box')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Picture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change it'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Cover'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing,
          reason: 'nothing chosen yet, so nothing is checked');
    });

    /// Opens the picture dialog on the collection titled [title], on the
    /// whole-picture side when [whole] says so.
    Future<void> openPictureDialog(
      WidgetTester tester,
      String title, {
      bool whole = false,
    }) async {
      await rightClick(tester, title);
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();
      if (whole) {
        await tester.tap(find.text('Picture'));
        await tester.pumpAndSettle();
      }
    }

    group('the button that changes the whole picture', () {
      testWidgets('is in the footer, beside Done, and not in the body',
          (tester) async {
        await open(tester, [
          sectionOf([collectionItem('Box', const [], id: 9)]),
        ]);
        await openPictureDialog(tester, 'Box', whole: true);

        final footer = find.ancestor(
          of: find.text('Change it'),
          matching: find.byType(OverflowBar),
        );
        expect(footer, findsOneWidget);
        expect(find.descendant(of: footer, matching: find.text('Done')),
            findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Change it')).dx,
          lessThan(tester.getTopLeft(find.text('Done')).dx),
        );
      });

      testWidgets('is at the left of the footer, with Done at the right',
          (tester) async {
        // Through the property, not the pixels: in the test font every glyph is
        // a full square and a footer pair has no slack, so left-and-right and
        // simply-right come out looking the same.
        await open(tester, [
          sectionOf([collectionItem('Box', const [], id: 9)]),
        ]);
        await openPictureDialog(tester, 'Box', whole: true);

        expect(
          tester.widget<AlertDialog>(find.byType(AlertDialog)).actionsAlignment,
          MainAxisAlignment.spaceBetween,
        );
      });

      testWidgets('leaves the picture the whole of the room it used to share',
          (tester) async {
        // The button took a row of its own under the picture, which is a strip of
        // the dialog spent on one button. With it in the footer the picture runs
        // down to the bottom of the dialog's body.
        await open(tester, [
          sectionOf([collectionItem('Box', const [], id: 9)]),
        ]);
        await openPictureDialog(tester, 'Box', whole: true);

        final body = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 560 && w.height == 470,
          ),
        );
        final picture = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(HomeArtwork),
        );

        expect(tester.getRect(picture).bottom,
            closeTo(tester.getRect(body).bottom, 1));
      });

      testWidgets('is there for the whole picture and gone for the quarters',
          (tester) async {
        await open(tester, [
          sectionOf([collectionItem('Box', const [], id: 9)]),
        ]);
        await openPictureDialog(tester, 'Box');

        // Quarters are chosen by clicking them: nothing to change as a whole.
        expect(find.text('Change it'), findsNothing);
        expect(find.text('Done'), findsOneWidget);
        expect(
          tester.widget<AlertDialog>(find.byType(AlertDialog)).actionsAlignment,
          isNull,
          reason: 'Done alone goes at the end, where it always was',
        );

        await tester.tap(find.text('Picture'));
        await tester.pumpAndSettle();
        expect(find.text('Change it'), findsOneWidget);

        await tester.tap(find.text('Quadrant'));
        await tester.pumpAndSettle();
        expect(find.text('Change it'), findsNothing);
      });

      testWidgets('still opens the chooser', (tester) async {
        await open(tester, [
          sectionOf([collectionItem('Box', const [], id: 9)]),
        ]);
        await openPictureDialog(tester, 'Box', whole: true);

        await tester.tap(find.text('Change it'));
        await tester.pumpAndSettle();

        expect(find.text('Choose a file'), findsOneWidget);
      });

      testWidgets('and so does clicking the picture itself', (tester) async {
        await open(tester, [
          sectionOf([collectionItem('Box', const [], id: 9)]),
        ]);
        await openPictureDialog(tester, 'Box', whole: true);

        await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(HomeArtwork),
        ));
        await tester.pumpAndSettle();

        expect(find.text('Choose a file'), findsOneWidget);
      });
    });

    group('the button that crops the picture', () {
      // Beside Change it, for the other thing to do to the picture a tile shows:
      // choose a different part of it, rather than a different picture.
      HomeItemView cover() => const HomeItemView(
            id: 10,
            kind: HomeItemKind.album,
            title: 'Cover',
            imagePath: 'ab/abc.jpg',
          );

      /// A collection that was given its own picture, as opposed to one that
      /// shows the first it holds.
      HomeItemView withOwnPicture() => const HomeItemView(
            id: 9,
            kind: HomeItemKind.collection,
            title: 'Box',
            imagePath: 'ab/abc.jpg',
            artworkMode: HomeArtworkMode.single,
          );

      /// The file the picture is stored as, so that there is something to crop.
      File storedCover() => ArtStore(artRoot).fileFor('ab/abc.jpg')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);

      /// Opens the whole-picture side of the collection holding [inside] (or the
      /// [item] given), with the crop question answered by [answer]. The question
      /// of which part of a picture *picked* to keep is one this must never ask.
      Future<(_RecordingPictures, _Chooser)> openOn(
        WidgetTester tester,
        SquareChoice answer, {
        List<HomeItemView> inside = const [],
        HomeItemView? item,
        bool whole = true,
      }) async {
        final home = _RecordingPictures(db);
        final chooser = _Chooser(answer);
        await open(
          tester,
          [
            sectionOf([item ?? collectionItem('Box', inside, id: 9)]),
          ],
          repository: home,
          overrides: [
            recropChooserProvider.overrideWithValue(chooser.call),
            squareChooserProvider.overrideWithValue(
              (context, file) async => fail('this is not a pick'),
            ),
          ],
        );
        await openPictureDialog(tester, 'Box', whole: whole);
        return (home, chooser);
      }

      Future<void> crop(WidgetTester tester) async {
        await tester.tap(find.byTooltip('Crop the picture'));
        await tester.pumpAndSettle();
      }

      testWidgets('is an icon button in the footer, between Change it and Done',
          (tester) async {
        storedCover();
        await openOn(tester, const NoPicture(), inside: [cover()]);

        expect(find.widgetWithIcon(IconButton, Icons.crop), findsOneWidget);
        expect(find.text('Crop'), findsNothing, reason: 'an icon, not words');

        final footer = find.ancestor(
          of: find.byTooltip('Crop the picture'),
          matching: find.byType(OverflowBar),
        );
        expect(footer, findsOneWidget);
        expect(find.descendant(of: footer, matching: find.text('Change it')),
            findsOneWidget);
        expect(find.descendant(of: footer, matching: find.text('Done')),
            findsOneWidget);

        final change = tester.getRect(find.text('Change it'));
        final crop = tester.getRect(find.widgetWithIcon(IconButton, Icons.crop));
        final done = tester.getRect(find.text('Done'));
        expect(crop.left, greaterThan(change.right));
        expect(crop.right, lessThan(done.left));
        expect(crop.center.dy, closeTo(change.center.dy, 2),
            reason: 'in the one row');
      });

      testWidgets('leaves Change it at the left and Done at the right',
          (tester) async {
        storedCover();
        await openOn(tester, const NoPicture(), inside: [cover()]);

        expect(
          tester.widget<AlertDialog>(find.byType(AlertDialog)).actionsAlignment,
          MainAxisAlignment.spaceBetween,
        );
        // Not left in the middle, which is where a third thing between two goes.
        final dialog = tester.getRect(find.byType(AlertDialog));
        expect(tester.getRect(find.text('Done')).right, greaterThan(dialog.center.dx));
        expect(tester.getRect(find.text('Change it')).left, lessThan(dialog.center.dx));
        expect(
          tester.getRect(find.widgetWithIcon(IconButton, Icons.crop)).right,
          lessThan(dialog.center.dx),
          reason: 'it travels with Change it',
        );
      });

      testWidgets('is there only when there is a picture to crop', (tester) async {
        await openOn(tester, const NoPicture());

        expect(find.text('Change it'), findsOneWidget);
        expect(find.byTooltip('Crop the picture'), findsNothing);
      });

      testWidgets('is for the whole picture, and gone for the quarters',
          (tester) async {
        storedCover();
        await openOn(tester, const NoPicture(), inside: [cover()], whole: false);

        expect(find.byTooltip('Crop the picture'), findsNothing);

        await tester.tap(find.text('Picture'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Crop the picture'), findsOneWidget);

        await tester.tap(find.text('Quadrant'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Crop the picture'), findsNothing);
      });

      testWidgets('asks about the file the library holds for the picture that '
          'was chosen', (tester) async {
        final file = storedCover();
        final (_, chooser) =
            await openOn(tester, const NoPicture(), item: withOwnPicture());

        await crop(tester);

        expect(chooser.asked, [file.path]);
      });

      testWidgets('and for the one a tile shows when none was chosen: the first '
          'it holds', (tester) async {
        final file = storedCover();
        final (_, chooser) =
            await openOn(tester, const NoPicture(), inside: [cover()]);

        await crop(tester);

        expect(chooser.asked, [file.path]);
      });

      testWidgets('what is kept is stored as a picture of its own and made the '
          "tile's", (tester) async {
        storedCover();
        final (home, _) = await openOn(
          tester,
          CroppedPicture(Uint8List.fromList([4, 5])),
          item: withOwnPicture(),
        );

        await crop(tester);

        expect(home.storedBytes.single, [4, 5]);
        expect(home.storedFiles, isEmpty,
            reason: 'the picture it was cut from is not stored again');
        expect(home.wholePaths, ['stored/cut.png']);
        expect(home.pinned, isEmpty);
      });

      testWidgets('a tile that was showing the first picture it holds is given '
          'the cut of it', (tester) async {
        storedCover();
        final (home, _) = await openOn(
          tester,
          CroppedPicture(Uint8List.fromList([6])),
          inside: [cover()],
        );

        await crop(tester);

        expect(home.wholePaths, ['stored/cut.png']);
      });

      testWidgets('backing out, or keeping all of it, changes nothing and says '
          'nothing', (tester) async {
        storedCover();
        final (home, chooser) =
            await openOn(tester, const NoPicture(), item: withOwnPicture());

        await crop(tester);

        expect(chooser.asked, hasLength(1));
        expect(home.storedBytes, isEmpty);
        expect(home.storedFiles, isEmpty);
        expect(home.wholePaths, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('a picture that could not be opened says so and changes '
          'nothing', (tester) async {
        storedCover();
        final (home, _) =
            await openOn(tester, const WholePicture(), item: withOwnPicture());

        await crop(tester);

        expect(find.text('That picture could not be opened to crop it.'),
            findsOneWidget);
        expect(home.storedBytes, isEmpty);
        expect(home.wholePaths, isEmpty);
      });

      testWidgets('a picture whose file has gone says so too, without asking '
          'anything', (tester) async {
        // Nothing stored on disk for 'ab/abc.jpg'.
        final (home, chooser) =
            await openOn(tester, const NoPicture(), item: withOwnPicture());

        await crop(tester);

        expect(chooser.asked, isEmpty, reason: 'there is nothing to look at');
        expect(find.text('That picture could not be opened to crop it.'),
            findsOneWidget);
        expect(home.wholePaths, isEmpty);
      });

      testWidgets('leaves the dialog open, on the new picture', (tester) async {
        storedCover();
        await openOn(
          tester,
          CroppedPicture(Uint8List.fromList([4, 5])),
          item: withOwnPicture(),
        );

        await crop(tester);

        expect(find.textContaining('Picture for'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
      });
    });

    group('a picture that is not square', () {
      HomeItemView cover() => const HomeItemView(
            id: 10,
            kind: HomeItemKind.album,
            title: 'Cover',
            imagePath: 'ab/abc.jpg',
          );

      /// The file a collection's own cover is stored as, so there is something
      /// for the question to be about.
      File storedCover() => ArtStore(artRoot).fileFor('ab/abc.jpg')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);

      /// Opens a collection holding [inside], on the side that sets one whole
      /// picture ([whole]) or the quarters, with the file picker answering
      /// [picked] and the crop question answering [answer].
      Future<(_RecordingPictures, _Chooser)> openPicker(
        WidgetTester tester,
        SquareChoice answer, {
        List<HomeItemView> inside = const [],
        File? picked,
        bool whole = true,
      }) async {
        final home = _RecordingPictures(db);
        final chooser = _Chooser(answer);
        await open(
          tester,
          [
            sectionOf([collectionItem('Box', inside, id: 9)]),
          ],
          repository: home,
          overrides: [
            imageFilePickerProvider.overrideWithValue(() async => picked),
            squareChooserProvider.overrideWithValue(chooser.call),
          ],
        );
        await openPictureDialog(tester, 'Box', whole: whole);
        return (home, chooser);
      }

      Future<void> changeIt(WidgetTester tester) async {
        await tester.tap(find.text('Change it'));
        await tester.pumpAndSettle();
      }

      Future<void> chooseAFile(WidgetTester tester) async {
        await tester.tap(find.text('Choose a file'));
        await tester.pumpAndSettle();
      }

      testWidgets('picked from disk is asked about, and the part chosen is '
          'what is stored and used', (tester) async {
        final (home, chooser) = await openPicker(
          tester,
          CroppedPicture(Uint8List.fromList([9, 8, 7])),
          picked: File('wide.png'),
        );

        await changeIt(tester);
        await chooseAFile(tester);

        expect(chooser.asked, ['wide.png']);
        expect(home.storedBytes.single, [9, 8, 7]);
        expect(home.storedFiles, isEmpty,
            reason: 'the picture it was cut from is not stored as well');
        expect(home.wholePaths, ['stored/cut.png']);
      });

      testWidgets('that is square is stored as it was, with nothing cut',
          (tester) async {
        final (home, chooser) = await openPicker(
          tester,
          const WholePicture(),
          picked: File('square.png'),
        );

        await changeIt(tester);
        await chooseAFile(tester);

        expect(chooser.asked, ['square.png']);
        expect(home.storedFiles.map((f) => f.path), ['square.png']);
        expect(home.storedBytes, isEmpty);
        expect(home.wholePaths, ['stored/file.png']);
      });

      testWidgets('backed out of leaves the picture as it was', (tester) async {
        final (home, chooser) = await openPicker(
          tester,
          const NoPicture(),
          picked: File('wide.png'),
        );

        await changeIt(tester);
        await chooseAFile(tester);

        expect(chooser.asked, ['wide.png']);
        expect(home.storedFiles, isEmpty);
        expect(home.storedBytes, isEmpty);
        expect(home.wholePaths, isEmpty);
      });

      testWidgets('is never asked about when no file was picked',
          (tester) async {
        final (home, chooser) = await openPicker(tester, const WholePicture());

        await changeIt(tester);
        await chooseAFile(tester);

        expect(chooser.asked, isEmpty);
        expect(home.storedFiles, isEmpty);
        expect(home.wholePaths, isEmpty);
      });

      testWidgets('a cover from the collection is asked about the same way, '
          'and what is cut is stored as a picture of its own', (tester) async {
        final file = storedCover();
        final (home, chooser) = await openPicker(
          tester,
          CroppedPicture(Uint8List.fromList([4, 5])),
          inside: [cover()],
        );

        await changeIt(tester);
        await tester.tap(find.byTooltip('Cover'));
        await tester.pumpAndSettle();

        expect(chooser.asked, [file.path]);
        expect(home.storedBytes.single, [4, 5]);
        expect(home.wholePaths, ['stored/cut.png']);
      });

      testWidgets('a cover from the collection that is square is used as it '
          'is, by the path it is already stored under', (tester) async {
        storedCover();
        final (home, chooser) = await openPicker(
          tester,
          const WholePicture(),
          inside: [cover()],
        );

        await changeIt(tester);
        await tester.tap(find.byTooltip('Cover'));
        await tester.pumpAndSettle();

        expect(chooser.asked, hasLength(1));
        expect(home.wholePaths, ['ab/abc.jpg']);
        expect(home.storedFiles, isEmpty, reason: 'it is in the store already');
        expect(home.storedBytes, isEmpty);
      });

      testWidgets('a cover from the collection that is not square can be '
          'backed out of', (tester) async {
        storedCover();
        final (home, _) = await openPicker(
          tester,
          const NoPicture(),
          inside: [cover()],
        );

        await changeIt(tester);
        await tester.tap(find.byTooltip('Cover'));
        await tester.pumpAndSettle();

        expect(home.wholePaths, isEmpty);
        expect(home.storedBytes, isEmpty);
      });

      testWidgets('a cover whose file has gone is used as it always was, there '
          'being nothing to look at', (tester) async {
        // Nothing stored on disk for 'ab/abc.jpg'.
        final (home, chooser) = await openPicker(
          tester,
          const NoPicture(),
          inside: [cover()],
        );

        await changeIt(tester);
        await tester.tap(find.byTooltip('Cover'));
        await tester.pumpAndSettle();

        expect(chooser.asked, isEmpty);
        expect(home.wholePaths, ['ab/abc.jpg']);
      });

      testWidgets('for one quarter, the part chosen is what is pinned there',
          (tester) async {
        final (home, chooser) = await openPicker(
          tester,
          CroppedPicture(Uint8List.fromList([6])),
          inside: [cover()],
          picked: File('wide.png'),
          whole: false,
        );

        await tester.tap(find.byTooltip('Whatever comes next').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('first quarter'), findsOneWidget);
        await chooseAFile(tester);

        expect(chooser.asked, ['wide.png']);
        expect(home.storedBytes.single, [6]);
        expect(home.pinned, [(slot: 0, path: 'stored/cut.png')]);
      });

      testWidgets('for one quarter, backing out pins nothing', (tester) async {
        final (home, _) = await openPicker(
          tester,
          const NoPicture(),
          inside: [cover()],
          picked: File('wide.png'),
          whole: false,
        );

        await tester.tap(find.byTooltip('Whatever comes next').first);
        await tester.pumpAndSettle();
        await chooseAFile(tester);

        expect(home.pinned, isEmpty);
        expect(home.storedBytes, isEmpty);
      });

      testWidgets('for one quarter, a square one is stored and pinned as it '
          'was', (tester) async {
        final (home, _) = await openPicker(
          tester,
          const WholePicture(),
          inside: [cover()],
          picked: File('square.png'),
          whole: false,
        );

        await tester.tap(find.byTooltip('Whatever comes next').first);
        await tester.pumpAndSettle();
        await chooseAFile(tester);

        expect(home.storedFiles.map((f) => f.path), ['square.png']);
        expect(home.pinned, [(slot: 0, path: 'stored/file.png')]);
      });

      testWidgets('leaving a quarter automatic asks nothing and picks nothing',
          (tester) async {
        final (home, chooser) = await openPicker(
          tester,
          const WholePicture(),
          inside: [cover()],
          picked: File('wide.png'),
          whole: false,
        );

        await tester.tap(find.byTooltip('Whatever comes next').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Leave it automatic'));
        await tester.pumpAndSettle();

        expect(chooser.asked, isEmpty);
        expect(home.pinned, [(slot: 0, path: null)]);
        expect(home.storedFiles, isEmpty);
      });
    });
  });

  group('a collection open on screen follows the database', () {
    /// This group deliberately does *not* fake [homeProvider]: what is being
    /// checked is that the panel re-reads the page, which a fixed stream
    /// cannot show. That means a live drift query, so each test unmounts
    /// deliberately at the end -- drift posts a zero-duration cleanup timer
    /// when a query stream is cancelled, and a scope torn down by the binding
    /// afterwards fails the test with "a Timer is still pending".
    Future<void> openLive(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            artStoreProvider.overrideWithValue(ArtStore(artRoot)),
            playbackEngineProvider.overrideWithValue(SilentEngine()),
            playerProvider.overrideWith(() => IdlePlayer(db)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: HomeView(
                onOpenAlbum: (_) {},
                onOpenArtist: (_) {},
                onOpenCopyright: (_) {},
                onOpenPlaylist: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      // Zero does not work: the cleanup timer needs a tick to fire.
      await tester.pump(const Duration(milliseconds: 1));
    }

    /// A section holding one empty collection, and a track a search can find.
    Future<int> seed() async {
      await db.delete(db.homeSections).go();
      final repository = HomeRepository(db);
      final sectionId = await repository.addSection(title: 'Mine');
      final collectionId = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mixed',
      );

      final trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Found by search', nameKey: 'found'),
          );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
          );
      return collectionId;
    }

    testWidgets('a search added while it is open shows its results at once',
        (tester) async {
      // The bug this covers: the panel held the collection it was handed when
      // it opened, and a dialog route is never rebuilt by the page behind it
      // -- so a rule added from in here was written and never shown.
      final collectionId = await seed();
      await openLive(tester);

      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      expect(find.text('Found by search'), findsNothing);

      await HomeRepository(db).addItem(
        sectionId: (await HomeRepository(db).watchHome().first).single.id,
        parentId: collectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsOneWidget);
      expect(find.text('Songs where tag:hardcore'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('removing the rule takes its results with it', (tester) async {
      final collectionId = await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      final searchId = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );

      await openLive(tester);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      expect(find.text('Found by search'), findsOneWidget);

      await repository.removeItem(searchId);
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsNothing);
      expect(find.text('Songs where tag:hardcore'), findsNothing);

      await unmount(tester);
    });

    testWidgets('a search can be dragged above the items placed before it',
        (tester) async {
      // Reordering a block is an ordinary reorder of the children, so this
      // goes through the same move the rest of the page uses.
      final collectionId = await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      final albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Picked', nameKey: 'picked'),
          );
      final pickedId = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );
      final searchId = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );

      await openLive(tester);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      // The album was added first, so it is above the rule to begin with.
      expect(
        tester.getTopLeft(find.text('Picked')).dy,
        lessThan(tester.getTopLeft(find.text('Songs where tag:hardcore')).dy),
      );

      await repository.moveItem(
        searchId,
        sectionId: sectionId,
        newParentId: collectionId,
        beforeId: pickedId,
      );
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(find.text('Songs where tag:hardcore')).dy,
        lessThan(tester.getTopLeft(find.text('Picked')).dy),
        reason: 'the block moved with its rule',
      );

      await unmount(tester);
    });

    testWidgets('an ordinary item added while it is open shows up too',
        (tester) async {
      // Not only searches: the panel was equally frozen for anything else
      // dropped or added into it.
      final collectionId = await seed();
      await openLive(tester);

      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      final repository = HomeRepository(db);
      final albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Antenna', nameKey: 'antenna'),
          );
      await repository.addItem(
        sectionId: (await repository.watchHome().first).single.id,
        parentId: collectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );
      await tester.pumpAndSettle();

      expect(find.text('Antenna'), findsOneWidget);

      await unmount(tester);
    });

    // The tile of a collection on the page -- not its panel -- is made of the
    // pictures of what is in it, and has to follow them. What the page paints for
    // it is read off the Artwork widgets the tile is made of.
    List<String?> paintedFor(WidgetTester tester, String title) {
      final tile = find
          .ancestor(of: find.text(title), matching: find.byType(HomeTile))
          .first;
      return [
        for (final art in tester.widgetList<Artwork>(
          find.descendant(of: tile, matching: find.byType(Artwork)),
        ))
          art.storedPath,
      ];
    }

    Future<int> imageRow(String path) => db.into(db.images).insert(
          ImagesCompanion.insert(
            sha256: path,
            storedPath: path,
            mimeType: 'image/jpeg',
            byteSize: 1,
            kind: ImageKind.userProvided,
          ),
        );

    /// An album with a cover of its own, placed in [parentId].
    Future<int> placeAlbum(
      HomeRepository repository,
      int sectionId,
      int parentId,
      String title,
      String cover,
    ) async {
      final imageId = await imageRow(cover);
      final albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: title,
              nameKey: title.toLowerCase(),
              imageId: Value(imageId),
            ),
          );
      await repository.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: HomeItemKind.album,
        refId: albumId,
      );
      return albumId;
    }

    testWidgets('the tile of a collection follows a picture chosen for one of '
        'the collections inside it', (tester) async {
      // Three collections, each with a picture chosen for it and albums of its
      // own. The first one's albums used to fill the outer tile, so changing the
      // picture of the second changed nothing on screen.
      await db.delete(db.homeSections).go();
      final repository = HomeRepository(db);
      final sectionId = await repository.addSection(title: 'Mine');
      final outer = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Outer',
      );
      final kids = <int>[];
      for (var k = 1; k <= 3; k++) {
        final kid = await repository.addItem(
          sectionId: sectionId,
          parentId: outer,
          kind: HomeItemKind.collection,
          label: 'Kid $k',
        );
        kids.add(kid);
        for (var a = 1; a <= 3; a++) {
          await placeAlbum(
              repository, sectionId, kid, 'Album $k.$a', 'album-$k-$a.jpg');
        }
        await imageRow('chosen-$k.jpg');
        await repository.setItemArtworkMode(kid, HomeArtworkMode.single);
        await repository.setItemImageFromPath(kid, 'chosen-$k.jpg');
      }

      await openLive(tester);
      expect(paintedFor(tester, 'Outer'),
          ['chosen-1.jpg', 'chosen-2.jpg', 'chosen-3.jpg']);

      await imageRow('changed.jpg');
      await repository.setItemImageFromPath(kids[1], 'changed.jpg');
      await tester.pumpAndSettle();

      expect(paintedFor(tester, 'Outer'),
          ['chosen-1.jpg', 'changed.jpg', 'chosen-3.jpg']);

      await unmount(tester);
    });

    testWidgets('the tile of a collection follows a picture pinned to a quarter '
        'of one of the collections inside it', (tester) async {
      await db.delete(db.homeSections).go();
      final repository = HomeRepository(db);
      final sectionId = await repository.addSection(title: 'Mine');
      final outer = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Outer',
      );
      final kids = <int>[];
      for (var k = 1; k <= 2; k++) {
        final kid = await repository.addItem(
          sectionId: sectionId,
          parentId: outer,
          kind: HomeItemKind.collection,
          label: 'Kid $k',
        );
        kids.add(kid);
        await placeAlbum(repository, sectionId, kid, 'Album $k', 'album-$k.jpg');
      }

      await openLive(tester);
      expect(paintedFor(tester, 'Outer'), ['album-1.jpg', 'album-2.jpg']);

      await imageRow('pinned.jpg');
      await repository.setQuadrantImage(kids[1], 2, 'pinned.jpg');
      await tester.pumpAndSettle();

      expect(paintedFor(tester, 'Outer'), ['album-1.jpg', 'pinned.jpg']);

      await unmount(tester);
    });

    testWidgets('the tile of a collection follows the cover of an album in it',
        (tester) async {
      await db.delete(db.homeSections).go();
      final repository = HomeRepository(db);
      final sectionId = await repository.addSection(title: 'Mine');
      final outer = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Outer',
      );
      await placeAlbum(repository, sectionId, outer, 'One', 'one.jpg');
      final two = await placeAlbum(repository, sectionId, outer, 'Two', 'two.jpg');

      await openLive(tester);
      expect(paintedFor(tester, 'Outer'), ['one.jpg', 'two.jpg']);

      final newId = await imageRow('two-new.jpg');
      await (db.update(db.albums)..where((a) => a.id.equals(two)))
          .write(AlbumsCompanion(imageId: Value(newId)));
      await tester.pumpAndSettle();

      expect(paintedFor(tester, 'Outer'), ['one.jpg', 'two-new.jpg']);

      await unmount(tester);
    });

    testWidgets('a search that leaves out duplicates re-runs when something is '
        'placed beside it', (tester) async {
      // Nothing about the rule changed -- what changed is what is next to it,
      // which is part of the question. Keyed on the rule alone, the panel
      // would go on showing the answer to the question as it was.
      final collectionId = await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryExcludeDuplicates: true,
      );

      await openLive(tester);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      expect(find.text('Found by search'), findsOneWidget,
          reason: 'the rule found it, and nothing beside it has it yet');

      final trackId = (await db.select(db.tracks).getSingle()).id;
      await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.track,
        refId: trackId,
      );
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsOneWidget,
          reason: 'now the tile placed by hand, and the rule gave its copy up');
      expect(find.text('Nothing matches it right now.'), findsOneWidget,
          reason: 'which means it was run again');

      await unmount(tester);
    });

    testWidgets('rewriting a rule re-runs it rather than keeping what it found',
        (tester) async {
      final collectionId = await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      final searchId = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );

      await openLive(tester);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      expect(find.text('Found by search'), findsOneWidget);

      await repository.setItemQuery(searchId, 'tag:nothing-matches-this');
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsNothing);

      await unmount(tester);
    });

    testWidgets('a search\'s own panel follows its rule while it is open',
        (tester) async {
      // The same bug as the collection's, for the same reason: a dialog route
      // is not rebuilt by the page behind it, so a rule rewritten from inside
      // the panel -- through "Edit the search" -- was saved and never shown.
      await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      final searchId = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );

      await openLive(tester);
      await tester.tap(find.text('Songs where tag:hardcore'));
      await tester.pumpAndSettle();
      expect(find.text('Found by search'), findsOneWidget);
      expect(find.text('1 song'), findsOneWidget);

      await repository.setItemQuery(searchId, 'tag:nothing-matches-this');
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsNothing);
      expect(find.text('Nothing matches it right now.'), findsOneWidget);
      expect(find.text('Songs where tag:nothing-matches-this'), findsWidgets,
          reason: 'the panel\'s title follows the rule as well');

      await unmount(tester);
    });

    testWidgets('turning a search into a tile takes its results out of the '
        'open collection, and back puts them in', (tester) async {
      final collectionId = await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      final searchId = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );

      await openLive(tester);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      expect(find.text('Found by search'), findsOneWidget,
          reason: 'a block lists what it finds where it stands');

      await repository.setQueryAsTile(searchId, true);
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsNothing,
          reason: 'a tile opens into it instead');
      expect(find.text('Songs where tag:hardcore'), findsOneWidget,
          reason: 'still there, as a tile');

      await repository.setQueryAsTile(searchId, false);
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('a search leaves out what a search in a collection above '
        'found', (tester) async {
      // Two collections' worth of structure: the one above holds the search
      // that finds the song, and the one below holds a search that would find
      // it again. Asked to leave out duplicates, it looks *into* the collection
      // above and sees that the song is already on the page.
      final collectionId = await seed();
      final repository = HomeRepository(db);
      final sectionId = (await repository.watchHome().first).single.id;
      final above = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.collection,
        label: 'Above',
      );
      await repository.addItem(
        sectionId: sectionId,
        parentId: above,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
      );
      final below = await repository.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.query,
        label: 'Again',
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryExcludeDuplicates: true,
      );

      await openLive(tester);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsNothing);
      expect(find.text('Nothing matches it right now.'), findsOneWidget,
          reason: 'the song is already shown by the search inside Above');

      // And the control: without the checkmark it shows the song again.
      await repository.setItemQuery(
        below,
        'tag:hardcore',
        excludeDuplicates: false,
      );
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsOneWidget);

      await unmount(tester);
    });
  });

  group('the search dialogs\' footer', () {
    /// A search with every setting somebody could have changed, sitting in a
    /// collection so its block's menu is reachable.
    const rule = HomeItemView(
      id: 2,
      kind: HomeItemKind.query,
      title: 'Loud',
      label: 'Loud',
      query: 'tag:hardcore',
      queryType: HomeQueryType.track,
      queryExcludeDuplicates: true,
    );

    /// Ends a test with the tree taken down on purpose. The rule field reads
    /// suggestions from the live database, and drift posts a cleanup timer when
    /// that stream is cancelled -- which a scope torn down by the binding
    /// afterwards reports as "a Timer is still pending".
    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }

    /// The dialog's visible card. `find.byType(AlertDialog)` is the whole
    /// padded area it is laid out in, which is as wide as the screen.
    Rect card(WidgetTester tester) => tester.getRect(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(Material),
              )
              .first,
        );

    /// Opens the add dialog on a search.
    Future<_RecordingWrites> openAddSearch(WidgetTester tester) async {
      final writes = _RecordingWrites(db);
      await open(
        tester,
        [
          sectionOf([album('One')]),
        ],
        repository: writes,
      );
      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Search'));
      await tester.pumpAndSettle();
      return writes;
    }

    testWidgets('Exclude duplicates is a checkmark at the left, beside the buttons',
        (tester) async {
      await openAddSearch(tester);

      final check = tester.getRect(find.byType(ExcludeDuplicatesCheck));
      final cancel = tester.getRect(find.widgetWithText(TextButton, 'Cancel'));
      final add = tester.getRect(find.widgetWithText(FilledButton, 'Add'));
      final dialog = card(tester);

      expect(find.text('Exclude duplicates'), findsOneWidget);
      expect(find.byType(Checkbox), findsOneWidget);
      expect(check.right, lessThan(cancel.left),
          reason: 'left of the buttons, not above or between them');
      expect(check.left - dialog.left, lessThan(48),
          reason: 'against the left edge of the footer');
      expect((check.center.dy - add.center.dy).abs(), lessThan(12),
          reason: 'on the same line as the buttons');
      expect(dialog.right - add.right, lessThan(48),
          reason: 'and the buttons against the right edge');

      // The geometry above holds in the test font, where every letter is a
      // full square and the checkmark's label is wide enough to leave the
      // footer no slack -- so it cannot tell "pushed to the left" from "packed
      // at the right". What does the pushing is the dialog's own alignment, and
      // that is the same in any font.
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).actionsAlignment,
        MainAxisAlignment.spaceBetween,
        reason: 'the checkmark at one edge and the buttons at the other',
      );
      await unmount(tester);
    });

    testWidgets('it starts unchecked, and a tap on its words checks it',
        (tester) async {
      await openAddSearch(tester);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

      await tester.tap(find.text('Exclude duplicates'));
      await tester.pumpAndSettle();

      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      await unmount(tester);
    });

    testWidgets('only a search has one', (tester) async {
      await openAddSearch(tester);
      expect(find.byType(ExcludeDuplicatesCheck), findsOneWidget);

      for (final kind in [
        'Album',
        'Artist',
        'Copyright',
        'Playlist',
        'Song',
        'Collection',
      ]) {
        await tester.tap(find.widgetWithText(ChoiceChip, kind));
        await tester.pumpAndSettle();
        expect(find.byType(ExcludeDuplicatesCheck), findsNothing,
            reason: kind);
      }
      await unmount(tester);
    });

    testWidgets('a short window scrolls the search form instead of cutting it '
        'off', (tester) async {
      // Seven kinds of thing to add take two or three lines of chips, and what
      // is left for the form beneath them shrinks with the window. It used to
      // be cut off at the bottom with its last field out of reach.
      await open(
        tester,
        [
          sectionOf([album('One')]),
        ],
        size: const Size(1000, 520),
      );
      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Search'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'nothing overflows');

      final form = find.byType(SingleChildScrollView);
      final last = find.byType(DropdownMenu<HomeQueryGroup>);
      expect(form, findsOneWidget);
      expect(last, findsOneWidget);
      expect(tester.getRect(last).bottom, greaterThan(tester.getRect(form).bottom),
          reason: 'out of sight to begin with, in a window this short');

      await tester.ensureVisible(last);
      await tester.pumpAndSettle();

      expect(tester.getRect(last).bottom,
          lessThanOrEqualTo(tester.getRect(form).bottom),
          reason: 'and brought into view by scrolling');
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('a low window gives adding all of itself', (tester) async {
      usePhoneScreen(tester, const Size(1000, 400));
      await open(tester, [
        sectionOf([album('One')]),
      ], size: const Size(1000, 400));
      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      for (final kind in ['Album', 'Search', 'Collection']) {
        final chip = find.widgetWithText(ChoiceChip, kind);
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: kind);
      }
      await unmount(tester);
    });

    testWidgets('a window made low while adding still shows what is found', (tester) async {
      usePhoneScreen(tester, const Size(1000, 800));
      await open(tester, [
        sectionOf([album('One')]),
      ], size: const Size(1000, 800));
      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      usePhoneScreen(tester, const Size(392, 395));
      await tester.binding.setSurfaceSize(const Size(392, 395));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final field = find.byType(TextField);
      final dialog = find.byType(Dialog);
      expect(tester.getRect(find.text('Cancel')).top - tester.getRect(field).bottom, greaterThan(100));
      expect(dialog, findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the seven kinds are compact chips, so another line of them '
        'costs the form little', (tester) async {
      await open(tester, [
        sectionOf([album('One')]),
      ]);
      await tester.tap(find.byTooltip('Add items to "Mine"'));
      await tester.pumpAndSettle();

      for (final kind in [
        'Album',
        'Artist',
        'Copyright',
        'Playlist',
        'Song',
        'Collection',
        'Search',
      ]) {
        final chip = find.widgetWithText(ChoiceChip, kind);
        expect(chip, findsOneWidget, reason: kind);
        expect(tester.getSize(chip).height, lessThan(44),
            reason: '$kind is not padded out to the 48px a touch screen wants');
      }
      await unmount(tester);
    });

    testWidgets('a collection\'s footer is the plain one', (tester) async {
      // Cancel and Add, end-aligned: nothing to decide about a page.
      await openAddSearch(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Collection'));
      await tester.pumpAndSettle();

      final cancel = tester.getRect(find.widgetWithText(TextButton, 'Cancel'));
      final add = tester.getRect(find.widgetWithText(FilledButton, 'Add'));
      final dialog = card(tester);

      expect(dialog.right - add.right, lessThan(48),
          reason: 'at the right, where the buttons always were');
      expect(cancel.left - dialog.left, greaterThan(150),
          reason: 'and nothing at the left');
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).actionsAlignment,
        isNull,
        reason: 'the end-aligned default, not the search footer\'s split',
      );
      await unmount(tester);
    });

    testWidgets('adding hands over what was chosen', (tester) async {
      final writes = await openAddSearch(tester);

      // Songs, so there is something to gather them under.
      await tester.tap(find.byType(DropdownMenu<HomeQueryType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Songs').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownMenu<HomeQueryGroup>));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Album'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude duplicates'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(SmartQueryField),
          matching: find.byType(TextField),
        ),
        'tag:hardcore',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      // The dialog reopens for the next one; leaving it is how the loop ends.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(writes.added, hasLength(1));
      final added = writes.added.single;
      expect(added['kind'], HomeItemKind.query);
      expect(added['query'], 'tag:hardcore');
      expect(added['queryType'], HomeQueryType.track);
      expect(added['queryGroup'], HomeQueryGroup.album);
      expect(added['queryExcludeDuplicates'], isTrue);
      await unmount(tester);
    });

    testWidgets('left alone, a new search groups nothing and keeps everything',
        (tester) async {
      final writes = await openAddSearch(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(SmartQueryField),
          matching: find.byType(TextField),
        ),
        'tag:hardcore',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(writes.added.single['queryGroup'], HomeQueryGroup.none);
      expect(writes.added.single['queryExcludeDuplicates'], isFalse);
      await unmount(tester);
    });

    testWidgets('an album picked from the library carries no search settings',
        (tester) async {
      // Even after the search tab had been touched: those settings belong to a
      // rule, and an album tile has none.
      final writes = await openAddSearch(tester);
      await tester.tap(find.text('Exclude duplicates'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Collection'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Box');
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(writes.added.single['kind'], HomeItemKind.collection);
      expect(writes.added.single['queryExcludeDuplicates'], isFalse);
      expect(writes.added.single['queryGroup'], HomeQueryGroup.none);
      await unmount(tester);
    });

    testWidgets('editing a search shows what it was, in the same footer',
        (tester) async {
      await open(tester, [
        sectionOf([collectionItem('Mixed', const [rule], id: 9)]),
      ]);
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();

      await rightClick(tester, 'Loud');
      await tester.tap(find.text('Edit the search'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Exclude duplicates'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue,
          reason: 'it was on when the rule was saved');
      expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);

      final check = tester.getRect(find.byType(ExcludeDuplicatesCheck));
      final cancel = tester.getRect(find.widgetWithText(TextButton, 'Cancel'));
      expect(check.right, lessThan(cancel.left));
      await unmount(tester);
    });

    testWidgets('saving an edit writes the grouping and the checkmark',
        (tester) async {
      final writes = _RecordingWrites(db);
      await open(
        tester,
        [
          sectionOf([collectionItem('Mixed', const [rule], id: 9)]),
        ],
        repository: writes,
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      await rightClick(tester, 'Loud');
      await tester.tap(find.text('Edit the search'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(DropdownMenu<HomeQueryGroup>));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude duplicates'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(writes.rewritten, hasLength(1));
      final saved = writes.rewritten.single;
      expect(saved['itemId'], 2);
      expect(saved['group'], HomeQueryGroup.releaseYear);
      expect(saved['excludeDuplicates'], isFalse, reason: 'it was turned off');
      await unmount(tester);
    });

    testWidgets('cancelling an edit writes nothing', (tester) async {
      final writes = _RecordingWrites(db);
      await open(
        tester,
        [
          sectionOf([collectionItem('Mixed', const [rule], id: 9)]),
        ],
        repository: writes,
      );
      await tester.tap(find.text('Mixed'));
      await tester.pumpAndSettle();
      await rightClick(tester, 'Loud');
      await tester.tap(find.text('Edit the search'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude duplicates'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(writes.rewritten, isEmpty);
      await unmount(tester);
    });
  });

  group('right-click Edit', () {
    const artistTile = HomeItemView(
      id: 2,
      kind: HomeItemKind.artist,
      title: 'A person',
      refId: 22,
    );
    const songTile = HomeItemView(
      id: 3,
      kind: HomeItemKind.track,
      title: 'A song',
      refId: 33,
    );
    const playlistTile = HomeItemView(
      id: 4,
      kind: HomeItemKind.playlist,
      title: 'A playlist',
      refId: 44,
    );
    const searchTile = HomeItemView(
      id: 5,
      kind: HomeItemKind.query,
      title: 'Untitled',
      query: 'tag:hardcore',
      queryType: HomeQueryType.track,
    );

    testWidgets('an album tile opens that album\'s editor', (tester) async {
      int? edited;
      await open(
        tester,
        [
          sectionOf([album('Antenna', id: 7)]),
        ],
        onEditAlbum: (id) => edited = id,
      );

      await rightClick(tester, 'Antenna');
      expect(find.text('Edit album'), findsOneWidget);
      await tester.tap(find.text('Edit album'));
      await tester.pumpAndSettle();

      expect(edited, 7);
    });

    testWidgets('an artist tile opens that artist\'s editor', (tester) async {
      int? edited;
      await open(
        tester,
        [
          sectionOf([artistTile]),
        ],
        onEditArtist: (id) => edited = id,
      );

      await rightClick(tester, 'A person');
      await tester.tap(find.text('Edit artist'));
      await tester.pumpAndSettle();

      expect(edited, 22);
    });

    testWidgets('a song tile opens that song\'s editor', (tester) async {
      int? edited;
      await open(
        tester,
        [
          sectionOf([songTile]),
        ],
        onEditTrack: (id) => edited = id,
      );

      await rightClick(tester, 'A song');
      await tester.tap(find.text('Edit track'));
      await tester.pumpAndSettle();

      expect(edited, 33);
    });

    testWidgets('a playlist is edited where it lives: on its own page',
        (tester) async {
      // There is no separate editor for a playlist -- it is edited in place --
      // so Edit takes it to the page that is the editor.
      int? opened;
      await open(
        tester,
        [
          sectionOf([playlistTile]),
        ],
        onOpenPlaylist: (id) => opened = id,
      );

      await rightClick(tester, 'A playlist');
      await tester.tap(find.text('Edit playlist'));
      await tester.pumpAndSettle();

      expect(opened, 44);
    });

    testWidgets('a search tile opens the dialog its rule was written in',
        (tester) async {
      await open(tester, [
        sectionOf([searchTile]),
      ]);

      await rightClick(tester, 'Songs where tag:hardcore');
      await tester.tap(find.text('Edit the search'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Edit the search'), findsOneWidget);
      expect(find.byType(QueryFields), findsOneWidget);

      // Taken down on purpose: the rule field reads suggestions from the live
      // database, and drift's cleanup timer would otherwise outlive the test.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('a search nobody named is called by its rule, not "Untitled"',
        (tester) async {
      // What a tile printed before: the stored placeholder, with the rule
      // that would have said something useful sitting unread beside it.
      await open(tester, [
        sectionOf([searchTile]),
      ]);

      expect(find.text('Untitled'), findsNothing);
      expect(find.text('Songs where tag:hardcore'), findsOneWidget);
    });

    testWidgets('a collection is not edited from here', (tester) async {
      await open(tester, [
        sectionOf([collectionItem('A box', const [], id: 9)]),
      ]);

      await rightClick(tester, 'A box');

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Change picture'), findsOneWidget);
      expect(find.text('Remove from home'), findsOneWidget);
      expect(find.textContaining('Edit'), findsNothing);
    });

    testWidgets('it sits right under Play, before everything else',
        (tester) async {
      await open(
        tester,
        [
          sectionOf([album('Antenna', id: 7)]),
        ],
        onEditAlbum: (_) {},
      );

      await rightClick(tester, 'Antenna');

      final play = tester.getTopLeft(find.text('Play')).dy;
      final edit = tester.getTopLeft(find.text('Edit album')).dy;
      final remove = tester.getTopLeft(find.text('Remove from home')).dy;
      expect(play, lessThan(edit));
      expect(edit, lessThan(remove));
    });

    testWidgets('a list row has it as well as a grid tile', (tester) async {
      int? edited;
      await open(
        tester,
        [
          sectionOf([album('Antenna', id: 7)], layout: HomeLayout.list),
        ],
        onEditAlbum: (id) => edited = id,
      );

      await rightClick(tester, 'Antenna');
      await tester.tap(find.text('Edit album'));
      await tester.pumpAndSettle();

      expect(edited, 7);
    });

    testWidgets('no editor handed down means no Edit offered, not a dead one',
        (tester) async {
      await open(tester, [
        sectionOf([album('Antenna', id: 7)]),
      ]);

      await rightClick(tester, 'Antenna');

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Edit album'), findsNothing);
    });

    testWidgets('a tile in a computed section can be edited, but not removed',
        (tester) async {
      // Nothing on the page to remove -- the section fills itself -- but the
      // song is a real song, and editing it is editing the library.
      int? edited;
      await open(
        tester,
        [
          HomeSectionView(
            id: 2,
            title: 'Recently played',
            layout: HomeLayout.grid,
            source: HomeSectionSource.recentlyPlayed,
            items: const [
              HomeItemView(
                id: -1,
                kind: HomeItemKind.track,
                title: 'Heard it',
                refId: 55,
              ),
            ],
          ),
        ],
        onEditTrack: (id) => edited = id,
      );

      await rightClick(tester, 'Heard it');
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Remove from home'), findsNothing);
      await tester.tap(find.text('Edit track'));
      await tester.pumpAndSettle();

      expect(edited, 55);
    });

    group('from inside a collection', () {
      testWidgets('a hand-picked tile edits, and the panel comes down first',
          (tester) async {
        // An editor is a page. Opened while the panel is still up it would
        // land underneath it, where nobody could see it.
        int? edited;
        await open(
          tester,
          [
            sectionOf([
              collectionItem('Box', [album('Antenna', id: 7)], id: 9),
            ]),
          ],
          onEditAlbum: (id) => edited = id,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        expect(find.byType(HomeOverlayCard), findsOneWidget);

        await rightClick(tester, 'Antenna');
        await tester.tap(find.text('Edit album'));
        await tester.pumpAndSettle();

        expect(edited, 7);
        expect(find.byType(HomeOverlayCard), findsNothing,
            reason: 'the panel closed so the editor can be seen');
      });

      testWidgets('what a search found has the menu too', (tester) async {
        final trackId = await db.into(db.tracks).insert(
              TracksCompanion.insert(title: 'Found by search', nameKey: 'found'),
            );
        final tagId = await db.into(db.tags).insert(
              TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'),
            );
        await db.into(db.trackTags).insert(
              TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
            );

        int? edited;
        await open(
          tester,
          [
            sectionOf([
              collectionItem(
                'Box',
                const [
                  HomeItemView(
                    id: 2,
                    kind: HomeItemKind.query,
                    title: 'Hardcore',
                    label: 'Hardcore',
                    query: 'tag:hardcore',
                    queryType: HomeQueryType.track,
                  ),
                ],
                id: 9,
              ),
            ]),
          ],
          onEditTrack: (id) => edited = id,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();

        await rightClick(tester, 'Found by search');
        expect(find.text('Play'), findsOneWidget);
        expect(find.text('Remove from home'), findsNothing,
            reason: 'nobody placed it; it goes when the rule does');
        await tester.tap(find.text('Edit track'));
        await tester.pumpAndSettle();

        expect(edited, trackId);
        expect(find.byType(HomeOverlayCard), findsNothing);
      });

      testWidgets('closing every panel is one call, however many are stacked',
          (tester) async {
        // The helper alone: two panels deep, and a single close takes both.
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showGeneralDialog<void>(
                  context: context,
                  routeSettings:
                      const RouteSettings(name: homeOverlayRouteName),
                  pageBuilder: (context, _, _) => Center(
                    child: TextButton(
                      onPressed: () => showGeneralDialog<void>(
                        context: context,
                        routeSettings:
                            const RouteSettings(name: homeOverlayRouteName),
                        pageBuilder: (context, _, _) => Center(
                          child: TextButton(
                            onPressed: () => closeHomeOverlays(context),
                            child: const Text('Close them all'),
                          ),
                        ),
                      ),
                      child: const Text('Second'),
                    ),
                  ),
                ),
                child: const Text('First'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('First'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Second'));
        await tester.pumpAndSettle();
        expect(find.text('Close them all'), findsOneWidget);

        await tester.tap(find.text('Close them all'));
        await tester.pumpAndSettle();

        expect(find.text('Second'), findsNothing);
        expect(find.text('Close them all'), findsNothing);
        expect(find.text('First'), findsOneWidget, reason: 'the page stays');
      });
    });
  });

  group('a song\'s play button', () {
    Finder tileOf(String title) =>
        find.ancestor(of: find.text(title), matching: find.byType(HomeTile));

    testWidgets('is in the middle of its cover, not the corner',
        (tester) async {
      await open(tester, [
        sectionOf([
          const HomeItemView(
            id: 1,
            kind: HomeItemKind.track,
            title: 'A song',
            refId: 1,
          ),
        ]),
      ]);

      final cover = tester.getRect(
        find.descendant(of: tileOf('A song'), matching: find.byType(HomeArtwork)),
      );
      final play = tester.getCenter(
        find.descendant(of: tileOf('A song'), matching: find.byTooltip('Play A song')),
      );

      expect(play.dx, closeTo(cover.center.dx, 1));
      expect(play.dy, closeTo(cover.center.dy, 1));
    });

    testWidgets('and everything else keeps it in the corner', (tester) async {
      await open(tester, [
        sectionOf([album('An album', id: 2)]),
      ]);

      final cover = tester.getRect(
        find.descendant(of: tileOf('An album'), matching: find.byType(HomeArtwork)),
      );
      final play = tester.getCenter(
        find.descendant(
          of: tileOf('An album'),
          matching: find.byTooltip('Play An album'),
        ),
      );

      expect(play.dx, greaterThan(cover.center.dx + 20));
      expect(play.dy, greaterThan(cover.center.dy + 20));
    });

    testWidgets('the middle one is the bigger button', (tester) async {
      // Room for a button that is meant to be pressed, where the corner one is
      // a quiet extra on a tile whose main action is something else.
      await open(tester, [
        sectionOf([
          const HomeItemView(
            id: 1,
            kind: HomeItemKind.track,
            title: 'A song',
            refId: 1,
          ),
          album('An album', id: 2),
        ]),
      ]);

      final song = tester.getSize(find.byTooltip('Play A song'));
      final record = tester.getSize(find.byTooltip('Play An album'));

      expect(song.width, greaterThan(record.width));
    });

    testWidgets('is still there at rest, only unseen', (tester) async {
      // Opacity, never absence: a button added and removed on hover rewrites
      // its semantics node, which is what floods the Windows accessibility
      // bridge -- and it keeps the song playable without a mouse.
      await open(tester, [
        sectionOf([
          const HomeItemView(
            id: 1,
            kind: HomeItemKind.track,
            title: 'A song',
            refId: 1,
          ),
        ]),
      ]);

      final play = find.byTooltip('Play A song');
      expect(play, findsOneWidget);
      expect(opacityOf(tester, play), 0);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('A song')));
      await tester.pumpAndSettle();

      expect(opacityOf(tester, play), 1);
    });
  });

  group('a new section\'s contents', () {
    Future<void> openDialog(WidgetTester tester) async {
      await open(tester, const []);
      await tester.tap(find.text('New section'));
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String label) async {
      await tester.tap(find.byType(DropdownMenu<HomeSectionSource>));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, label));
      await tester.pumpAndSettle();
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      // Zero does not work: drift's cleanup timer needs a tick to fire.
      await tester.pump(const Duration(milliseconds: 1));
    }

    testWidgets('are chosen from a menu with every source in it', (tester) async {
      await openDialog(tester);
      await tester.tap(find.byType(DropdownMenu<HomeSectionSource>));
      await tester.pumpAndSettle();

      for (final source in HomeSectionSource.values) {
        expect(find.widgetWithText(MenuItemButton, source.label), findsOneWidget,
            reason: source.name);
      }
      expect(find.byType(SwitchListTile), findsNothing,
          reason: 'a switch cannot say which of four');
      await unmount(tester);
    });

    testWidgets('by hand is what it starts on, with nothing to count',
        (tester) async {
      await openDialog(tester);

      expect(find.text('Holds what you put in it.'), findsOneWidget);
      expect(find.text('Show up to'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a computed source says it keeps itself up to date, and how many',
        (tester) async {
      await openDialog(tester);
      await choose(tester, 'Favourite songs');

      expect(find.textContaining('Keeps itself up to date'), findsOneWidget);
      expect(find.text('Show up to'), findsWidgets);
      await unmount(tester);
    });

    testWidgets('creating one fills it from favourites, at the length chosen',
        (tester) async {
      await openDialog(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Loved');
      await choose(tester, 'Favourite albums');
      await tester.tap(find.byType(DropdownMenu<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, '50 items'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      final row = await db
          .customSelect(
            "SELECT source, item_limit FROM home_sections "
            "WHERE title = 'Loved'",
          )
          .getSingle();
      expect(row.read<String>('source'), 'favouriteAlbums');
      expect(row.read<int>('item_limit'), 50);
      await unmount(tester);
    });

    testWidgets('recent listening is still there, and is still the default length',
        (tester) async {
      await openDialog(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Lately');
      await choose(tester, 'Recently played');

      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      final row = await db
          .customSelect(
            "SELECT source, item_limit FROM home_sections "
            "WHERE title = 'Lately'",
          )
          .getSingle();
      expect(row.read<String>('source'), 'recentlyPlayed');
      expect(row.read<int>('item_limit'), HomeSectionView.defaultLimit);
      await unmount(tester);
    });

    testWidgets('one chosen by hand is made as it always was', (tester) async {
      await openDialog(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Mine');

      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      final row = await db
          .customSelect(
            "SELECT source, item_limit FROM home_sections "
            "WHERE title = 'Mine'",
          )
          .getSingle();
      expect(row.read<String>('source'), 'curated');
      await unmount(tester);
    });

    testWidgets('choosing a computed source and back again forgets the count',
        (tester) async {
      await openDialog(tester);
      await choose(tester, 'Favourite songs');
      expect(find.text('Show up to'), findsWidgets);

      await choose(tester, 'Chosen by hand');

      expect(find.text('Show up to'), findsNothing);
      await unmount(tester);
    });
  });

  group('a section filled from favourites', () {
    HomeSectionView loved(
      HomeSectionSource source, {
      List<HomeItemView> items = const [],
    }) =>
        HomeSectionView(
          id: 3,
          title: 'Loved',
          layout: HomeLayout.grid,
          source: source,
          items: items,
        );

    // One test per source rather than a loop inside one: the page keeps the
    // list it was first given, so a second `open` in the same test would still
    // be showing the first section.
    for (final (source, kind) in [
      (HomeSectionSource.favouriteTracks, 'songs'),
      (HomeSectionSource.favouriteAlbums, 'albums'),
      (HomeSectionSource.favouriteArtists, 'artists'),
    ]) {
      testWidgets('says what to do when no favourite $kind have a heart yet',
          (tester) async {
        await open(tester, [loved(source)]);

        expect(
          find.text(
            'No favourite $kind yet. Give one a heart and it shows up here.',
          ),
          findsOneWidget,
        );
      });
    }

    /// What the section generates: negative ids, real albums behind them.
    HomeItemView favourite(String title, int n) => HomeItemView(
          id: -n,
          kind: HomeItemKind.album,
          title: title,
          refId: 60 + n,
        );

    testWidgets('offers no plus: there is nothing to put in it', (tester) async {
      await open(tester, [
        loved(
          HomeSectionSource.favouriteAlbums,
          items: [favourite('An album', 1)],
        ),
      ]);

      expect(find.byTooltip('Add items to "Loved"'), findsNothing);
    });

    testWidgets('shows what it is filled with, as ordinary tiles', (tester) async {
      await open(tester, [
        loved(
          HomeSectionSource.favouriteAlbums,
          items: [
            favourite('First favourite', 1),
            favourite('Second favourite', 2),
          ],
        ),
      ]);

      expect(find.text('First favourite'), findsOneWidget);
      expect(find.text('Second favourite'), findsOneWidget);
    });

    testWidgets('its tiles can be edited from a right-click', (tester) async {
      int? edited;
      await open(
        tester,
        [
          loved(
            HomeSectionSource.favouriteAlbums,
            items: [favourite('A favourite', 1)],
          ),
        ],
        onEditAlbum: (id) => edited = id,
      );

      await rightClick(tester, 'A favourite');
      expect(find.text('Remove from home'), findsNothing);
      await tester.tap(find.text('Edit album'));
      await tester.pumpAndSettle();

      expect(edited, 61, reason: 'the real album, not the tile\'s own number');
    });
  });

  group('a search gathered under headings', () {
    /// Three songs on two albums, all tagged, so the rule finds them. With a
    /// [cover], the first album has a picture and the second has none.
    Future<void> seedSongs({bool cover = false}) async {
      final first = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'First Light', nameKey: 'first light'),
          );
      if (cover) {
        final imageId = await db.into(db.images).insert(
              ImagesCompanion.insert(
                sha256: 'abc',
                storedPath: 'ab/abc.jpg',
                mimeType: 'image/jpeg',
                byteSize: 10,
                kind: ImageKind.userProvided,
              ),
            );
        await (db.update(db.albums)..where((a) => a.id.equals(first)))
            .write(AlbumsCompanion(imageId: Value(imageId)));
      }
      final second = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Second Wind', nameKey: 'second wind'),
          );
      final tagId = await db.into(db.tags).insert(
            TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'),
          );
      for (final (title, albumId) in [
        ('Alpha', first),
        ('Bravo', second),
        ('Charlie', first),
      ]) {
        final id = await db.into(db.tracks).insert(
              TracksCompanion.insert(
                title: title,
                nameKey: title.toLowerCase(),
                albumId: Value(albumId),
              ),
            );
        await db.into(db.trackTags).insert(
              TrackTagsCompanion.insert(trackId: id, tagId: tagId),
            );
      }
    }

    /// The search under test. Named by default; unnamed, its heading says what
    /// the rule is instead.
    HomeItemView grouped({
      HomeQueryGroup group = HomeQueryGroup.album,
      bool exclude = false,
      bool named = true,
    }) =>
        HomeItemView(
          id: 2,
          kind: HomeItemKind.query,
          title: named ? 'Loud' : 'Untitled',
          label: named ? 'Loud' : null,
          query: 'tag:hardcore',
          queryType: HomeQueryType.track,
          querySort: HomeQuerySort.name,
          queryGroup: group,
          queryExcludeDuplicates: exclude,
        );

    Future<void> openBox(WidgetTester tester, HomeItemView search,
        [List<HomeItemView> beside = const []]) async {
      await open(tester, [
        sectionOf([collectionItem('Box', [...beside, search], id: 9)]),
      ]);
      await tester.tap(find.text('Box'));
      await tester.pumpAndSettle();
    }

    testWidgets('one tile per album, with a count, and no song until one is '
        'opened', (tester) async {
      await seedSongs();
      await openBox(tester, grouped());

      expect(find.text('First Light'), findsOneWidget);
      expect(find.text('Second Wind'), findsOneWidget);
      expect(find.text('2 songs'), findsOneWidget);
      expect(find.text('1 song'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing,
          reason: 'the songs are inside the tiles');
    });

    testWidgets('a group opens like a collection, into its own songs in order',
        (tester) async {
      await seedSongs();
      await openBox(tester, grouped());

      await tester.tap(find.text('First Light'));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Charlie'), findsOneWidget);
      expect(find.text('Bravo'), findsNothing,
          reason: 'that one is on the other album');
      expect(
        tester.getTopLeft(find.text('Alpha')).dx,
        lessThan(tester.getTopLeft(find.text('Charlie')).dx),
        reason: 'the same row, in the order the search gave them',
      );
      expect(find.text('Play all'), findsNWidgets(2),
          reason: 'the box underneath, and the group on top of it');
      expect(tester.takeException(), isNull);
    });

    testWidgets('an album\'s tile wears that album\'s cover', (tester) async {
      await seedSongs(cover: true);
      await openBox(tester, grouped());

      expect(
        find.byWidgetPredicate(
          (w) => w is Artwork && w.storedPath == 'ab/abc.jpg',
        ),
        findsOneWidget,
        reason: 'the one that has a picture; the other falls back to the '
            'collection mark',
      );
    });

    testWidgets('a year has no cover of its own, only the songs it holds',
        (tester) async {
      await seedSongs();
      await openBox(tester, grouped(group: HomeQueryGroup.releaseYear));

      expect(find.text('Unknown year'), findsOneWidget);
      expect(find.text('3 songs'), findsOneWidget);

      await tester.tap(find.text('Unknown year'));
      await tester.pumpAndSettle();

      for (final song in ['Alpha', 'Bravo', 'Charlie']) {
        expect(find.text(song), findsOneWidget);
      }
    });

    testWidgets('a group has nothing to add to and no picture to change',
        (tester) async {
      await seedSongs();
      await openBox(tester, grouped());
      await tester.tap(find.text('First Light'));
      await tester.pumpAndSettle();

      // The box underneath still has both, so look only at the card on top.
      final top = find.byType(HomeOverlayCard).last;
      expect(find.descendant(of: top, matching: find.text('Add items')),
          findsNothing);
      expect(find.descendant(of: top, matching: find.byTooltip('Change picture')),
          findsNothing);
      expect(find.descendant(of: top, matching: find.text('Play all')),
          findsOneWidget);
    });

    testWidgets('a group\'s menu offers to play it, and nothing that would '
        'change it', (tester) async {
      // There is no row behind it to repicture or to remove: somebody asked a
      // question and this is part of the answer.
      await seedSongs();
      await openBox(tester, grouped());

      await rightClick(tester, 'First Light');

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Change picture'), findsNothing);
      expect(find.text('Remove from home'), findsNothing);
    });

    testWidgets('a search that does not group is one plain grid, as before',
        (tester) async {
      await seedSongs();
      await openBox(tester, grouped(group: HomeQueryGroup.none));

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('First Light'), findsNothing);
    });

    testWidgets('a grouped search says so in its heading', (tester) async {
      await seedSongs();
      await openBox(tester, grouped(named: false));

      expect(find.text('Songs where tag:hardcore, by name, grouped by album'),
          findsOneWidget);
    });

    testWidgets('and one that leaves out duplicates says that too',
        (tester) async {
      await seedSongs();
      await openBox(
        tester,
        grouped(group: HomeQueryGroup.none, exclude: true, named: false),
      );

      expect(find.text('Songs where tag:hardcore, by name, without duplicates'),
          findsOneWidget);
    });
  });

  group('a search that leaves out duplicates', () {
    Future<int> seedTrack() async {
      final trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Found by search', nameKey: 'found'),
          );
      final tagId = await db.into(db.tags).insert(
            TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'),
          );
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
          );
      return trackId;
    }

    HomeItemView rule({required bool exclude}) => HomeItemView(
          id: 4,
          kind: HomeItemKind.query,
          title: 'Hardcore',
          label: 'Hardcore',
          query: 'tag:hardcore',
          queryType: HomeQueryType.track,
          queryExcludeDuplicates: exclude,
        );

    testWidgets('shows a song once when it is also placed beside the rule',
        (tester) async {
      final trackId = await seedTrack();
      await open(tester, [
        sectionOf([
          collectionItem(
            'Box',
            [
              HomeItemView(
                id: 3,
                kind: HomeItemKind.track,
                title: 'Found by search',
                refId: trackId,
              ),
              rule(exclude: true),
            ],
            id: 9,
          ),
        ]),
      ]);
      await tester.tap(find.text('Box'));
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsOneWidget,
          reason: 'the one placed by hand; the rule left its copy out');
    });

    testWidgets('and shows it twice when the rule was not asked to', (tester) async {
      final trackId = await seedTrack();
      await open(tester, [
        sectionOf([
          collectionItem(
            'Box',
            [
              HomeItemView(
                id: 3,
                kind: HomeItemKind.track,
                title: 'Found by search',
                refId: trackId,
              ),
              rule(exclude: false),
            ],
            id: 9,
          ),
        ]),
      ]);
      await tester.tap(find.text('Box'));
      await tester.pumpAndSettle();

      expect(find.text('Found by search'), findsNWidgets(2),
          reason: 'the control: nothing is left out unless it was asked');
    });

    testWidgets('says there is nothing left when everything was already there',
        (tester) async {
      final trackId = await seedTrack();
      await open(tester, [
        sectionOf([
          collectionItem(
            'Box',
            [
              HomeItemView(
                id: 3,
                kind: HomeItemKind.track,
                title: 'Found by search',
                refId: trackId,
              ),
              rule(exclude: true),
            ],
            id: 9,
          ),
        ]),
      ]);
      await tester.tap(find.text('Box'));
      await tester.pumpAndSettle();

      expect(find.text('Nothing matches it right now.'), findsOneWidget);
    });
  });

  group('a search as a tile', () {
    /// Songs the rule `tag:hardcore` finds, by title.
    Future<void> seedTagged(List<String> titles) async {
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      for (final title in titles) {
        final id = await db.into(db.tracks).insert(
              TracksCompanion.insert(title: title, nameKey: title.toLowerCase()),
            );
        await db.into(db.trackTags).insert(
              TrackTagsCompanion.insert(trackId: id, tagId: tagId),
            );
      }
    }

    HomeItemView tileSearch({
      int id = 4,
      String? label = 'Loud',
      bool asTile = true,
      HomeQueryGroup group = HomeQueryGroup.none,
      HomeQueryType type = HomeQueryType.track,
    }) =>
        HomeItemView(
          id: id,
          kind: HomeItemKind.query,
          title: label ?? 'Untitled',
          label: label,
          query: 'tag:hardcore',
          queryType: type,
          querySort: HomeQuerySort.name,
          queryGroup: group,
          queryAsTile: asTile,
          artworkMode: HomeArtworkMode.single,
        );

    testWidgets('at the top of a section it opens into what it finds',
        (tester) async {
      await seedTagged(['Alpha', 'Bravo']);
      await open(tester, [
        sectionOf([tileSearch()]),
      ]);

      expect(find.text('Loud'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing,
          reason: 'what it finds is not listed on the page');

      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('Play all'), findsOneWidget);
      expect(find.text('Edit the search'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('and says what it looks for, and how much it found',
        (tester) async {
      await seedTagged(['Alpha', 'Bravo']);
      await open(tester, [
        sectionOf([tileSearch()]),
      ]);
      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();

      expect(find.text('Songs where tag:hardcore, by name · 2 songs'),
          findsOneWidget);
    });

    testWidgets('one nobody named is called by its rule, with only the count '
        'beneath', (tester) async {
      await seedTagged(['Alpha']);
      await open(tester, [
        sectionOf([tileSearch(label: null)]),
      ]);
      // On the tile, and then in the panel's header.
      expect(find.text('Songs where tag:hardcore, by name'), findsOneWidget);
      await tester.tap(find.text('Songs where tag:hardcore, by name'));
      await tester.pumpAndSettle();

      expect(find.text('Songs where tag:hardcore, by name'), findsNWidgets(2));
      expect(find.text('1 song'), findsOneWidget);
    });

    testWidgets('one that finds nothing says so', (tester) async {
      await open(tester, [
        sectionOf([tileSearch()]),
      ]);
      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();

      expect(find.text('Nothing matches it right now.'), findsOneWidget);
      expect(find.textContaining('0 songs'), findsOneWidget);
    });

    testWidgets('its tile says it opens, as a collection\'s does',
        (tester) async {
      await open(tester, [
        sectionOf([tileSearch(), collectionItem('Box', const [], id: 9)]),
      ]);

      expect(find.byIcon(Icons.unfold_more), findsNWidgets(2));
    });

    testWidgets('a list row opens it too', (tester) async {
      await seedTagged(['Alpha']);
      await open(tester, [
        sectionOf([tileSearch()], layout: HomeLayout.list),
      ]);

      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('closing it leaves the page as it was', (tester) async {
      await seedTagged(['Alpha']);
      await open(tester, [
        sectionOf([tileSearch()]),
      ]);
      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Loud'), findsOneWidget);
    });

    testWidgets('a grouped one opens into its groups, and a group opens again',
        (tester) async {
      final first = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'First Light', nameKey: 'first light'),
          );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      final song = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Alpha',
              nameKey: 'alpha',
              albumId: Value(first),
            ),
          );
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: song, tagId: tagId),
          );
      await open(tester, [
        sectionOf([tileSearch(group: HomeQueryGroup.album)]),
      ]);

      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();
      expect(find.text('First Light'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing, reason: 'inside the group');

      await tester.tap(find.text('First Light'));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.byType(HomeOverlayCard), findsNWidgets(2),
          reason: 'the group, on top of the search');
    });

    testWidgets('an album it found opens on top of its panel, which stays '
        'open', (tester) async {
      final albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Found Album', nameKey: 'found album'),
          );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: 'hardcore', nameKey: 'hardcore'));
      final songId = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Alpha',
              nameKey: 'alpha',
              albumId: Value(albumId),
            ),
          );
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: songId, tagId: tagId),
          );
      var openedInPage = 0;
      await open(
        tester,
        [
          sectionOf([tileSearch(type: HomeQueryType.album)]),
        ],
        onOpenAlbum: (_) => openedInPage++,
      );
      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Found Album'));
      await tester.pumpAndSettle();

      expect(openedInPage, 0, reason: 'not pushed into the page behind');
      expect(find.byType(AlbumDetailView), findsOneWidget);
      expect(find.byType(HomeOverlayCard), findsNWidgets(2),
          reason: 'the search\'s panel is still underneath it');

      // A detail view watches live queries: end by unmounting on purpose.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('a song it found is edited with the panel taken down first',
        (tester) async {
      await seedTagged(['Alpha']);
      final songId = (await db.select(db.tracks).getSingle()).id;
      int? edited;
      await open(
        tester,
        [
          sectionOf([tileSearch()]),
        ],
        onEditTrack: (id) => edited = id,
      );
      await tester.tap(find.text('Loud'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeOverlayCard), findsOneWidget);

      await rightClick(tester, 'Alpha');
      await tester.tap(find.text('Edit track'));
      await tester.pumpAndSettle();

      expect(edited, songId);
      expect(find.byType(HomeOverlayCard), findsNothing,
          reason: 'an editor is a page; it would open under the panel');
    });

    testWidgets('its menu offers play, edit, a picture and removal -- and no '
        'choice of section, there being nowhere on the page to list it',
        (tester) async {
      await open(tester, [
        sectionOf([tileSearch()]),
      ]);

      await rightClick(tester, 'Loud');

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Edit the search'), findsOneWidget);
      expect(find.text('Change picture'), findsOneWidget);
      expect(find.text('Remove from home'), findsOneWidget);
      expect(find.text('Show as a section'), findsNothing);
      expect(find.text('Show as a tile'), findsNothing);
    });

    testWidgets('it can be given a picture, chosen from what it finds',
        (tester) async {
      await seedTagged(['Alpha']);
      await open(tester, [
        sectionOf([tileSearch()]),
      ]);
      await rightClick(tester, 'Loud');
      await tester.tap(find.text('Change picture'));
      await tester.pumpAndSettle();

      expect(find.text('Picture for "Loud"'), findsOneWidget);
      // One whole image, because a search has nothing to quarter.
      expect(find.textContaining('a plain search mark'), findsOneWidget);
    });

    group('a collection around nothing but one', () {
      testWidgets('can be turned into that search\'s tile', (tester) async {
        final home = _RecordingHome(db, null, null, null, null);
        await open(
          tester,
          [
            sectionOf([
              collectionItem('The Shimmering Voyage', [tileSearch(id: 2)], id: 9),
            ]),
          ],
          repository: home,
        );

        await rightClick(tester, 'The Shimmering Voyage');
        await tester.tap(find.text('Turn into a search tile'));
        await tester.pumpAndSettle();

        expect(home.unwrapped, [9]);
      });

      testWidgets('is not offered one that holds anything else, or nothing',
          (tester) async {
        await open(tester, [
          sectionOf([
            collectionItem('Mixed', [tileSearch(id: 2), album('A', id: 1)], id: 9),
            collectionItem('Empty', const [], id: 10),
            collectionItem('Albums', [album('B', id: 3)], id: 11),
          ]),
        ]);

        for (final title in ['Mixed', 'Empty', 'Albums']) {
          await rightClick(tester, title);
          expect(find.text('Turn into a search tile'), findsNothing,
              reason: title);
          await tester.tapAt(const Offset(5, 5));
          await tester.pumpAndSettle();
        }
      });
    });

    group('inside a collection', () {
      Future<_RecordingHome> openBox(
        WidgetTester tester,
        List<HomeItemView> inside,
      ) async {
        final home = _RecordingHome(db, null, null, null, null);
        await open(
          tester,
          [
            sectionOf([collectionItem('Box', inside, id: 9)]),
          ],
          repository: home,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        return home;
      }

      /// Picks [from] up and holds it where [to] says, after a first nudge so
      /// the targets that only exist while something is in flight are built.
      Future<TestGesture> hold(
        WidgetTester tester,
        Finder from,
        Offset Function() to, {
        int delay = 400,
      }) async {
        final start = tester.getCenter(from);
        final gesture = await tester.startGesture(start);
        await tester.pump(Duration(milliseconds: delay));
        await gesture.moveTo(start + const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 100));
        await gesture.moveTo(to());
        await tester.pump(const Duration(milliseconds: 100));
        await gesture.moveTo(to());
        await tester.pump(const Duration(milliseconds: 100));
        return gesture;
      }

      testWidgets('sits among the tiles, while a block takes a line of its own',
          (tester) async {
        await seedTagged(['Alpha']);
        await openBox(tester, [
          album('Hand-picked A', id: 1),
          tileSearch(id: 2),
          album('Hand-picked B', id: 3),
        ]);

        final a = tester.getTopLeft(find.text('Hand-picked A')).dy;
        final rule = tester.getTopLeft(find.text('Loud')).dy;
        final b = tester.getTopLeft(find.text('Hand-picked B')).dy;

        expect(rule, a, reason: 'the same row as the tiles either side');
        expect(b, a);
        expect(find.text('Alpha'), findsNothing,
            reason: 'a tile does not list what it finds in place');
      });

      testWidgets('opens on top of the collection, into what it finds',
          (tester) async {
        await seedTagged(['Alpha']);
        await openBox(tester, [tileSearch(id: 2)]);

        await tester.tap(find.text('Loud'));
        await tester.pumpAndSettle();

        expect(find.text('Alpha'), findsOneWidget);
        expect(find.byType(HomeOverlayCard), findsNWidgets(2));
        expect(find.text('Play all'), findsNWidgets(2));
      });

      testWidgets('is draggable like any other tile', (tester) async {
        await openBox(tester, [tileSearch(id: 2)]);

        expect(
          find.ancestor(
            of: find.text('Loud'),
            matching: find.byType(HomeDraggable),
          ),
          findsOneWidget,
        );
      });

      testWidgets('offers to become a section again', (tester) async {
        final home = await openBox(tester, [tileSearch(id: 2)]);

        await rightClick(tester, 'Loud');
        await tester.tap(find.text('Show as a section'));
        await tester.pumpAndSettle();

        expect(home.turned, [(id: 2, asTile: false)]);
      });

      testWidgets('a block offers to become a tile', (tester) async {
        final home = await openBox(tester, [tileSearch(id: 2, asTile: false)]);

        await rightClick(tester, 'Loud');
        expect(find.text('Show as a section'), findsNothing,
            reason: 'it already is one');
        await tester.tap(find.text('Show as a tile'));
        await tester.pumpAndSettle();

        expect(home.turned, [(id: 2, asTile: true)]);
      });

      testWidgets('a block dropped at the end of a run of tiles becomes one',
          (tester) async {
        final home = await openBox(tester, [
          tileSearch(id: 2, asTile: false),
          album('First', id: 1),
          album('Second', id: 3),
        ]);

        final slot = find.descendant(
          of: find.ancestor(
            of: find.text('First'),
            matching: find.byType(GridView),
          ),
          matching: find.byType(HomeDropEnd),
        );
        final gesture = await hold(
          tester,
          find.text('Loud'),
          () => tester.getCenter(slot),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(home.asTiles, [true]);
      });

      testWidgets('a block dropped before a tile becomes one too',
          (tester) async {
        final home = await openBox(tester, [
          tileSearch(id: 2, asTile: false),
          album('First', id: 1),
        ]);

        final gesture = await hold(
          tester,
          find.text('Loud'),
          () => tester.getTopLeft(find.text('First')) + const Offset(6, -40),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(home.asTiles, [true]);
      });

      testWidgets('a tile dropped on the line after everything becomes a '
          'section', (tester) async {
        final home = await openBox(tester, [
          tileSearch(id: 2),
          album('First', id: 1),
        ]);

        final strip = find.byWidgetPredicate(
          (w) => w is HomeDropEnd && w.axis == Axis.vertical,
        );
        final gesture = await hold(
          tester,
          find.text('Loud'),
          () => tester.getCenter(strip),
          delay: 200,
        );
        expect(strip, findsOneWidget, reason: 'the line offered while dragging');
        await gesture.up();
        await tester.pumpAndSettle();

        expect(home.asTiles, [false]);
      });

      testWidgets('a block dropped on the line before another block stays '
          'a block', (tester) async {
        final home = await openBox(tester, [
          tileSearch(id: 2, label: 'Loud', asTile: false),
          tileSearch(id: 3, label: 'Quiet', asTile: false),
        ]);

        // The insertion bar above the first block's heading: a thin target,
        // so find it by being thin and sitting just above that heading.
        Offset bar() {
          final heading = tester.getTopLeft(find.text('Loud')).dy;
          final bars = find.byWidgetPredicate((w) => w is DragTarget<HomeDrag>);
          for (var i = 0; i < bars.evaluate().length; i++) {
            final rect = tester.getRect(bars.at(i));
            if (rect.height < 12 && rect.bottom <= heading) return rect.center;
          }
          fail('no insertion bar above the first block');
        }

        final gesture = await hold(tester, find.text('Quiet'), bar);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(home.asTiles, [false]);
      });

      testWidgets('dropped onto a collection it goes in as whatever it was',
          (tester) async {
        final moves = <({int id, int? before, int? parent})>[];
        final home = _RecordingHome(
          db,
          (id, before, parent) =>
              moves.add((id: id, before: before, parent: parent)),
          null,
          null,
          null,
        );
        await open(
          tester,
          [
            sectionOf([
              collectionItem(
                'Box',
                [
                  tileSearch(id: 2, asTile: false),
                  collectionItem('Inner', const [], id: 91),
                ],
                id: 9,
              ),
            ]),
          ],
          repository: home,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();

        final inner = find.ancestor(
          of: find.text('Inner'),
          matching: find.byType(HomeDraggable),
        );
        final gesture = await hold(
          tester,
          find.text('Loud'),
          () => tester.getCenter(inner),
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(moves.single.parent, 91);
        expect(home.asTiles, [null], reason: 'no opinion about how it shows');
      });
    });

    group('adding one to a collection', () {
      Future<void> unmount(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      }

      Future<_RecordingWrites> openAddDialog(WidgetTester tester) async {
        final writes = _RecordingWrites(db);
        await open(
          tester,
          [
            sectionOf([collectionItem('Box', const [], id: 9)]),
          ],
          repository: writes,
        );
        await tester.tap(find.text('Box'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add items'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, 'Search'));
        await tester.pumpAndSettle();
        return writes;
      }

      Future<void> enterRule(WidgetTester tester) async {
        await tester.enterText(
          find.descendant(
            of: find.byType(SmartQueryField),
            matching: find.byType(TextField),
          ),
          'tag:hardcore',
        );
        await tester.pumpAndSettle();
      }

      testWidgets('offers to make it a tile, unchecked to begin with',
          (tester) async {
        await openAddDialog(tester);

        expect(find.byType(ShowAsTileCheck), findsOneWidget);
        expect(find.text('Show as a tile'), findsOneWidget);
        expect(find.byType(ExcludeDuplicatesCheck), findsOneWidget,
            reason: 'beside the other, not instead of it');
        expect(
          tester.widget<Checkbox>(find.descendant(
            of: find.byType(ShowAsTileCheck),
            matching: find.byType(Checkbox),
          )).value,
          isFalse,
        );
        await unmount(tester);
      });

      testWidgets('which the page\'s own dialog does not, a search there being '
          'a tile whatever is said', (tester) async {
        final writes = _RecordingWrites(db);
        await open(
          tester,
          [
            sectionOf([album('One')]),
          ],
          repository: writes,
        );
        await tester.tap(find.byTooltip('Add items to "Mine"'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, 'Search'));
        await tester.pumpAndSettle();

        expect(find.byType(ShowAsTileCheck), findsNothing);
        expect(find.byType(ExcludeDuplicatesCheck), findsOneWidget);
        await unmount(tester);
      });

      testWidgets('what was chosen is handed over', (tester) async {
        final writes = await openAddDialog(tester);
        await enterRule(tester);
        await tester.tap(find.text('Show as a tile'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Add'));
        await tester.pumpAndSettle();
        // The dialog reopens for the next one; leaving it ends the loop.
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        expect(writes.added.single['queryAsTile'], isTrue);
        expect(writes.added.single['parentId'], 9);
        await unmount(tester);
      });

      testWidgets('left alone, it is a section as before', (tester) async {
        final writes = await openAddDialog(tester);
        await enterRule(tester);

        await tester.tap(find.widgetWithText(FilledButton, 'Add'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();

        expect(writes.added.single['queryAsTile'], isFalse);
        await unmount(tester);
      });
    });
  });

  testWidgets('a collection can be filled from inside it', (tester) async {
    // The add dialog has always said to open a group and use "Add items"
    // inside; until drag-and-drop went in, that button did not exist.
    await open(tester, [
      sectionOf([collectionItem('Box', const [], id: 9)]),
    ]);

    await tester.tap(find.text('Box'));
    await tester.pumpAndSettle();

    expect(find.text('Add items'), findsOneWidget);
  });

  testWidgets('an empty section says what to do about it', (tester) async {
    await open(tester, [sectionOf(const [])]);

    expect(find.textContaining('Use the + beside the title'), findsOneWidget);
  });

  // Last in the file: see loadPhoneFonts.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);

    testWidgets('an open collection fits, with icons for its buttons',
        (tester) async {
      usePhoneScreen(tester, smallPhoneSize);
      await open(
        tester,
        [
          sectionOf([
            collectionItem('Soundtracks', [album('Rain World', id: 2)]),
          ]),
        ],
        size: smallPhoneSize,
      );
      await tester.tap(find.text('Soundtracks'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Rain World'), findsOneWidget);
      expect(find.byTooltip('Play all'), findsOneWidget);
    });
  });
}

/// A [HomeRepository] that reports what a dialog asked it to write, instead of
/// writing it.
///
/// The page in these tests is a fixed list, so a real write would land in a
/// database nothing reads back. What is being checked is what the dialog
/// *meant* -- which fields it handed over -- and that is exactly what this
/// keeps.
class _RecordingWrites extends HomeRepository {
  _RecordingWrites(super.db);

  final added = <Map<String, Object?>>[];
  final rewritten = <Map<String, Object?>>[];
  final removed = <int>[];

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
    added.add({
      'kind': kind,
      'parentId': parentId,
      'refId': refId,
      'label': label,
      'query': query,
      'queryType': queryType,
      'querySort': querySort,
      'queryInverted': queryInverted,
      'queryGroup': queryGroup,
      'queryExcludeDuplicates': queryExcludeDuplicates,
      'queryAsTile': queryAsTile,
    });
    return 1000 + added.length;
  }

  @override
  Future<void> setItemQuery(
    int itemId,
    String query, {
    HomeQueryType? type,
    HomeQuerySort? sort,
    bool? inverted,
    HomeQueryGroup? group,
    bool? excludeDuplicates,
  }) async {
    rewritten.add({
      'itemId': itemId,
      'query': query,
      'type': type,
      'sort': sort,
      'inverted': inverted,
      'group': group,
      'excludeDuplicates': excludeDuplicates,
    });
  }

  @override
  Future<void> renameItem(int itemId, String? label) async {}

  @override
  Future<void> removeItem(int itemId) async => removed.add(itemId);
}

/// A player that records what it was asked to play instead of playing it.
class _RecordingPlayer extends IdlePlayer {
  _RecordingPlayer(super.db);

  final plays = <({List<int> tracks, QueueSource source, int? refId})>[];

  @override
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) async {
    plays.add((tracks: trackIds, source: source, refId: sourceRefId));
  }
}

/// A [HomeRepository] that reports moves instead of performing them.
class _RecordingHome extends HomeRepository {
  _RecordingHome(
    super.db,
    this.onMove,
    this.onCombine,
    this.onCollapse,
    this.onCollapseItem,
  );

  final void Function(int id, int? beforeId, int? parentId)? onMove;
  final void Function(int targetId)? onCombine;
  final void Function(bool collapsed)? onCollapse;
  final void Function(int itemId, bool collapsed)? onCollapseItem;

  /// What each move said about how a search should show where it landed, in
  /// order: true for a tile, false for a block, null for "no opinion".
  final asTiles = <bool?>[];

  /// Every search turned into a tile or a block where it stands.
  final turned = <({int id, bool asTile})>[];

  @override
  Future<void> setItemCollapsed(int itemId, bool collapsed) async =>
      onCollapseItem?.call(itemId, collapsed);

  @override
  Future<void> setSectionCollapsed(int sectionId, bool collapsed) async =>
      onCollapse?.call(collapsed);

  @override
  Future<void> setQueryAsTile(int itemId, bool asTile) async =>
      turned.add((id: itemId, asTile: asTile));

  /// Every layout a section was set to.
  final layouts = <({int id, HomeLayout layout})>[];

  @override
  Future<void> setSectionLayout(int sectionId, HomeLayout layout) async =>
      layouts.add((id: sectionId, layout: layout));

  /// Every collection asked to be replaced by the search inside it.
  final unwrapped = <int>[];

  @override
  Future<bool> unwrapSearch(int collectionId) async {
    unwrapped.add(collectionId);
    return true;
  }

  @override
  Future<void> moveItem(
    int itemId, {
    required int sectionId,
    int? newParentId,
    int? beforeId,
    bool? asTile,
  }) async {
    asTiles.add(asTile);
    onMove?.call(itemId, beforeId, newParentId);
  }

  @override
  Future<int?> wrapInCollection({
    required int sectionId,
    required int targetId,
    String title = 'New collection',
  }) async {
    onCombine?.call(targetId);
    return null;
  }
}

/// A [HomeRepository] that says what was done with a picture instead of storing
/// one: a real store would write a file nothing in the test reads back.
class _RecordingPictures extends HomeRepository {
  _RecordingPictures(super.db);

  /// Files handed over to be stored as they are.
  final storedFiles = <File>[];

  /// Pictures cut out of a larger one, handed over to be stored.
  final storedBytes = <Uint8List>[];

  /// The path of each picture put on the whole tile.
  final wholePaths = <String>[];

  /// Each quarter pinned or unpinned, and the path it was given (null: unpinned).
  final pinned = <({int slot, String? path})>[];

  @override
  Future<String?> storePicture(File file) async {
    storedFiles.add(file);
    return 'stored/file.png';
  }

  @override
  Future<String?> storePictureBytes(Uint8List bytes) async {
    storedBytes.add(bytes);
    return 'stored/cut.png';
  }

  @override
  Future<bool> setItemImageFromPath(int itemId, String storedPath) async {
    wholePaths.add(storedPath);
    return true;
  }

  @override
  Future<bool> setQuadrantImage(int itemId, int slot, String? storedPath) async {
    pinned.add((slot: slot, path: storedPath));
    return true;
  }
}

/// Stands in for the question of which part of a picture to keep: answers as it
/// was told to, and remembers which files it was asked about.
class _Chooser {
  _Chooser(this.answer);

  final SquareChoice answer;
  final asked = <String>[];

  Future<SquareChoice> call(BuildContext context, File file) async {
    asked.add(file.path);
    return answer;
  }
}
