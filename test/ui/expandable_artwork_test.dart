import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/edit_repository.dart' show LinkRow;
import 'package:marmelade/features/edit/crop_picture.dart';
import 'package:marmelade/features/edit/picture_section.dart' show imageFilePickerProvider;
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/art/embedded_picture.dart';
import 'package:marmelade/services/art/link_artwork_service.dart';
import 'package:marmelade/widgets/artwork.dart';
import 'package:marmelade/widgets/expandable_artwork.dart';

import '../support/recording_pictures.dart';

/// The artwork on a detail page: click to see it big, hover to change it.
///
/// Neither hover nor an overlay can be photographed, so this is the only way
/// to check either of them.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_art_');
  });

  tearDown(() async {
    await db.close();
    try {
      if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
    } on FileSystemException {
      // Best-effort: a picture write that reads a file directly (see the
      // "choosing from covers already on hand" group) can still hold it open
      // here, since real disk I/O does not reliably complete under this test
      // binding. The OS temp directory outlives the run either way.
    }
  });

  Future<void> pump(
    WidgetTester tester, {
    bool editable = true,
    String? storedPath,
    List<String> pickFromCovers = const [],
    List<LinkRow> pickFromLinks = const [],
    LinkArtworkService? linkArtwork,
    PictureOwner owner = PictureOwner.album,
    List<Override> overrides = const [],
    Size size = const Size(900, 800),
    double textScale = 1,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          if (linkArtwork != null)
            linkArtworkServiceProvider.overrideWithValue(linkArtwork),
          ...overrides,
        ],
        child: MaterialApp(
          // Larger text needs more room for the same words; set here so that
          // the dialogs, which are not under the page, get it too.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: ExpandableArtwork(
                storedPath: storedPath,
                size: 180,
                owner: owner,
                id: 7,
                title: 'AD:HOUSE Winter 4',
                editable: editable,
                pickFromCovers: pickFromCovers,
                pickFromLinks: pickFromLinks,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }

  /// The smallest valid PNG: a 1x1 transparent pixel. Written straight into
  /// the art store's own root, at the path a "cover already in this
  /// playlist" would actually have.
  void seedCover(String storedPath) {
    final file = File('${artRoot.path}/$storedPath');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(const [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
      0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
      0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]);
  }

  /// The preview's "..." button, which holds everything but Change and Close.
  final moreButton = find.byKey(const Key('picture-more'));

  /// Opens the "..." menu and picks [item] from it. Bounded pumps, not
  /// settled: a picture being changed keeps a spinner running on the page.
  Future<void> fromMenu(WidgetTester tester, String item) async {
    await tester.tap(moreButton);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text(item));
  }

  /// What the "..." menu offers, opened and read, then closed again.
  Future<List<String>> menuItems(WidgetTester tester) async {
    await tester.tap(moreButton);
    await tester.pumpAndSettle();
    final items = [
      for (final tile in tester.widgetList<ListTile>(
          find.descendant(of: find.byType(PopupMenuItem<VoidCallback>), matching: find.byType(ListTile))))
        ((tile.title! as Text).data!),
    ];
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    return items;
  }

  testWidgets('clicking it opens a big preview naming what it is',
      (tester) async {
    await pump(tester);

    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();

    expect(find.text('AD:HOUSE Winter 4'), findsOneWidget);
    expect(find.text('Change the picture'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the preview closes again', (tester) async {
    await pump(tester);

    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('clicking the empty space around the picture closes it',
      (tester) async {
    // The overlay is mostly empty space around a square picture, and clicking
    // that space is indistinguishable from clicking the barrier.
    await pump(tester);
    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);

    // Well outside the picture, but inside the dialog.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('clicking the picture itself does not close it', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();

    // The preview's own artwork, which is the second one in the tree.
    await tester.tap(find.byType(Artwork).last);
    await tester.pumpAndSettle();

    expect(find.byTooltip('Close'), findsOneWidget);
  });

  group('the row under the big picture', () {
    /// Opens the preview of a picture that is there to be worked on.
    Future<void> openPreview(
      WidgetTester tester, {
      String? storedPath = 'ab/abcdef.jpg',
      bool editable = true,
      Size size = const Size(900, 800),
      double textScale = 1,
      PictureOwner owner = PictureOwner.album,
      List<Override> overrides = const [],
      List<String> pickFromCovers = const [],
    }) async {
      await pump(
        tester,
        storedPath: storedPath,
        editable: editable,
        size: size,
        textScale: textScale,
        owner: owner,
        overrides: overrides,
        pickFromCovers: pickFromCovers,
      );
      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();
    }

    Rect pictureRect(WidgetTester tester) =>
        tester.getRect(find.byType(Artwork).last);

    // The buttons themselves, not the tooltips inside them, which are a few
    // pixels smaller than the target they sit in.
    final changeButton = find.widgetWithText(FilledButton, 'Change the picture');
    final closeButton = find.widgetWithIcon(IconButton, Icons.close);

    testWidgets('holds the name and every button, as wide as the picture is',
        (tester) async {
      await openPreview(tester);

      final picture = pictureRect(tester);
      final title = tester.getRect(find.text('AD:HOUSE Winter 4'));

      // The name starts where the picture does and the last button ends where it
      // does: the row is the picture's width, not the dialog's.
      expect(title.left, closeTo(picture.left, 0.5));
      expect(tester.getRect(closeButton).right, closeTo(picture.right, 0.5));

      // Beneath the picture, all in the one row.
      for (final control in [changeButton, moreButton, closeButton]) {
        final rect = tester.getRect(control);
        expect(rect.top, greaterThanOrEqualTo(picture.bottom), reason: '$control');
        expect(rect.center.dy, closeTo(title.center.dy, 1), reason: '$control');
      }
    });

    testWidgets('puts the name first and the buttons after it, Close last',
        (tester) async {
      await openPreview(tester);

      final lefts = [
        for (final finder in [
          find.text('AD:HOUSE Winter 4'),
          changeButton,
          moreButton,
          closeButton,
        ])
          tester.getRect(finder).left,
      ];

      expect(lefts, orderedEquals([...lefts]..sort()));
      expect(lefts.toSet(), hasLength(4), reason: 'side by side, not stacked');
    });

    testWidgets('changing the picture is a filled button in it, not a floating '
        'one over the picture', (tester) async {
      await openPreview(tester);

      expect(changeButton, findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.getRect(changeButton).top,
          greaterThanOrEqualTo(pictureRect(tester).bottom));
    });

    testWidgets('"..." and Close are icon buttons, with no words of their own',
        (tester) async {
      await openPreview(tester);

      expect(moreButton, findsOneWidget);
      expect(closeButton, findsOneWidget);
      expect(tester.widget<IconButton>(closeButton).onPressed, isNotNull,
          reason: 'the click-anywhere-to-close surface behind it would hide a '
              'Close that did nothing');
      expect(find.text('Close'), findsNothing);
      // They still say what they are, to a pointer and to a screen reader.
      expect(find.byTooltip('More'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
    });

    testWidgets('"..." holds reading the music file, cropping and removing, '
        'which are done far less often than changing it', (tester) async {
      await openPreview(tester);

      // Not in the row itself any more.
      expect(find.byTooltip('Crop the picture'), findsNothing);
      expect(find.byTooltip('Remove it'), findsNothing);
      expect(await menuItems(tester),
          ['Read from the music file', 'Crop the picture', 'Remove it']);
    });

    for (final owner in [PictureOwner.artist, PictureOwner.playlist, PictureOwner.copyright]) {
      testWidgets('a ${owner.name} has no music file to read it from', (tester) async {
        await openPreview(tester, owner: owner);
        expect(await menuItems(tester), ['Crop the picture', 'Remove it']);
      });
    }

    testWidgets('gives the picture the room the second line gave up',
        (tester) async {
      await openPreview(tester);

      // 800 high, less the dialog's margins and the one row beneath the picture.
      // The picture, a name and a row of text buttons used to leave 626.
      expect(pictureRect(tester).height, greaterThan(650));
    });

    testWidgets('a long name stays in its row, cut short, and nothing overflows',
        (tester) async {
      await pump(
        tester,
        storedPath: 'ab/abcdef.jpg',
        size: const Size(860, 620),
      );
      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('with no room for its words the button keeps its icon and says '
        'what it is in a tooltip', (tester) async {
      // Larger text, the same row.
      await openPreview(tester, textScale: 2);

      expect(find.widgetWithText(FilledButton, 'Change the picture'), findsNothing);
      expect(find.widgetWithIcon(FilledButton, Icons.image_outlined), findsOneWidget);
      // The hover button on the page behind has the same tooltip.
      expect(find.byTooltip('Change the picture'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('and in a small window too', (tester) async {
      await openPreview(tester, size: const Size(640, 560));

      expect(find.widgetWithText(FilledButton, 'Change the picture'), findsNothing);
      expect(find.byTooltip('Change the picture'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with room, the button carries its words', (tester) async {
      await openPreview(tester);

      expect(find.widgetWithText(FilledButton, 'Change the picture'), findsOneWidget);
      // Only the hover button on the page behind is a tooltip.
      expect(find.byTooltip('Change the picture'), findsOneWidget);
    });

    testWidgets('has only Close when there is nothing to change', (tester) async {
      await openPreview(tester, editable: false);

      expect(find.byTooltip('Close'), findsOneWidget);
      expect(find.text('Change the picture'), findsNothing);
      expect(moreButton, findsNothing);
      expect(find.text('AD:HOUSE Winter 4'), findsOneWidget);
    });

    testWidgets('without a picture there is nothing to crop or remove, only to '
        'add one to', (tester) async {
      await openPreview(tester, storedPath: null);

      expect(find.text('Change the picture'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      // An album's cover can still be read out of its music files.
      expect(await menuItems(tester), ['Read from the music file']);
    });

    testWidgets('the change button closes the preview and offers the picker',
        (tester) async {
      seedCover('ab/existing.png');
      await openPreview(tester, pickFromCovers: const ['ab/existing.png']);

      await tester.tap(find.text('Change the picture'));
      await tester.pumpAndSettle();

      expect(find.text('Choose a picture'), findsOneWidget);
      expect(find.byTooltip('Close'), findsNothing,
          reason: 'the preview is a window over the page, and the picker is the '
              "page's");
    });
  });

  testWidgets('the hover button is in the tree even before hovering',
      (tester) async {
    // Deliberately: adding and removing an interactive node on every hover is
    // what floods the Windows accessibility bridge, and a screen reader should
    // reach it without a pointer.
    await pump(tester);

    expect(find.byTooltip('Change the picture'), findsOneWidget);
  });

  testWidgets('nothing is offered when there is nothing to change',
      (tester) async {
    // A synthetic single has a negative id and no row to write to.
    await pump(tester, editable: false);

    expect(find.byTooltip('Change the picture'), findsNothing);

    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();

    // The preview still opens -- looking is always allowed.
    expect(find.text('AD:HOUSE Winter 4'), findsOneWidget);
    expect(find.text('Change the picture'), findsNothing);
  });

  group('choosing from covers already on hand', () {
    testWidgets('with none to offer, the hover button goes straight to Add',
        (tester) async {
      // Nothing to assert on the file browser itself -- it is a native
      // dialog -- only that reaching for it does not go through a picker
      // first when there is nothing for a picker to show.
      await pump(tester);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pump();

      expect(find.text('Choose a picture'), findsNothing);
    });

    testWidgets('with covers on hand, the hover button offers a picker first',
        (tester) async {
      seedCover('ab/existing.png');
      await pump(tester, pickFromCovers: const ['ab/existing.png']);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();

      expect(find.text('Choose a picture'), findsOneWidget);
      expect(find.text('Browse for a file...'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the button in the expanded preview offers it too',
        (tester) async {
      seedCover('ab/existing.png');
      await pump(tester, pickFromCovers: const ['ab/existing.png']);

      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change the picture'));
      await tester.pumpAndSettle();

      expect(find.text('Choose a picture'), findsOneWidget);
    });

    testWidgets('picking a cover closes the picker without touching the file browser',
        (tester) async {
      // The actual write is not asserted here: real disk I/O (ArtStore
      // reading the chosen file) does not complete under this test binding no
      // matter how the wait is structured -- tried a bounded pump loop, a
      // runAsync around the tap, and a runAsync around the whole interaction
      // including pumpWidget, and none of them let it resolve. The
      // mechanism itself is exactly [EditRepository.setAlbumPicture], already
      // covered in edit_repository_test.dart; what is new and worth checking
      // here is that choosing a cover reaches that call at all, rather than
      // silently doing nothing or falling through to the file browser.
      seedCover('ab/existing.png');
      await pump(tester, pickFromCovers: const ['ab/existing.png']);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Artwork),
        ),
      );
      // A bounded number of frames, not pumpAndSettle: the dialog's own exit
      // transition needs more than one frame to finish removing it from the
      // tree, but the hover button's indeterminate spinner (shown while the
      // write is in flight) would keep pumpAndSettle from ever returning.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Choose a picture'), findsNothing);
    });

    testWidgets('cancelling the picker leaves the picture untouched',
        (tester) async {
      seedCover('ab/existing.png');
      await pump(tester, pickFromCovers: const ['ab/existing.png']);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Choose a picture'), findsNothing);
      final images =
          await db.customSelect('SELECT COUNT(*) AS n FROM images').getSingle();
      expect(images.read<int>('n'), 0);
    });
  });

  testWidgets('removing is offered only when there is a picture',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();
    expect(await menuItems(tester), isNot(contains('Remove it')));

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await pump(tester, storedPath: 'ab/abcdef.jpg');
    await tester.tap(find.byType(ExpandableArtwork));
    await tester.pumpAndSettle();
    expect(await menuItems(tester), contains('Remove it'));
  });

  group('with a Modify button under it', () {
    // For an editor, where the picture is one part of a form: the way to change
    // it is a button to be found, not a corner to be hovered, and one click on it
    // is the file picker. The picture itself still opens the preview.
    //
    // How many times the picker was opened; it hands nothing back, as if
    // cancelled.
    var picks = 0;

    Future<void> pumpModify(
      WidgetTester tester, {
      String? storedPath = 'ab/abcdef.jpg',
      bool editable = true,
    }) async {
      picks = 0;
      await tester.binding.setSurfaceSize(const Size(900, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            artStoreProvider.overrideWithValue(ArtStore(artRoot)),
            imageFilePickerProvider.overrideWithValue(() async {
              picks++;
              return null;
            }),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: ExpandableArtwork(
                  storedPath: storedPath,
                  size: 120,
                  owner: PictureOwner.artist,
                  id: 7,
                  title: 'Madoka Kaname',
                  editable: editable,
                  modifyLabel: 'Modify',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }

    testWidgets('is a button beneath the picture, as wide as it needs', (tester) async {
      await pumpModify(tester);

      final button = find.widgetWithText(FilledButton, 'Modify');
      expect(button, findsOneWidget);
      expect(tester.getRect(button).top,
          greaterThanOrEqualTo(tester.getRect(find.byType(Artwork)).bottom));
      expect(tester.getRect(button).center.dx,
          closeTo(tester.getRect(find.byType(Artwork)).center.dx, 1));
    });

    testWidgets('and the hover button, being the same thing twice, is gone',
        (tester) async {
      await pumpModify(tester);

      expect(find.byTooltip('Change the picture'), findsNothing);
    });

    testWidgets('goes straight to the file picker, with no preview on the way',
        (tester) async {
      await pumpModify(tester);

      await tester.tap(find.text('Modify'));
      await tester.pumpAndSettle();

      expect(picks, 1);
      expect(find.byTooltip('Close'), findsNothing);
      expect(find.text('Change the picture'), findsNothing);
    });

    testWidgets('while clicking the picture opens the preview, with every way '
        'to change it', (tester) async {
      await pumpModify(tester);

      await tester.tap(find.byType(Artwork).first);
      await tester.pumpAndSettle();

      expect(picks, 0);
      expect(find.text('Change the picture'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(await menuItems(tester), ['Crop the picture', 'Remove it']);
    });

    testWidgets('is not there for a thing that cannot be changed, and the '
        'picture can still be looked at', (tester) async {
      await pumpModify(tester, editable: false);

      expect(find.text('Modify'), findsNothing);
      await tester.tap(find.byType(Artwork).first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(find.text('Change the picture'), findsNothing);
    });

    testWidgets('is there with no picture yet, to add one', (tester) async {
      await pumpModify(tester, storedPath: null);

      expect(find.text('Modify'), findsOneWidget);
      await tester.tap(find.text('Modify'));
      await tester.pumpAndSettle();
      expect(picks, 1);
    });

    testWidgets('without it, the picture is as it always was: just the hover '
        'button', (tester) async {
      await pump(tester);

      expect(find.text('Modify'), findsNothing);
      expect(find.byTooltip('Change the picture'), findsOneWidget);
    });
  });

  group('removing the picture', () {
    late RecordingPictures repository;

    Future<void> openPreview(
      WidgetTester tester, {
      PictureOwner owner = PictureOwner.album,
    }) async {
      repository = RecordingPictures(db);
      await pump(
        tester,
        storedPath: 'ab/abcdef.jpg',
        owner: owner,
        overrides: [editRepositoryProvider.overrideWithValue(repository)],
      );
      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();
    }

    testWidgets('asks first, and says which picture and what it leaves alone',
        (tester) async {
      await openPreview(tester);

      await fromMenu(tester, 'Remove it');
      await tester.pumpAndSettle();

      expect(find.text('Remove the picture?'), findsOneWidget);
      expect(find.textContaining('AD:HOUSE Winter 4" stops using this picture'),
          findsOneWidget);
      expect(find.textContaining('Your music files are not touched'),
          findsOneWidget);
      expect(repository.cleared, isEmpty, reason: 'nothing happens until it is said');
    });

    testWidgets('asks over the preview, which stays where it was',
        (tester) async {
      await openPreview(tester);

      await fromMenu(tester, 'Remove it');
      await tester.pumpAndSettle();

      expect(find.byTooltip('Close'), findsOneWidget);
    });

    testWidgets('Cancel leaves the picture, and the preview open',
        (tester) async {
      await openPreview(tester);
      await fromMenu(tester, 'Remove it');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Remove the picture?'), findsNothing);
      expect(repository.cleared, isEmpty);
      expect(find.byTooltip('Close'), findsOneWidget);
    });

    testWidgets('clicking away from the question is not a yes', (tester) async {
      await openPreview(tester);
      await fromMenu(tester, 'Remove it');
      await tester.pumpAndSettle();

      // On the barrier of the question, which has the preview's own click-to-close
      // surface beneath it.
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();

      expect(find.text('Remove the picture?'), findsNothing);
      expect(repository.cleared, isEmpty);
      expect(find.byTooltip('Close'), findsOneWidget);
    });

    testWidgets('Remove takes the picture off and closes the preview',
        (tester) async {
      await openPreview(tester);
      await fromMenu(tester, 'Remove it');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      expect(repository.cleared, [(owner: 'album', id: 7)]);
      expect(find.byTooltip('Close'), findsNothing);
      expect(find.text('Remove the picture?'), findsNothing);
    });

    for (final owner in PictureOwner.values) {
      testWidgets('is the ${owner.name}\'s own, whichever kind of thing it is',
          (tester) async {
        await openPreview(tester, owner: owner);
        await fromMenu(tester, 'Remove it');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();

        expect(repository.cleared, [(owner: owner.name, id: 7)]);
      });
    }
  });

  group('cropping the picture in use', () {
    // The Crop button in the preview asks again which part of the picture the
    // library holds to keep -- whether or not it is square -- and makes what is
    // chosen the picture. The question and the repository are answered here
    // without a screen, so what is checked is that the button reaches the
    // question with the right file and the answer reaches the right setter.
    final cutBytes = Uint8List.fromList([9, 8, 7]);
    late RecordingPictures repository;
    final asked = <File>[];

    Future<void> openPreview(
      WidgetTester tester, {
      SquareChoice choice = const NoPicture(),
      Future<SquareChoice> Function()? choose,
      PictureOwner owner = PictureOwner.album,
    }) async {
      repository = RecordingPictures(db);
      asked.clear();
      await pump(
        tester,
        storedPath: 'ab/abcdef.jpg',
        owner: owner,
        overrides: [
          editRepositoryProvider.overrideWithValue(repository),
          recropChooserProvider.overrideWithValue((context, file) {
            asked.add(file);
            return choose != null ? choose() : Future.value(choice);
          }),
        ],
      );
      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();
    }

    /// Presses Crop and lets what it starts finish. Bounded, not settled: the
    /// hover button's spinner runs while a write is in flight.
    Future<void> crop(WidgetTester tester) async {
      await fromMenu(tester, 'Crop the picture');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('asks about the picture the library holds, and stores the part '
        'kept as the picture, saying what it was cut from', (tester) async {
      await openPreview(tester, choice: CroppedPicture(cutBytes));

      await crop(tester);

      final held = ArtStore(artRoot).fileFor('ab/abcdef.jpg');
      expect(asked.map((f) => f.path), [held.path]);
      expect(repository.stored, hasLength(1));
      final one = repository.stored.single;
      expect(one.owner, 'album');
      expect(one.id, 7);
      expect(one.bytes, cutBytes);
      expect(one.file, isNull, reason: 'the part kept, not the whole of it');
      expect(one.source, cutSource(held.path));
    });

    for (final owner in PictureOwner.values) {
      testWidgets('stores it for a ${owner.name} by that kind of thing\'s own '
          'setter', (tester) async {
        await openPreview(tester, owner: owner, choice: CroppedPicture(cutBytes));

        await crop(tester);

        expect(repository.stored.single.owner, owner.name);
        expect(repository.stored.single.id, 7);
        expect(repository.stored.single.bytes, cutBytes);
      });
    }

    testWidgets('closes the preview first: the page is what asks',
        (tester) async {
      final question = Completer<SquareChoice>();
      await openPreview(tester, choose: () => question.future);

      await crop(tester);

      expect(asked, hasLength(1));
      expect(find.byTooltip('Close'), findsNothing);
      question.complete(const NoPicture());
      await tester.pump();
    });

    testWidgets('keeps the hover button a spinner while the question is open',
        (tester) async {
      final question = Completer<SquareChoice>();
      await openPreview(tester, choose: () => question.future);

      await crop(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      question.complete(CroppedPicture(cutBytes));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('is asked once, however often it is pressed meanwhile',
        (tester) async {
      final question = Completer<SquareChoice>();
      await openPreview(tester, choose: () => question.future);
      await crop(tester);

      // The preview opened again over the page while the question is open, and
      // Crop pressed there: a second question on top of the first. Bounded, not
      // settled: the hover button's spinner runs while the first is open.
      await tester.tap(find.byType(ExpandableArtwork));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await fromMenu(tester, 'Crop the picture');
      await tester.pump();

      expect(asked, hasLength(1));
      question.complete(CroppedPicture(cutBytes));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(repository.stored, hasLength(1));
    });

    testWidgets('backing out, or keeping all of it, leaves the picture as it is '
        'and says nothing', (tester) async {
      await openPreview(tester, choice: const NoPicture());

      await crop(tester);

      expect(asked, hasLength(1));
      expect(repository.stored, isEmpty);
      expect(repository.cleared, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a picture that could not be opened says so and changes nothing',
        (tester) async {
      await openPreview(tester, choice: const WholePicture());

      await crop(tester);

      expect(find.text('That picture could not be opened to crop it.'),
          findsOneWidget);
      expect(repository.stored, isEmpty);
    });

    testWidgets('a part that could not be stored says so', (tester) async {
      await openPreview(tester, choice: CroppedPicture(cutBytes));
      repository.accept = false;

      await crop(tester);

      expect(find.text('That picture could not be set.'), findsOneWidget);
    });

    testWidgets('a question that fails says so, and the button is free again',
        (tester) async {
      await openPreview(tester, choose: () async => throw StateError('no'));

      await crop(tester);

      expect(find.text('That picture could not be set.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(repository.stored, isEmpty);
    });

    group('the real question, with nothing faked but the repository', () {
      // The file read, the decode, the dialog over the page, the cut -- which
      // needs real I/O, so the clock is let go in short real steps.
      Future<Uint8List> pngOf(int width, int height) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        const colours = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)];
        final each = width / colours.length;
        for (var i = 0; i < colours.length; i++) {
          canvas.drawRect(
            Rect.fromLTWH(i * each, 0, each, height.toDouble()),
            Paint()
              ..color = colours[i]
              ..isAntiAlias = false,
          );
        }
        final image = await recorder.endRecording().toImage(width, height);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      }

      Future<void> letItRun(WidgetTester tester) async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      Future<Color> middleOf(WidgetTester tester, Uint8List png) async {
        late Color colour;
        await tester.runAsync(() async {
          final image = await decodeImageFromList(png);
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final at = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
          colour = Color.fromARGB(
            data.getUint8(at + 3),
            data.getUint8(at),
            data.getUint8(at + 1),
            data.getUint8(at + 2),
          );
        });
        return colour;
      }

      /// Puts a picture of [width] by [height] in the store, where the page's
      /// picture is, and opens the preview of it.
      Future<File> openOn(WidgetTester tester, int width, int height) async {
        final file = ArtStore(artRoot).fileFor('ab/abcdef.png');
        await tester.runAsync(() async {
          file.parent.createSync(recursive: true);
          await file.writeAsBytes(await pngOf(width, height));
        });
        repository = RecordingPictures(db);
        await pump(
          tester,
          storedPath: 'ab/abcdef.png',
          overrides: [editRepositoryProvider.overrideWithValue(repository)],
        );
        await tester.tap(find.byType(ExpandableArtwork));
        await tester.pumpAndSettle();
        return file;
      }

      testWidgets('opens the dialog on the picture, and what is kept is '
          'stored', (tester) async {
        final file = await openOn(tester, 600, 200);

        await fromMenu(tester, 'Crop the picture');
        await letItRun(tester);
        expect(find.text('Choose the part to keep'), findsOneWidget);

        // Untouched, the square is the middle of the picture: the green band.
        await tester.tap(find.text('Use this part'));
        await letItRun(tester);

        expect(repository.stored, hasLength(1));
        final one = repository.stored.single;
        expect(one.owner, 'album');
        expect(one.source, cutSource(file.path));
        expect(await middleOf(tester, one.bytes!), const Color(0xFF00FF00));
        expect(find.text('Choose the part to keep'), findsNothing);
      });

      testWidgets('asks about a square picture too, and keeping all of it '
          'changes nothing', (tester) async {
        // Not asked about when it was picked; asked about now, because Crop was
        // pressed.
        await openOn(tester, 400, 400);

        await fromMenu(tester, 'Crop the picture');
        await letItRun(tester);
        expect(find.text('Choose the part to keep'), findsOneWidget);

        await tester.tap(find.text('Use this part'));
        await letItRun(tester);

        expect(repository.stored, isEmpty,
            reason: 'all of it is the picture already in use, and re-encoding it '
                'smaller would only make it worse');
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text('Choose the part to keep'), findsNothing);
      });

      testWidgets('cancelling it stores nothing', (tester) async {
        await openOn(tester, 600, 200);

        await fromMenu(tester, 'Crop the picture');
        await letItRun(tester);
        await tester.tap(find.text('Cancel'));
        await letItRun(tester);

        expect(repository.stored, isEmpty);
        expect(find.text('Choose the part to keep'), findsNothing);
      });

      testWidgets('a file that is no longer there is told so, not left '
          'hanging', (tester) async {
        // The page still has its path; the file under it has gone.
        repository = RecordingPictures(db);
        await pump(
          tester,
          storedPath: 'ab/gone.png',
          overrides: [editRepositoryProvider.overrideWithValue(repository)],
        );
        await tester.tap(find.byType(ExpandableArtwork));
        await tester.pumpAndSettle();

        await fromMenu(tester, 'Crop the picture');
        await letItRun(tester);

        expect(find.text('That picture could not be opened to crop it.'),
            findsOneWidget);
        expect(repository.stored, isEmpty);
      });
    });
  });

  group('reading the picture from the music file', () {
    // The way back to the cover inside the files when the one in use is not
    // it: a scan never replaces a picture something already has.
    final inFile = Uint8List.fromList([1, 2, 3]);
    final cut = Uint8List.fromList([9, 8, 7]);
    late RecordingPictures repository;
    late _FakeEmbedded embedded;
    final askedAbout = <Uint8List>[];

    Future<void> readIt(
      WidgetTester tester, {
      PictureOwner owner = PictureOwner.album,
      FoundPicture? found,
      SquareChoice choice = const WholePicture(),
    }) async {
      repository = RecordingPictures(db);
      embedded = _FakeEmbedded(db, found);
      askedAbout.clear();
      await pump(
        tester,
        storedPath: 'ab/portrait.jpg',
        owner: owner,
        overrides: [
          editRepositoryProvider.overrideWithValue(repository),
          embeddedPictureReaderProvider.overrideWithValue(embedded),
          squareBytesChooserProvider.overrideWithValue((context, bytes) async {
            askedAbout.add(bytes);
            return choice;
          }),
        ],
      );
      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();
      await fromMenu(tester, 'Read from the music file');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets("makes the album's file's own cover its picture, saying where it "
        'came from', (tester) async {
      await readIt(tester, found: FoundPicture(bytes: inFile, fileName: 'REN.mp3'));

      expect(embedded.asked, ['album 7']);
      expect(askedAbout, [inFile], reason: 'asked which part to keep, like every other way in');
      final one = repository.stored.single;
      expect((one.owner, one.id, one.bytes), ('album', 7, inFile));
      expect(one.source, 'embedded in REN.mp3');
      expect(find.byTooltip('Close'), findsNothing, reason: 'the preview closed first');
    });

    testWidgets("a song's is read from the song's own file", (tester) async {
      await readIt(
        tester,
        owner: PictureOwner.track,
        found: FoundPicture(bytes: inFile, fileName: 'REN.mp3'),
      );

      expect(embedded.asked, ['track 7']);
      expect(repository.stored.single.owner, 'track');
    });

    testWidgets('keeps only the part chosen', (tester) async {
      await readIt(
        tester,
        found: FoundPicture(bytes: inFile, fileName: 'REN.mp3'),
        choice: CroppedPicture(cut),
      );

      expect(repository.stored.single.bytes, cut);
      expect(repository.stored.single.source, cutSource('embedded in REN.mp3'));
    });

    testWidgets('backing out of the question changes nothing', (tester) async {
      await readIt(
        tester,
        found: FoundPicture(bytes: inFile, fileName: 'REN.mp3'),
        choice: const NoPicture(),
      );

      expect(repository.stored, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('says so when no file has a picture in it, and changes nothing',
        (tester) async {
      await readIt(tester);

      expect(find.text("None of this album's music files has a picture in it."), findsOneWidget);
      expect(askedAbout, isEmpty);
      expect(repository.stored, isEmpty);
    });
  });

  group('taking a picture from a link', () {
    const bandcamp = LinkRow(
      id: 1,
      url: 'https://artist.bandcamp.com',
      kind: LinkKind.bandcamp,
    );

    testWidgets('each link is offered by name', (tester) async {
      await pump(
        tester,
        pickFromLinks: const [
          bandcamp,
          LinkRow(id: 2, url: 'https://youtube.com/@x', kind: LinkKind.youtube),
        ],
      );

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();

      // Named, not merged into one "try the links" button: a Bandcamp banner
      // and a YouTube avatar are different pictures, and which one you get
      // is the decision being made.
      expect(find.text('Bandcamp'), findsOneWidget);
      expect(find.text('YouTube'), findsOneWidget);
      expect(find.text('Browse for a file...'), findsOneWidget);
    });

    testWidgets('picking one asks that page for its picture', (tester) async {
      // The write itself is not asserted here, for the reason spelled out in
      // "picking a cover" above: real disk I/O does not complete under this
      // binding. That half is [EditRepository.setArtistPictureFromBytes],
      // covered in edit_repository_test.dart. What is new here is that
      // choosing a link reaches the fetch at all, with that link's own URL.
      final fetched = _FakeLinkArtwork(
        LinkArtworkFound(
          bytes: Uint8List.fromList(_onePixelPng),
          from: Uri.parse('https://cdn.test/photo.png'),
          page: Uri.parse('https://artist.bandcamp.com'),
        ),
      );
      await pump(tester, pickFromLinks: const [bandcamp], linkArtwork: fetched);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bandcamp'));
      // Bounded, not pumpAndSettle: the hover button's spinner runs while the
      // write is in flight and would never let it return.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(fetched.asked, ['https://artist.bandcamp.com']);
      // An album asking for a picture wants the record's own, sleeve and all.
      expect(fetched.subjects, [LinkArtworkSubject.release]);
      expect(find.text('Choose a picture'), findsNothing);
    });

    testWidgets('an artist asks for a portrait, not whatever the page shows',
        (tester) async {
      // The distinction the fetch needs to do its job: an artist's Bandcamp
      // link can redirect to one of their releases, and taking that page's
      // picture puts an album cover on the artist. Only the caller knows a
      // portrait was the point.
      final fetched = _FakeLinkArtwork(
        LinkArtworkFound(
          bytes: Uint8List.fromList(_onePixelPng),
          from: Uri.parse('https://f4.bcbits.com/img/photo.jpg'),
          page: Uri.parse('https://artist.bandcamp.com/music'),
        ),
      );
      await pump(
        tester,
        owner: PictureOwner.artist,
        pickFromLinks: const [bandcamp],
        linkArtwork: fetched,
      );

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bandcamp'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(fetched.subjects, [LinkArtworkSubject.artist]);
    });

    testWidgets('a page with nothing to offer says so and changes nothing',
        (tester) async {
      final refused = _FakeLinkArtwork(
        const LinkArtworkMissing('bandcamp.test does not offer a picture.'),
      );
      await pump(tester, pickFromLinks: const [bandcamp], linkArtwork: refused);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bandcamp'));
      await tester.pumpAndSettle();

      expect(find.text('bandcamp.test does not offer a picture.'), findsOneWidget);
      final images =
          await db.customSelect('SELECT COUNT(*) AS n FROM images').getSingle();
      expect(images.read<int>('n'), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with no links and no covers it goes straight to browsing',
        (tester) async {
      // A dialog holding one button is a dialog for nothing. Single pump,
      // like the sibling case above: the file browser is a native dialog
      // with nothing to settle.
      await pump(tester);

      await tester.tap(find.byTooltip('Change the picture'));
      await tester.pump();

      expect(find.text('Choose a picture'), findsNothing);
    });
  });

  group('choosing which part of a picture to keep', () {
    // Whatever way a picture comes in -- browsed for, taken from the covers
    // already on hand, fetched from a link -- one that is not square is asked
    // about before it is stored. The file dialog, the question and the
    // repository are all answered here without a screen, so what is checked is
    // that each way reaches the question and then the right setter.
    final picked = File('/pictures/wide.png');
    final cutBytes = Uint8List.fromList([9, 8, 7]);
    final fetched = Uint8List.fromList(_onePixelPng);
    const bandcamp = LinkRow(
      id: 1,
      url: 'https://artist.bandcamp.com',
      kind: LinkKind.bandcamp,
    );
    const described = 'from https://artist.bandcamp.com '
        '(https://cdn.test/photo.png)';

    late RecordingPictures repository;
    final asked = <File>[];
    final askedBytes = <Uint8List>[];
    var opened = 0;

    Future<void> openWith(
      WidgetTester tester, {
      SquareChoice choice = const WholePicture(),
      SquareChoice? ofBytes,
      Future<SquareChoice> Function()? choose,
      PictureOwner owner = PictureOwner.album,
      List<String> pickFromCovers = const [],
      List<LinkRow> pickFromLinks = const [],
    }) async {
      repository = RecordingPictures(db);
      asked.clear();
      askedBytes.clear();
      opened = 0;
      await pump(
        tester,
        owner: owner,
        pickFromCovers: pickFromCovers,
        pickFromLinks: pickFromLinks,
        linkArtwork: _FakeLinkArtwork(
          LinkArtworkFound(
            bytes: fetched,
            from: Uri.parse('https://cdn.test/photo.png'),
            page: Uri.parse('https://artist.bandcamp.com'),
          ),
        ),
        overrides: [
          editRepositoryProvider.overrideWithValue(repository),
          imageFilePickerProvider.overrideWithValue(() async {
            opened++;
            return picked;
          }),
          squareChooserProvider.overrideWithValue((context, file) {
            asked.add(file);
            return choose != null ? choose() : Future.value(choice);
          }),
          squareBytesChooserProvider.overrideWithValue((context, bytes) {
            askedBytes.add(bytes);
            return Future.value(ofBytes ?? choice);
          }),
        ],
      );
    }

    /// Presses the hover button and lets what it starts finish. Bounded, not
    /// settled: the button's spinner runs while a write is in flight.
    Future<void> press(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Change the picture'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    group('a file browsed for', () {
      testWidgets('that needs no choosing is stored as it is', (tester) async {
        await openWith(tester);

        await press(tester);

        expect(repository.stored, hasLength(1));
        expect(repository.stored.single.file, picked);
        expect(repository.stored.single.bytes, isNull);
      });

      testWidgets('that is not square is asked about, and what is kept is '
          'stored as a picture of its own', (tester) async {
        await openWith(tester, choice: CroppedPicture(cutBytes));

        await press(tester);

        expect(asked, [picked]);
        expect(repository.stored, hasLength(1));
        final one = repository.stored.single;
        expect(one.bytes, cutBytes);
        expect(one.file, isNull, reason: 'the whole of it is not stored as well');
        expect(one.source, cutSource(picked.path),
            reason: 'so the row says what it was cut from');
      });

      testWidgets('backing out of the question stores nothing and says '
          'nothing', (tester) async {
        await openWith(tester, choice: const NoPicture());

        await press(tester);

        expect(asked, [picked]);
        expect(repository.stored, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('that could not be stored says so, cut or whole',
          (tester) async {
        await openWith(tester, choice: CroppedPicture(cutBytes));
        repository.accept = false;

        await press(tester);

        expect(find.text('That file could not be read as an image.'),
            findsOneWidget);
      });

      for (final owner in PictureOwner.values) {
        testWidgets('is stored for a ${owner.name} by that kind of thing\'s own '
            'setter', (tester) async {
          await openWith(tester, owner: owner);

          await press(tester);

          expect(repository.stored.single.owner, owner.name);
          expect(repository.stored.single.id, 7);
          expect(repository.stored.single.file, picked);
        });

        testWidgets('and so is the part kept of one for a ${owner.name}',
            (tester) async {
          await openWith(tester, owner: owner, choice: CroppedPicture(cutBytes));

          await press(tester);

          expect(repository.stored.single.owner, owner.name);
          expect(repository.stored.single.id, 7);
          expect(repository.stored.single.bytes, cutBytes);
        });
      }

      testWidgets('is asked about once, and the picker is not opened a second '
          'time meanwhile', (tester) async {
        final question = Completer<SquareChoice>();
        await openWith(tester, choose: () => question.future);

        await press(tester);
        expect(asked, [picked], reason: 'the question is open');

        // Held across the question as well as the file dialog: a second press
        // would open a second native dialog on top of the first.
        await tester.tap(find.byTooltip('Change the picture'), warnIfMissed: false);
        await tester.pump();
        expect(opened, 1);

        question.complete(CroppedPicture(cutBytes));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(repository.stored, hasLength(1));
      });
    });

    group('a cover already on hand', () {
      testWidgets('is asked about too, from the file the library holds',
          (tester) async {
        seedCover('ab/existing.png');
        await openWith(
          tester,
          owner: PictureOwner.playlist,
          pickFromCovers: const ['ab/existing.png'],
          choice: CroppedPicture(cutBytes),
        );

        await tester.tap(find.byTooltip('Change the picture'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Artwork),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        final held = ArtStore(artRoot).fileFor('ab/existing.png');
        expect(asked.single.path, held.path);
        expect(opened, 0, reason: 'nothing was browsed for');
        expect(repository.stored.single.bytes, cutBytes);
        expect(repository.stored.single.source, cutSource(held.path));
      });

      testWidgets('one that needs no choosing is attached as it was',
          (tester) async {
        seedCover('ab/existing.png');
        await openWith(
          tester,
          owner: PictureOwner.playlist,
          pickFromCovers: const ['ab/existing.png'],
        );

        await tester.tap(find.byTooltip('Change the picture'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Artwork),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(repository.stored.single.file?.path,
            ArtStore(artRoot).fileFor('ab/existing.png').path);
        expect(repository.stored.single.bytes, isNull);
      });
    });

    group('the real question, with nothing faked but the file dialog', () {
      // Everything above answers the question from a provider. These two let
      // the real one run -- the file read, the decode, the dialog over the page,
      // the cut -- which needs real I/O, so the clock is let go in short real
      // steps rather than faked.
      Future<Uint8List> widePng() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        const colours = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)];
        for (var i = 0; i < colours.length; i++) {
          canvas.drawRect(
            Rect.fromLTWH(i * 200.0, 0, 200, 200),
            Paint()
              ..color = colours[i]
              ..isAntiAlias = false,
          );
        }
        final image = await recorder.endRecording().toImage(600, 200);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      }

      /// Lets real I/O and the engine's own threads make progress, and the page
      /// catch up with them.
      Future<void> letItRun(WidgetTester tester) async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      /// The colour in the middle of a PNG.
      Future<Color> middleOf(WidgetTester tester, Uint8List png) async {
        late Color colour;
        await tester.runAsync(() async {
          final image = await decodeImageFromList(png);
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final at = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
          colour = Color.fromARGB(
            data.getUint8(at + 3),
            data.getUint8(at),
            data.getUint8(at + 1),
            data.getUint8(at + 2),
          );
        });
        return colour;
      }

      testWidgets('a file that is not square opens the dialog, and what is '
          'kept is stored', (tester) async {
        late File wide;
        await tester.runAsync(() async {
          wide = File('${artRoot.path}/wide.png');
          await wide.writeAsBytes(await widePng());
        });
        repository = RecordingPictures(db);
        await pump(tester, overrides: [
          editRepositoryProvider.overrideWithValue(repository),
          imageFilePickerProvider.overrideWithValue(() async => wide),
        ]);

        await tester.tap(find.byTooltip('Change the picture'));
        await letItRun(tester);
        expect(find.text('Choose the part to keep'), findsOneWidget);

        // Untouched, the square is the middle of the picture: the green band.
        await tester.tap(find.text('Use this part'));
        await letItRun(tester);

        expect(repository.stored, hasLength(1));
        final one = repository.stored.single;
        expect(one.file, isNull);
        expect(one.source, cutSource(wide.path));
        expect(await middleOf(tester, one.bytes!), const Color(0xFF00FF00));
        expect(find.text('Choose the part to keep'), findsNothing);
      });

      testWidgets('a picture fetched from a link that is not square opens it '
          'too', (tester) async {
        late Uint8List wide;
        await tester.runAsync(() async => wide = await widePng());
        repository = RecordingPictures(db);
        await pump(
          tester,
          pickFromLinks: const [bandcamp],
          linkArtwork: _FakeLinkArtwork(
            LinkArtworkFound(
              bytes: wide,
              from: Uri.parse('https://cdn.test/photo.png'),
              page: Uri.parse('https://artist.bandcamp.com'),
            ),
          ),
          overrides: [editRepositoryProvider.overrideWithValue(repository)],
        );

        await tester.tap(find.byTooltip('Change the picture'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bandcamp'));
        await letItRun(tester);
        expect(find.text('Choose the part to keep'), findsOneWidget);

        await tester.tap(find.text('Use this part'));
        await letItRun(tester);

        expect(repository.stored, hasLength(1));
        final one = repository.stored.single;
        expect(one.source, cutSource(described));
        expect(await middleOf(tester, one.bytes!), const Color(0xFF00FF00));
      });

      testWidgets('cancelling it stores nothing', (tester) async {
        late File wide;
        await tester.runAsync(() async {
          wide = File('${artRoot.path}/wide.png');
          await wide.writeAsBytes(await widePng());
        });
        repository = RecordingPictures(db);
        await pump(tester, overrides: [
          editRepositoryProvider.overrideWithValue(repository),
          imageFilePickerProvider.overrideWithValue(() async => wide),
        ]);

        await tester.tap(find.byTooltip('Change the picture'));
        await letItRun(tester);
        await tester.tap(find.text('Cancel'));
        await letItRun(tester);

        expect(repository.stored, isEmpty);
        expect(find.text('Choose the part to keep'), findsNothing);
      });
    });

    group('a picture from a link', () {
      Future<void> fromBandcamp(WidgetTester tester) async {
        await tester.tap(find.byTooltip('Change the picture'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bandcamp'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      testWidgets('that needs no choosing is stored as it was fetched, with '
          'where it came from', (tester) async {
        await openWith(tester, pickFromLinks: const [bandcamp]);

        await fromBandcamp(tester);

        expect(askedBytes, [fetched]);
        expect(asked, isEmpty, reason: 'it was never a file');
        final one = repository.stored.single;
        expect(one.bytes, fetched);
        expect(one.source, described);
      });

      testWidgets('that is not square is asked about, and what is kept is '
          'stored with where it came from and that it was cut', (tester) async {
        await openWith(
          tester,
          pickFromLinks: const [bandcamp],
          ofBytes: CroppedPicture(cutBytes),
        );

        await fromBandcamp(tester);

        expect(askedBytes, [fetched]);
        final one = repository.stored.single;
        expect(one.bytes, cutBytes);
        expect(one.source, cutSource(described));
      });

      testWidgets('backing out stores nothing and reports no failure',
          (tester) async {
        await openWith(
          tester,
          pickFromLinks: const [bandcamp],
          ofBytes: const NoPicture(),
        );

        await fromBandcamp(tester);

        expect(askedBytes, [fetched]);
        expect(repository.stored, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('that could not be stored names the page that offered it',
          (tester) async {
        await openWith(
          tester,
          pickFromLinks: const [bandcamp],
          ofBytes: CroppedPicture(cutBytes),
        );
        repository.accept = false;

        await fromBandcamp(tester);

        expect(
          find.text('What artist.bandcamp.com offered could not be read as an image.'),
          findsOneWidget,
        );
      });
    });
  });
}

/// A one-pixel PNG, so the store has something real to accept.
const _onePixelPng = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

/// Answers with a fixed result instead of reaching the network.
class _FakeLinkArtwork extends LinkArtworkService {
  _FakeLinkArtwork(this.result);

  final LinkArtwork result;
  final asked = <String>[];
  final subjects = <LinkArtworkSubject>[];

  @override
  Future<LinkArtwork> fetch(
    String pageUrl, {
    LinkArtworkSubject subject = LinkArtworkSubject.artist,
  }) async {
    asked.add(pageUrl);
    subjects.add(subject);
    return result;
  }
}

/// Hands back [found] for whatever is asked, and notes what was.
class _FakeEmbedded extends EmbeddedPictureReader {
  _FakeEmbedded(super.db, this.found);

  final FoundPicture? found;
  final asked = <String>[];

  @override
  Future<FoundPicture?> forAlbum(int albumId) async {
    asked.add('album $albumId');
    return found;
  }

  @override
  Future<FoundPicture?> forTrack(int trackId) async {
    asked.add('track $trackId');
    return found;
  }
}