import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/features/edit/artwork_chain_section.dart';
import 'package:marmelade/features/edit/crop_picture.dart';
import 'package:marmelade/features/edit/picture_section.dart' show imageFilePickerProvider;
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/widgets/expandable_artwork.dart';

import '../support/recording_pictures.dart';

/// The track editor's picture section: three cards for `v_track_artwork`'s
/// own fallback (artist, then album, then track -- the order the cascade
/// itself is overridden in), with the stage that actually wins highlighted.
/// A small hover button on each: open_in_new for the album and the artist
/// (what tapping their card does too), edit for the track, which goes straight
/// to the file picker. Tapping the track's card opens its picture big, with
/// Change, Crop and Remove under it, as the detail pages do.
void main() {
  late Directory artRoot;

  setUp(() {
    artRoot = Directory.systemTemp.createTempSync('marmelade_chain_art_');
  });

  tearDown(() {
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  Widget wrap(
    Widget child, {
    required TrackArtworkChain? chain,
    List<Override> overrides = const [],
  }) {
    return ProviderScope(
      overrides: [
        artStoreProvider.overrideWithValue(ArtStore(artRoot)),
        trackArtworkChainProvider.overrideWith((ref, id) => Stream.value(chain)),
        ...overrides,
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    );
  }

  Future<void> pump(WidgetTester tester, Widget widget) async {
    // A blank frame first, so a second pumpWidget in the same test (the
    // fall-through case) starts from nothing rather than diffing against
    // whatever tree was there a moment ago.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(widget);
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('lists the three stages left to right: artist, album, track',
      (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(
          albumId: 2,
          albumTitle: 'AD:HOUSE Winter 4',
          artistId: 3,
          artistName: 'Koiflower',
        ),
      ),
    );

    double left(String label) => tester.getTopLeft(find.text(label)).dx;
    expect(left('Artist'), lessThan(left('Album')));
    expect(left('Album'), lessThan(left('Track')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('highlights the track card when the track has its own picture',
      (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(
          trackImagePath: 'tr/ack.jpg',
          albumId: 2,
          albumTitle: 'AD:HOUSE Winter 4',
        ),
      ),
    );

    expect(
      find.text("This track has its own picture, which wins over the album "
          'and the artist.'),
      findsOneWidget,
    );
  });

  testWidgets(
      'falls through to the album, then the artist, exactly like the app '
      'does', (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(
          albumId: 2,
          albumTitle: 'AD:HOUSE Winter 4',
          albumImagePath: 'al/bum.jpg',
        ),
      ),
    );
    expect(
      find.text("This track has no picture of its own, so the album's is "
          'shown.'),
      findsOneWidget,
    );

    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(
          artistId: 3,
          artistName: 'Koiflower',
          artistImagePath: 'ar/tist.jpg',
        ),
      ),
    );
    expect(
      find.text("Neither this track nor its album has a picture, so the "
          "artist's is shown."),
      findsOneWidget,
    );
  });

  testWidgets('the album card opens the album it names', (tester) async {
    int? opened;
    await pump(
      tester,
      wrap(
        TrackArtworkChainSection(
          trackId: 1,
          trackTitle: 'Feel Right',
          onOpenAlbum: (id) => opened = id,
        ),
        chain: const TrackArtworkChain(
          albumId: 2,
          albumTitle: 'AD:HOUSE Winter 4',
        ),
      ),
    );

    await tester.tap(find.text('AD:HOUSE Winter 4'));
    await tester.pump();
    expect(opened, 2);
  });

  testWidgets('the artist card opens the artist it names', (tester) async {
    int? opened;
    await pump(
      tester,
      wrap(
        TrackArtworkChainSection(
          trackId: 1,
          trackTitle: 'Feel Right',
          onOpenArtist: (id) => opened = id,
        ),
        chain: const TrackArtworkChain(artistId: 3, artistName: 'Koiflower'),
      ),
    );

    await tester.tap(find.text('Koiflower'));
    await tester.pump();
    expect(opened, 3);
  });

  testWidgets('a track with no album at all offers nothing to tap there',
      (tester) async {
    var tapped = false;
    await pump(
      tester,
      wrap(
        TrackArtworkChainSection(
          trackId: 1,
          trackTitle: 'Feel Right',
          onOpenAlbum: (_) => tapped = true,
        ),
        chain: const TrackArtworkChain(),
      ),
    );

    // No album name to find, but the card's dash placeholder must not crash
    // or somehow still be tappable.
    await tester.tap(find.text('Album'));
    await tester.pump();
    expect(tapped, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the track card is always tappable, even with no picture yet',
      (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(),
      ),
    );

    // Not actually tapped: that would reach the real file picker, a native
    // dialog a widget test cannot drive. Checking the InkWell itself is
    // wired is what is actually being asked here -- that the card never
    // goes dead just because nothing has been chosen yet.
    final inkWell = tester.widget<InkWell>(
      find.ancestor(of: find.text('Track'), matching: find.byType(InkWell)),
    );
    expect(inkWell.onTap, isNotNull);
  });

  testWidgets(
      'the hover button is open_in_new for album and artist, edit for the '
      'track', (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(
          albumId: 2,
          albumTitle: 'AD:HOUSE Winter 4',
          artistId: 3,
          artistName: 'Koiflower',
        ),
      ),
    );

    expect(find.byIcon(Icons.open_in_new), findsNWidgets(2));
    expect(find.byIcon(Icons.edit), findsOneWidget);
  });

  testWidgets('the hover button stays out of the way until hovered',
      (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(),
      ),
    );

    // Icons.edit only ever appears once, on the track card, so this does
    // not have the album and the artist card's shared open_in_new icon to
    // tell apart.
    double editOpacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byIcon(Icons.edit),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;

    expect(editOpacity(), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Track')));
    await tester.pumpAndSettle();

    expect(editOpacity(), 1);
  });

  testWidgets(
      'the track card offers to remove its picture only when it has one',
      (tester) async {
    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(),
      ),
    );
    expect(find.byIcon(Icons.delete_outline), findsNothing);

    await pump(
      tester,
      wrap(
        const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
        chain: const TrackArtworkChain(trackImagePath: 'tr/ack.jpg'),
      ),
    );
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
  });

  testWidgets(
      'removing the track\'s picture reaches the database, the way '
      '"Instant Reaction" by Xtrullor -- a track with its own picture over '
      "its album's -- needed to be clearable", (tester) async {
    final db = MarmeladeDatabase.memory();
    addTearDown(db.close);
    await db.customSelect('SELECT 1').get();
    final imageId = await db.into(db.images).insert(
          ImagesCompanion.insert(
            sha256: 'hash',
            kind: ImageKind.embedded,
            mimeType: 'image/jpeg',
            byteSize: 100,
            storedPath: 'tr/ack.jpg',
          ),
        );
    final trackId = await db.into(db.tracks).insert(
          TracksCompanion.insert(
            title: 'Instant Reaction',
            nameKey: 'instant reaction',
            imageId: Value(imageId),
          ),
        );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          // Only the card's own display is faked; the delete button still
          // reaches the real repository and the real database above.
          trackArtworkChainProvider.overrideWith(
            (ref, id) => Stream.value(
              const TrackArtworkChain(trackImagePath: 'tr/ack.jpg'),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: TrackArtworkChainSection(
              trackId: trackId,
              trackTitle: 'Instant Reaction',
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Instant Reaction')));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();

    final row = await db.customSelect(
      'SELECT image_id FROM tracks WHERE id = ?1',
      variables: [Variable(trackId)],
    ).getSingle();
    expect(row.read<int?>('image_id'), isNull);
  });

  group('choosing the track\'s own picture', () {
    // The file dialog, the question and the repository are answered without a
    // screen: what is checked is that the card asks which part of a picture that
    // is not square to keep, and then asks for the right thing to be stored.
    final picked = File('/pictures/wide.png');
    final cutBytes = Uint8List.fromList([4, 5, 6]);
    late MarmeladeDatabase db;
    late RecordingPictures repository;
    final asked = <File>[];
    var opened = 0;

    setUp(() async {
      db = MarmeladeDatabase.memory();
      await db.customSelect('SELECT 1').get();
      repository = RecordingPictures(db);
      asked.clear();
      opened = 0;
    });

    tearDown(() => db.close());

    Future<void> openWith(
      WidgetTester tester, {
      SquareChoice choice = const WholePicture(),
      Future<SquareChoice> Function()? choose,
      Future<File?> Function()? picker,
    }) =>
        pump(
          tester,
          wrap(
            const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
            chain: const TrackArtworkChain(),
            overrides: [
              editRepositoryProvider.overrideWithValue(repository),
              imageFilePickerProvider.overrideWithValue(
                picker ??
                    () async {
                      opened++;
                      return picked;
                    },
              ),
              squareChooserProvider.overrideWithValue((context, file) {
                asked.add(file);
                return choose != null ? choose() : Future.value(choice);
              }),
            ],
          ),
        );

    /// Taps the track card's edit button, which is what opens the file dialog.
    Future<void> choose(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();
    }

    testWidgets('one that needs no choosing is stored as it is', (tester) async {
      await openWith(tester);

      await choose(tester);

      expect(repository.stored, hasLength(1));
      final one = repository.stored.single;
      expect(one.owner, 'track');
      expect(one.id, 1);
      expect(one.file, picked);
      expect(one.bytes, isNull);
    });

    testWidgets('one that is not square is asked about, and what is kept is '
        'stored as a picture of its own', (tester) async {
      await openWith(tester, choice: CroppedPicture(cutBytes));

      await choose(tester);

      expect(asked, [picked]);
      expect(repository.stored, hasLength(1));
      final one = repository.stored.single;
      expect(one.owner, 'track');
      expect(one.bytes, cutBytes);
      expect(one.file, isNull);
      expect(one.source, cutSource(picked.path));
    });

    testWidgets('backing out of the question stores nothing and says nothing',
        (tester) async {
      await openWith(tester, choice: const NoPicture());

      await choose(tester);

      expect(asked, [picked]);
      expect(repository.stored, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('not choosing a file asks nothing at all', (tester) async {
      await openWith(tester, picker: () async => null);

      await choose(tester);

      expect(asked, isEmpty);
      expect(repository.stored, isEmpty);
    });

    testWidgets('a picture that cannot be stored says so, cut or whole',
        (tester) async {
      await openWith(tester, choice: CroppedPicture(cutBytes));
      repository.accept = false;

      await choose(tester);

      expect(find.text('That file could not be read as an image.'),
          findsOneWidget);
    });

    testWidgets('a second tap while the question is open opens no second file '
        'dialog', (tester) async {
      final question = Completer<SquareChoice>();
      await openWith(tester, choose: () => question.future);

      await tester.tap(find.byIcon(Icons.edit));
      await tester.pump();
      expect(asked, [picked], reason: 'the question is open');

      await tester.tap(find.byIcon(Icons.edit), warnIfMissed: false);
      await tester.pump();
      expect(opened, 1);

      question.complete(CroppedPicture(cutBytes));
      await tester.pumpAndSettle();
      expect(repository.stored, hasLength(1));
    });
  });

  group('the track card opens its picture big', () {
    late MarmeladeDatabase db;
    late RecordingPictures repository;

    setUp(() async {
      db = MarmeladeDatabase.memory();
      await db.customSelect('SELECT 1').get();
      repository = RecordingPictures(db);
    });

    tearDown(() => db.close());

    Future<void> open(WidgetTester tester, {String? picture}) => pump(
          tester,
          wrap(
            const TrackArtworkChainSection(trackId: 1, trackTitle: 'Feel Right'),
            chain: TrackArtworkChain(
              trackImagePath: picture,
              albumId: 2,
              albumTitle: 'AD:HOUSE Winter 4',
            ),
            overrides: [editRepositoryProvider.overrideWithValue(repository)],
          ),
        );

    /// What the preview's "..." menu offers, opened and read.
    Future<List<String>> menuItems(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('picture-more')));
      await tester.pumpAndSettle();
      return [
        for (final tile in tester.widgetList<ListTile>(find.descendant(
            of: find.byType(PopupMenuItem<VoidCallback>),
            matching: find.byType(ListTile))))
          (tile.title! as Text).data!,
      ];
    }

    testWidgets('a click on the card opens the preview, with Crop and Remove '
        'for the picture it has', (tester) async {
      await open(tester, picture: 'tr/ack.jpg');

      await tester.tap(find.text('Feel Right'));
      await tester.pumpAndSettle();

      expect(find.text('Change the picture'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(await menuItems(tester), [
        'Read from the music file',
        'Crop the picture',
        'Remove it',
      ]);
      expect(repository.stored, isEmpty, reason: 'no file dialog was opened');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a click on the picture itself opens it too', (tester) async {
      await open(tester, picture: 'tr/ack.jpg');

      await tester.tap(find.byType(ExpandableArtwork));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Close'), findsOneWidget);
    });

    testWidgets('with no picture of its own, nothing to crop or remove',
        (tester) async {
      await open(tester);

      await tester.tap(find.text('Feel Right'));
      await tester.pumpAndSettle();

      expect(find.text('Change the picture'), findsOneWidget);
      expect(await menuItems(tester), ['Read from the music file']);
    });

    testWidgets('Remove, once confirmed, takes the track\'s picture off',
        (tester) async {
      await open(tester, picture: 'tr/ack.jpg');

      await tester.tap(find.text('Feel Right'));
      await tester.pumpAndSettle();
      await menuItems(tester);
      await tester.tap(find.text('Remove it'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(repository.cleared, [(owner: 'track', id: 1)]);
      expect(find.byTooltip('Close'), findsNothing);
    });

    testWidgets('the card keeps no hover button of the preview\'s own: the '
        'edit and delete buttons are the only ones', (tester) async {
      await open(tester, picture: 'tr/ack.jpg');

      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.edit), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    });
  });
}
