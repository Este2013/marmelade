import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/empty_albums_repository.dart';
import 'package:marmelade/data/repositories/library_warnings.dart';
import 'package:marmelade/data/repositories/lost_songs_repository.dart';
import 'package:marmelade/data/repositories/missing_files_repository.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/features/settings/handle_warnings_section.dart';
import 'package:marmelade/services/art/art_store.dart';

/// Where the warning at the top of the app sends you: what is wrong with the
/// library, and the choices for each thing.
///
/// What matters is the choices being the right ones for the thing, the words
/// saying what each will do before it is done, and the section being absent --
/// not merely empty -- the day there is nothing to say.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_warnings_');
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  EmptyAlbum empty(
    int id,
    String title, {
    String? artist,
    int? year,
    int aliases = 0,
    int tags = 0,
    String? image,
    bool favourite = false,
  }) =>
      EmptyAlbum(
        id: id,
        title: title,
        artistName: artist,
        releaseYear: year,
        aliases: aliases,
        tags: tags,
        imagePath: image,
        isFavorite: favourite,
      );

  /// The section drawn from fixed answers, which is all a test of how it reads
  /// needs -- and which keeps live drift queries out of it.
  Future<void> pumpFixed(
    WidgetTester tester, {
    List<EmptyAlbum> albums = const [],
    int ignored = 0,
    MissingSummary missing = MissingSummary.none,
    List<LostSong> lost = const [],
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          emptyAlbumsProvider.overrideWith(
            (ref) => Stream.value(EmptyAlbums(albums: albums, ignored: ignored)),
          ),
          missingSummaryProvider.overrideWith((ref) => Stream.value(missing)),
          lostSongsProvider.overrideWith((ref) => Stream.value(lost)),
          isIndexingProvider.overrideWithValue(false),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: HandleWarningsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('songs that can be linked again come before the missing files', (tester) async {
    const missing = MissingSummary(tracks: 2, albums: 0, files: 2);
    await pumpFixed(tester, missing: missing, lost: const [
      LostSong(id: 1, title: 'One More Time', foundId: 2),
      LostSong(id: 3, title: 'Voyager', foundId: 4),
    ]);
    await tester.pump();
    expect(find.text('2 songs to link again'), findsOneWidget);
    expect(find.text('Fix them all'), findsOneWidget);
    // Removing the missing ones would throw away what this brings back.
    expect(find.text('Remove them from the library'), findsNothing);

    await tester.tap(find.text('Show the songs'));
    await tester.pumpAndSettle();
    expect(find.text('Voyager'), findsOneWidget);
  });

  group('the words', () {
    test('the warning at launch names only what is wrong', () {
      expect(
        describeWarnings(LibraryWarnings(emptyAlbums: [empty(1, 'A')])),
        'Your library has 1 empty album.',
      );
      expect(
        describeWarnings(const LibraryWarnings(
          missing: MissingSummary(tracks: 12, albums: 0, files: 12),
        )),
        'Your library has 12 songs missing their files.',
      );
      expect(
        describeWarnings(LibraryWarnings(
          emptyAlbums: [empty(1, 'A'), empty(2, 'B'), empty(3, 'C')],
          missing: const MissingSummary(tracks: 1, albums: 0, files: 1),
        )),
        'Your library has 3 empty albums and 1 song missing its file.',
      );
    });

    test('what an album carries is a sentence, or nothing', () {
      expect(describeCarried(empty(1, 'A')), isNull);
      expect(describeCarried(empty(1, 'A', aliases: 1)), '1 other title');
      expect(
        describeCarried(empty(1, 'A', aliases: 2, tags: 1, image: 'a.jpg')),
        '2 other titles, 1 tag and a picture',
      );
      expect(describeCarried(empty(1, 'A', favourite: true)), 'a heart');
    });
  });

  group('when there is nothing to say', () {
    testWidgets('it is not there at all', (tester) async {
      await pumpFixed(tester);

      expect(find.text('Handle warnings'), findsNothing);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('unless some were put aside, which it says quietly',
        (tester) async {
      await pumpFixed(tester, ignored: 2);

      expect(find.text('Handle warnings'), findsOneWidget);
      expect(find.text('Nothing needs your attention'), findsOneWidget);
      expect(find.text('Ignoring 2 empty albums.'), findsOneWidget);
      expect(find.text('Stop ignoring'), findsOneWidget);
    });
  });

  group('empty albums', () {
    testWidgets('are counted, named, and say what each carries',
        (tester) async {
      await pumpFixed(tester, albums: [
        empty(1, 'Antenna', artist: 'PinocchioP', year: 2013, aliases: 2, image: 'a.jpg'),
        empty(2, 'Bare'),
      ]);

      expect(find.text('Handle warnings'), findsOneWidget);
      expect(find.text('2 empty albums'), findsOneWidget);
      expect(find.text('Antenna'), findsOneWidget);
      expect(find.text('PinocchioP · 2013'), findsOneWidget);
      expect(find.text('Carries 2 other titles and a picture.'), findsOneWidget);
      expect(find.text('Bare'), findsOneWidget);
      expect(find.text('Nothing of its own.'), findsOneWidget);
    });

    testWidgets('each has the three choices', (tester) async {
      await pumpFixed(tester, albums: [empty(1, 'A'), empty(2, 'B')]);

      expect(find.text('Ignore'), findsNWidgets(2));
      expect(find.text('Combine into another…'), findsNWidgets(2));
      expect(find.text('Delete'), findsNWidgets(2));
    });

    testWidgets('a long list shows a few, and the rest on request',
        (tester) async {
      await pumpFixed(tester, albums: [
        for (var i = 1; i <= 8; i++) empty(i, 'Album $i', tags: 1),
      ]);

      expect(find.text('Album 5'), findsOneWidget);
      expect(find.text('Album 6'), findsNothing);
      expect(find.text('Show all 8'), findsOneWidget);

      await tester.tap(find.text('Show all 8'));
      await tester.pumpAndSettle();

      // All of them are in a list of their own now, which scrolls.
      await tester.scrollUntilVisible(
        find.text('Album 8'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Album 8'), findsOneWidget);
      expect(find.text('Show fewer'), findsOneWidget);

      await tester.tap(find.text('Show fewer'));
      await tester.pumpAndSettle();

      expect(find.text('Album 6'), findsNothing);
    });

    testWidgets('can all be deleted at once -- but only those that carry '
        'nothing', (tester) async {
      await pumpFixed(tester, albums: [
        empty(1, 'Bare one'),
        empty(2, 'Bare two'),
        empty(3, 'Carrying', tags: 1),
      ]);

      expect(find.text('Delete the 2 with nothing in them'), findsOneWidget);
    });

    testWidgets('and not offered that for one', (tester) async {
      await pumpFixed(tester, albums: [empty(1, 'Bare one'), empty(2, 'Carrying', tags: 1)]);

      expect(find.textContaining('with nothing in them'), findsNothing);
    });

    testWidgets('are not mentioned when there are none, whatever else is',
        (tester) async {
      await pumpFixed(
        tester,
        missing: const MissingSummary(tracks: 3, albums: 0, files: 3),
      );

      expect(find.textContaining('empty album'), findsNothing);
      expect(find.text('Handle warnings'), findsOneWidget);
    });
  });

  group('missing files', () {
    testWidgets('are here, with the choices they always had', (tester) async {
      await pumpFixed(
        tester,
        missing: const MissingSummary(tracks: 12, albums: 1, files: 12),
      );

      expect(find.text('Handle warnings'), findsOneWidget);
      expect(find.textContaining('12 songs are missing their files'),
          findsOneWidget);
      expect(find.text('Hide them'), findsOneWidget);
      expect(find.text('Show what is missing'), findsOneWidget);
      expect(find.text('Remove them from the library'), findsOneWidget);
    });

    testWidgets('and one more, first: look again', (tester) async {
      // The usual cause is a drive that was not plugged in, and nothing looks
      // again by itself.
      await pumpFixed(
        tester,
        missing: const MissingSummary(tracks: 2, albums: 0, files: 2),
      );

      expect(find.text('Look again'), findsOneWidget);
    });

    testWidgets('sit beside empty albums, which come first', (tester) async {
      await pumpFixed(
        tester,
        albums: [empty(1, 'Antenna')],
        missing: const MissingSummary(tracks: 2, albums: 0, files: 2),
      );

      final albums = tester.getTopLeft(find.text('1 empty album')).dy;
      final files = tester.getTopLeft(find.textContaining('missing their files')).dy;
      expect(albums, lessThan(files));
    });
  });

  group('doing something about an empty album', () {
    /// This group runs against the real database, so a choice made is a choice
    /// the list then follows -- which a fixed answer cannot show. Each test ends
    /// by unmounting on purpose: drift posts a cleanup timer when a live query
    /// is cancelled, which a scope torn down by the binding afterwards would
    /// report as "a Timer is still pending".
    Future<void> pumpLive(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: HandleWarningsSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }

    Future<int> album(String title, {int? artistId, int? year}) =>
        db.into(db.albums).insert(AlbumsCompanion.insert(
              title: title,
              nameKey: normalizeKey(title),
              albumArtistId: Value(artistId),
              releaseYear: Value(year),
            ));

    Future<int> song(String title, {required int albumId}) =>
        db.into(db.tracks).insert(TracksCompanion.insert(
              title: title,
              nameKey: normalizeKey(title),
              albumId: Value(albumId),
            ));

    Future<void> alias(int albumId, String text) =>
        db.into(db.albumAliases).insert(AlbumAliasesCompanion.insert(
              albumId: albumId,
              alias: text,
              aliasKey: normalizeKey(text),
            ));

    testWidgets('ignoring it takes it off the list, and can be undone',
        (tester) async {
      await album('Antenna');
      await album('Other');
      await pumpLive(tester);
      expect(find.text('2 empty albums'), findsOneWidget);

      await tester.tap(find.text('Ignore').first);
      await tester.pumpAndSettle();

      expect(find.text('1 empty album'), findsOneWidget);
      expect(find.text('Ignoring "Antenna".'), findsOneWidget);
      expect(find.text('Ignoring 1 empty album.'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('2 empty albums'), findsOneWidget);
      expect(find.textContaining('being ignored'), findsNothing);
      await unmount(tester);
    });

    testWidgets('"Stop ignoring" brings them all back', (tester) async {
      final a = await album('A');
      await EmptyAlbumsRepository(db).ignore(a);
      await pumpLive(tester);
      expect(find.text('Nothing needs your attention'), findsOneWidget);

      await tester.tap(find.text('Stop ignoring'));
      await tester.pumpAndSettle();

      expect(find.text('1 empty album'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('deleting asks first, and says nothing is lost when that is '
        'true', (tester) async {
      await album('Bare');
      await pumpLive(tester);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete "Bare"?'), findsOneWidget);
      expect(find.textContaining('nothing is lost'), findsOneWidget);
      expect(await db.select(db.albums).get(), hasLength(1),
          reason: 'not yet');

      await tester.tap(find.widgetWithText(TextButton, 'Keep it'));
      await tester.pumpAndSettle();

      expect(await db.select(db.albums).get(), hasLength(1));
      await unmount(tester);
    });

    testWidgets('and says what goes with it when something does',
        (tester) async {
      final id = await album('Carrier');
      await alias(id, 'Other title');
      await pumpLive(tester);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.textContaining('It carries 1 other title'), findsOneWidget);
      expect(find.textContaining('combining it keeps all of that'),
          findsOneWidget);
      await unmount(tester);
    });

    testWidgets('confirming deletes it', (tester) async {
      await album('Bare');
      await album('Other');
      await pumpLive(tester);

      await tester.tap(find.text('Delete').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Deleted "Bare".'), findsOneWidget);
      expect(find.text('1 empty album'), findsOneWidget);
      expect((await db.select(db.albums).get()).single.title, 'Other');
      await unmount(tester);
    });

    testWidgets('an album that has gained songs since is left alone, and '
        'says so', (tester) async {
      final id = await album('Antenna');
      await pumpLive(tester);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      // Between asking and answering, a scan puts a song on it.
      await song('Viyella', albumId: id);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.textContaining('has songs in it now'), findsOneWidget);
      expect(await db.select(db.albums).get(), hasLength(1));
      await unmount(tester);
    });

    testWidgets('all the bare ones can go at once, the carrying one stays',
        (tester) async {
      await album('Bare one');
      await album('Bare two');
      final carrying = await album('Carrying');
      await alias(carrying, 'Other title');
      await pumpLive(tester);

      await tester.tap(find.text('Delete the 2 with nothing in them'));
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 empty albums?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Deleted 2 empty albums.'), findsOneWidget);
      expect((await db.select(db.albums).get()).single.title, 'Carrying');
      await unmount(tester);
    });

    testWidgets('the ... menu ignores them all, and one Undo brings back only '
        'those', (tester) async {
      final before = await album('Ignored earlier');
      await EmptyAlbumsRepository(db).ignore(before);
      await album('A');
      await album('B');
      await pumpLive(tester);
      expect(find.text('2 empty albums'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ignore all'));
      await tester.pumpAndSettle();

      expect(find.text('Ignoring 2 empty albums.'), findsOneWidget);
      expect(find.text('Ignoring 3 empty albums.'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('2 empty albums'), findsOneWidget);
      expect(find.text('Ignoring 1 empty album.'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the ... menu deletes them all, and says what the ones that '
        'carry something lose', (tester) async {
      await album('Bare');
      final carrying = await album('Carrying');
      await alias(carrying, 'Other title');
      await pumpLive(tester);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete all'));
      await tester.pumpAndSettle();

      expect(find.text('Delete 2 empty albums?'), findsOneWidget);
      expect(find.textContaining('1 of them carries things'), findsOneWidget);
      expect(find.textContaining('Carrying -- 1 other title'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete all 2'));
      await tester.pumpAndSettle();

      expect(await db.select(db.albums).get(), isEmpty);
      await unmount(tester);
    });

    testWidgets('cancelling delete all leaves everything', (tester) async {
      await album('A');
      await album('B');
      await pumpLive(tester);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep them'));
      await tester.pumpAndSettle();

      expect(await db.select(db.albums).get(), hasLength(2));
      await unmount(tester);
    });

    testWidgets('the ... menu on missing files ignores them, and Undo brings '
        'them back', (tester) async {
      final folder = await db
          .into(db.libraryFolders)
          .insert(LibraryFoldersCompanion.insert(path: r'C:\Music'));
      for (final title in ['Viyella', 'Ascension']) {
        final id = await song(title, albumId: await album('Has songs $title'));
        await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
              folderId: folder,
              relativePath: '$title.flac',
              fileName: '$title.flac',
              extension: 'flac',
              sizeBytes: 5,
              modifiedAt: DateTime.utc(2026),
              trackId: Value(id),
              status: const Value(FileStatus.missing),
            ));
      }
      await pumpLive(tester);
      expect(find.textContaining('2 songs are missing their files'),
          findsOneWidget);

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ignore all'));
      await tester.pumpAndSettle();

      expect(find.textContaining('are missing their files'), findsNothing);
      expect(find.text('Ignoring 2 songs missing their files.'),
          findsWidgets);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.textContaining('2 songs are missing their files'),
          findsOneWidget);
      await unmount(tester);
    });

    testWidgets('combining offers the best match first, and does nothing '
        'until one is chosen', (tester) async {
      final target = await album('The Shimmering Voyage Vol. 2');
      await song('One', albumId: target);
      final far = await album('Something Else Entirely');
      await song('Two', albumId: far);
      await album('The Shimmering Voyage');
      await pumpLive(tester);

      await tester.tap(find.text('Combine into another…'));
      await tester.pumpAndSettle();

      expect(find.text('Combine "The Shimmering Voyage" into…'), findsOneWidget);
      expect(find.text('Best match'), findsOneWidget);
      expect(find.text('The Shimmering Voyage Vol. 2'), findsOneWidget);
      expect(find.text('Something Else Entirely'), findsNothing,
          reason: 'nothing like it, so not offered');
      expect(
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Combine')).onPressed,
        isNull,
        reason: 'nothing chosen yet',
      );
      await unmount(tester);
    });

    testWidgets('choosing one and combining folds the album into it',
        (tester) async {
      final target = await album('The Shimmering Voyage Vol. 2');
      await song('One', albumId: target);
      final left = await album('The Shimmering Voyage');
      await alias(left, 'Voyage of Shimmers');
      await pumpLive(tester);

      await tester.tap(find.text('Combine into another…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('The Shimmering Voyage Vol. 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Combine'));
      await tester.pumpAndSettle();

      expect(
        find.text('Combined "The Shimmering Voyage" into "The Shimmering Voyage Vol. 2".'),
        findsOneWidget,
      );
      final albums = await db.select(db.albums).get();
      expect(albums.map((a) => a.id), [target]);
      final names = (await db.select(db.albumAliases).get()).map((a) => a.alias);
      expect(names, containsAll(['Voyage of Shimmers', 'The Shimmering Voyage']));
      await unmount(tester);
    });

    testWidgets('says plainly when nothing looks like it, and a search finds '
        'what the suggestions did not', (tester) async {
      final unrelated = await album('Completely Unrelated Title');
      await song('One', albumId: unrelated);
      await album('Antenna');
      await SearchIndexer(db).rebuildAll();
      await pumpLive(tester);

      await tester.tap(find.text('Combine into another…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No album looks much like this one'),
          findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Unrelated');
      await tester.pumpAndSettle();

      expect(find.text('Results'), findsOneWidget);
      expect(find.text('Completely Unrelated Title'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('cancelling leaves everything as it was', (tester) async {
      final target = await album('Antenna Deluxe');
      await song('One', albumId: target);
      await album('Antenna');
      await pumpLive(tester);

      await tester.tap(find.text('Combine into another…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Antenna Deluxe'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(await db.select(db.albums).get(), hasLength(2));
      expect(await db.select(db.albumAliases).get(), isEmpty);
      await unmount(tester);
    });

    testWidgets('the section goes away when the last one is dealt with',
        (tester) async {
      await album('Bare');
      await pumpLive(tester);
      expect(find.text('Handle warnings'), findsOneWidget);

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Handle warnings'), findsNothing);
      await unmount(tester);
    });
  });
}
