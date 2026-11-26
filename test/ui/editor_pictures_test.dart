import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/features/edit/album_editor_view.dart';
import 'package:marmelade/features/edit/artist_editor_view.dart';
import 'package:marmelade/features/edit/copyright_editor_view.dart';
import 'package:marmelade/features/edit/crop_picture.dart';
import 'package:marmelade/features/edit/editor_save_state.dart';
import 'package:marmelade/features/edit/picture_section.dart' show imageFilePickerProvider;
import 'package:marmelade/services/art/art_store.dart';

import '../support/recording_pictures.dart';

/// What the editors do with a picture chosen in their Picture card.
///
/// The card itself -- the file dialog, the question about which part of a
/// picture that is not square to keep -- is covered in picture_section_test.dart.
/// What each editor has to get right is smaller and easier to break: that a
/// whole picture and a cut one reach *its own* kind of setter, for *its own*
/// row, with the source the image row will say.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late RecordingPictures repository;

  final picked = File('/pictures/wide.png');
  final cutBytes = Uint8List.fromList([1, 2, 3]);

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_editor_pictures_');
    repository = RecordingPictures(db);
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  /// The seams every editor's picture card reads, answering with [choice].
  List<Override> seams(SquareChoice choice) => [
        databaseProvider.overrideWithValue(db),
        artStoreProvider.overrideWithValue(ArtStore(artRoot)),
        editRepositoryProvider.overrideWithValue(repository),
        imageFilePickerProvider.overrideWithValue(() async => picked),
        squareChooserProvider.overrideWithValue((context, file) async => choice),
      ];

  Future<void> open(
    WidgetTester tester,
    Widget editor,
    List<Override> overrides,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(home: Scaffold(body: editor)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> choose(WidgetTester tester) async {
    await tester.tap(find.text('Choose a picture'));
    await tester.pumpAndSettle();
  }

  /// The artist's picture is a picture and a button, Modify, that goes straight
  /// to the file picker.
  Future<void> modify(WidgetTester tester) async {
    await tester.tap(find.text('Modify'));
    await tester.pumpAndSettle();
  }

  group('the artist editor', () {
    const edit = ArtistEdit(
      id: 3,
      name: 'Koiflower',
      kind: ArtistKind.person,
      neverSplit: false,
      isVerified: false,
      trackCount: 3,
      aliases: [],
      members: [],
      memberOf: [],
    );

    Future<void> openArtist(WidgetTester tester, SquareChoice choice) => open(
          tester,
          ArtistEditorView(artistId: 3, onBack: () {}, saveState: EditorSaveState()),
          [
            ...seams(choice),
            artistEditProvider.overrideWith((ref, id) => Stream.value(edit)),
          ],
        );

    testWidgets('stores a whole picture for the artist', (tester) async {
      await openArtist(tester, const WholePicture());

      await modify(tester);

      expect(repository.stored, hasLength(1));
      expect(repository.stored.single.owner, 'artist');
      expect(repository.stored.single.id, 3);
      expect(repository.stored.single.file, picked);
    });

    testWidgets('stores the part that was kept, as the artist\'s own picture',
        (tester) async {
      await openArtist(tester, CroppedPicture(cutBytes));

      await modify(tester);

      expect(repository.stored, hasLength(1));
      final one = repository.stored.single;
      expect(one.owner, 'artist');
      expect(one.id, 3);
      expect(one.bytes, cutBytes);
      expect(one.file, isNull);
      expect(one.source, cutSource(picked.path));
    });

    testWidgets('stores nothing when the person backs out', (tester) async {
      await openArtist(tester, const NoPicture());

      await modify(tester);

      expect(repository.stored, isEmpty);
    });
  });

  group('the album editor', () {
    const edit = AlbumEdit(
      id: 5,
      title: 'AD:HOUSE Winter 4',
      isVariousArtists: false,
      isVerified: false,
      trackCount: 18,
      releaseYear: 2024,
      albumArtistId: 7,
      albumArtistName: 'Diverse System',
      aliases: [],
    );

    Future<void> openAlbum(WidgetTester tester, SquareChoice choice) => open(
          tester,
          AlbumEditorView(albumId: 5, onBack: () {}, saveState: EditorSaveState()),
          [
            ...seams(choice),
            albumEditProvider.overrideWith((ref, id) => Stream.value(edit)),
          ],
        );

    testWidgets('stores a whole picture for the album', (tester) async {
      await openAlbum(tester, const WholePicture());

      await choose(tester);

      expect(repository.stored, hasLength(1));
      expect(repository.stored.single.owner, 'album');
      expect(repository.stored.single.id, 5);
      expect(repository.stored.single.file, picked);
    });

    testWidgets('stores the part that was kept, as the album\'s own picture',
        (tester) async {
      await openAlbum(tester, CroppedPicture(cutBytes));

      await choose(tester);

      expect(repository.stored, hasLength(1));
      final one = repository.stored.single;
      expect(one.owner, 'album');
      expect(one.id, 5);
      expect(one.bytes, cutBytes);
      expect(one.file, isNull);
      expect(one.source, cutSource(picked.path));
    });

    testWidgets('stores nothing when the person backs out', (tester) async {
      await openAlbum(tester, const NoPicture());

      await choose(tester);

      expect(repository.stored, isEmpty);
    });
  });

  group('the copyright editor', () {
    const edit = CopyrightEdit(
      id: 40,
      name: 'Puella Magi Madoka Magica',
      aliases: [],
      characters: [],
    );

    Future<void> openCopyright(WidgetTester tester, SquareChoice choice) => open(
          tester,
          CopyrightEditorView(
            copyrightId: 40,
            onBack: () {},
            saveState: EditorSaveState(),
          ),
          [
            ...seams(choice),
            copyrightRepositoryProvider.overrideWithValue(
              CopyrightRepository(db: db, searchIndexer: SearchIndexer(db)),
            ),
            copyrightEditProvider(40).overrideWith((ref) => Stream.value(edit)),
          ],
        );

    testWidgets('stores a whole picture for the copyright', (tester) async {
      await openCopyright(tester, const WholePicture());

      await choose(tester);

      expect(repository.stored, hasLength(1));
      expect(repository.stored.single.owner, 'copyright');
      expect(repository.stored.single.id, 40);
      expect(repository.stored.single.file, picked);
    });

    testWidgets('stores the part that was kept, as the copyright\'s own '
        'picture', (tester) async {
      await openCopyright(tester, CroppedPicture(cutBytes));

      await choose(tester);

      expect(repository.stored, hasLength(1));
      final one = repository.stored.single;
      expect(one.owner, 'copyright');
      expect(one.id, 40);
      expect(one.bytes, cutBytes);
      expect(one.file, isNull);
      expect(one.source, cutSource(picked.path));
    });

    testWidgets('stores nothing when the person backs out', (tester) async {
      await openCopyright(tester, const NoPicture());

      await choose(tester);

      expect(repository.stored, isEmpty);
    });
  });
}
