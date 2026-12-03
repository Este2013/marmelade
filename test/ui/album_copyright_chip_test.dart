import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/domain/models/versions.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/album_detail_view.dart';

import '../support/silent_player.dart';

/// An album page says which franchise the album is from, in the line the tags
/// are in, and the chip goes there.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  final opened = <int>[];

  const album = AlbumCard(
    id: 3,
    title: 'Soundtrack',
    artistName: 'Yuki Kajiura',
    artistId: 5,
    trackCount: 1,
    imagePath: null,
  );

  Future<void> open(
    WidgetTester tester, {
    AlbumCard card = album,
    List<CopyrightRef> franchises = const [],
    bool withHandler = true,
  }) async {
    opened.clear();
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
          taggedProvider.overrideWith((ref) => Stream.value(const <TagCard>[])),
          tagCategoriesProvider
              .overrideWith((ref) => Stream.value(const <TagCategoryRow>[])),
          attachedTagsProvider
              .overrideWith((ref, key) => Stream.value(const <AttachedTag>[])),
          albumDetailProvider(card.id).overrideWith((ref) async => card),
          albumTracksProvider(card.id)
              .overrideWith((ref) => Stream.value(const <TrackRow>[])),
          albumCopyrightsProvider
              .overrideWith((ref, id) => Stream.value(franchises)),
          albumVersionsProvider.overrideWith((ref, id) => Stream.value((const <VersionGroupRow>[], const <VersionMemberRow>[]))),
          versionLooksProvider.overrideWith((ref) => Stream.value(const <String, VersionLook>{})),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AlbumDetailView(
              albumId: card.id,
              onOpenArtist: (_) {},
              onOpenCopyright: withHandler ? opened.add : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const madoka = CopyrightRef(id: 40, name: 'Puella Magi Madoka Magica');
  const fate = CopyrightRef(id: 41, name: 'Fate/stay night');

  testWidgets('names the franchise it is from, and opens it', (tester) async {
    await open(tester, franchises: const [madoka]);

    expect(
      find.text('From: Puella Magi Madoka Magica', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(
      find.text('From: Puella Magi Madoka Magica', findRichText: true),
    );
    await tester.pumpAndSettle();
    expect(opened, [40]);
  });

  testWidgets('names each, when it is in two', (tester) async {
    await open(tester, franchises: const [fate, madoka]);

    expect(find.textContaining('From:', findRichText: true), findsNWidgets(2));
  });

  testWidgets('is only a label where there is nowhere to open it',
      (tester) async {
    await open(tester, franchises: const [madoka], withHandler: false);

    expect(
      find.text('From: Puella Magi Madoka Magica', findRichText: true),
      findsOneWidget,
    );
    expect(find.byTooltip('Open Puella Magi Madoka Magica'), findsNothing);
  });

  testWidgets('has no line for an album that is in none', (tester) async {
    await open(tester);

    expect(find.textContaining('From:', findRichText: true), findsNothing);
  });

  testWidgets('a loose single, which is no row, is never asked', (tester) async {
    // Its card carries a negative number, and nothing is filed under one.
    await open(
      tester,
      card: const AlbumCard(
        id: -9,
        title: 'A Single',
        artistName: 'Somebody',
        artistId: null,
        trackCount: 1,
        imagePath: null,
      ),
      franchises: const [madoka],
    );

    expect(find.textContaining('From:', findRichText: true), findsNothing);
  });
}
