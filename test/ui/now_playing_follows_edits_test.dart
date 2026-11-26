import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/queue_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/player/now_playing_view.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/audio/player_controller.dart';

import '../support/silent_player.dart';

/// The Now Playing page and its queue, over a player that really reads a
/// database.
///
/// Every other test of this page hands it a snapshot made by hand, which proves
/// that it draws what it is given. This one is about the other half, reported
/// from real listening: correcting a track's title left the old one in the play
/// queue for good, and on the page until the track next started. What the page
/// is given has to follow the library, so the player under it is the real one.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late ProviderContainer container;
  late EditRepository edit;

  /// What the page's live query for the playing track's credits gives back.
  /// Nothing, unless a test says otherwise.
  TrackRow? row;

  setUp(() async {
    row = null;
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_now_playing_');
    edit = EditRepository(
      db: db,
      searchIndexer: SearchIndexer(db),
      artStore: ArtStore(artRoot),
    );
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        artStoreProvider.overrideWithValue(ArtStore(artRoot)),
        playbackEngineProvider.overrideWithValue(SilentEngine()),
        playerProvider.overrideWith(
          () => PlayerController(
            engine: SilentEngine(),
            queueRepository: QueueRepository(db),
            libraryRepository: LibraryRepository(db),
            db: db,
            // Nothing, so a pump is all it takes to get past the wait.
            refreshDelay: Duration.zero,
          ),
        ),
        // The page also asks for the credits of what is playing, through a live
        // query. A fake keeps that out of the way -- and is the reason the
        // artists on the page below come from the player's own snapshot, which
        // is the thing being tested -- unless a test gives it credits to show.
        trackRowProvider.overrideWith((ref, trackId) => Stream.value(row)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  /// A track with a file, so it can be played.
  Future<int> playableTrack(String title) async {
    final folderId = await db.into(db.libraryFolders).insert(
          LibraryFoldersCompanion.insert(path: 'C:/music-$title'),
        );
    final trackId = await db.into(db.tracks).insert(
          TracksCompanion.insert(title: title, nameKey: title.toLowerCase()),
        );
    await db.into(db.mediaFiles).insert(
          MediaFilesCompanion.insert(
            folderId: folderId,
            relativePath: '$title.flac',
            fileName: '$title.flac',
            extension: 'flac',
            sizeBytes: 1000,
            modifiedAt: DateTime.now().toUtc(),
            quickKey: Value('quick-$title'),
            trackId: Value(trackId),
            status: const Value(FileStatus.present),
          ),
        );
    return trackId;
  }

  Future<void> open(WidgetTester tester) async {
    // Wide enough for the artwork and the queue side by side: narrower than
    // this the page shows one at a time, and the test wants both.
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: NowPlayingView())),
      ),
    );
  }

  testWidgets('a corrected title replaces the old one in the play queue',
      (tester) async {
    final one = await playableTrack('One');
    final two = await playableTrack('Two');
    await container.read(playerProvider.notifier).playAll([one, two]);
    await open(tester);
    await tester.pump();
    expect(find.text('One'), findsOneWidget);
    expect(find.text('Two'), findsOneWidget);

    await edit.saveTrack(two, title: 'Deux');
    await tester.pumpAndSettle();

    expect(find.text('Deux'), findsOneWidget);
    expect(find.text('Two'), findsNothing);
    // The one beside it, which was not touched.
    expect(find.text('One'), findsOneWidget);
  });

  testWidgets('the page follows the artists and the album of what is playing, '
      'and the queue its artists', (tester) async {
    final one = await playableTrack('One');
    final ann = await db.into(db.artists).insert(
          ArtistsCompanion.insert(name: 'Ann', nameKey: 'ann'),
        );
    await db.into(db.trackCredits).insert(
          TrackCreditsCompanion.insert(trackId: one, artistId: ann),
        );
    final album = await db.into(db.albums).insert(
          AlbumsCompanion.insert(title: 'Before', nameKey: 'before'),
        );
    await (db.update(db.tracks)..where((t) => t.id.equals(one)))
        .write(TracksCompanion(albumId: Value(album)));
    await container.read(playerProvider.notifier).playAll([one]);
    await open(tester);
    await tester.pump();

    // Once on the page, once on the queue's row for it.
    expect(find.text('Ann'), findsNWidgets(2));
    expect(find.text('Before'), findsOneWidget);

    await edit.saveArtist(ann, name: 'Anne');
    await edit.saveAlbum(album, title: 'After');
    await tester.pumpAndSettle();

    expect(find.text('Anne'), findsNWidgets(2));
    expect(find.text('Ann'), findsNothing);
    expect(find.text('After'), findsOneWidget);
    expect(find.text('Before'), findsNothing);
  });

  testWidgets('an artist is shown by their name, not by how a file spelled '
      'them', (tester) async {
    // Reported from real listening: a character renamed to "Kotori Itsuka" was
    // still "五河琴里 CV:竹達彩奈" under the artwork -- the tag's own text, kept as
    // the credit's spelling -- while the player bar under it had the new name.
    final one = await playableTrack('melt');
    final kotori = await db.into(db.artists).insert(
          ArtistsCompanion.insert(name: 'Kotori Itsuka', nameKey: 'kotori itsuka'),
        );
    await db.into(db.trackCredits).insert(
          TrackCreditsCompanion.insert(
            trackId: one,
            artistId: kotori,
            creditedAs: const Value('五河琴里 CV:竹達彩奈'),
          ),
        );
    row = TrackRow(
      id: one,
      title: 'melt',
      durationMs: 1000,
      credits: [
        TrackCreditRef(
          artistId: kotori,
          name: 'Kotori Itsuka',
          role: 'mainArtist',
          creditedAs: '五河琴里 CV:竹達彩奈',
        ),
      ],
    );
    await container.read(playerProvider.notifier).playAll([one]);
    await open(tester);
    await tester.pump();
    await tester.pump();

    final details = find.byKey(const Key('now-playing-details'));
    expect(find.descendant(of: details, matching: find.text('Kotori Itsuka')),
        findsOneWidget);
    expect(find.textContaining('竹達彩奈'), findsNothing);
  });
}
