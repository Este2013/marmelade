import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/artists_view.dart';
import 'package:marmelade/features/library/collection_squares.dart';

import '../support/silent_player.dart';

/// A fictional character among the artists looks like one.
///
/// A grid of portraits that shows "Madoka Kaname" the character and a person who
/// shares the name identically is a grid somebody has to open both of to tell
/// apart: a character says so, and a character without a picture is not given a
/// person's silhouette.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  const person = ArtistCard(
    id: 2,
    name: 'Aoi Yuki',
    kind: 'person',
    trackCount: 3,
    albumCount: 1,
  );
  const character = ArtistCard(
    id: 7,
    name: 'Madoka Kaname',
    kind: 'character',
    trackCount: 4,
    albumCount: 1,
  );

  List<Override> scope() => [
        databaseProvider.overrideWithValue(db),
        playbackEngineProvider.overrideWithValue(SilentEngine()),
        playerProvider.overrideWith(() => IdlePlayer(db)),
        pendingCreditCountProvider.overrideWith((ref) => Stream.value(0)),
        artistsProvider
            .overrideWith((ref) => Stream.value(const [person, character])),
      ];

  testWidgets('the artists grid says which is a character, and draws it '
      'a character\'s placeholder', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: scope(),
        child: MaterialApp(
          home: Scaffold(body: ArtistsView(onOpenArtist: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Character · 4 tracks'), findsOneWidget);
    // The person is not called anything: a person is the default.
    expect(find.text('3 tracks'), findsOneWidget);
    expect(find.byIcon(Icons.theater_comedy_outlined), findsOneWidget);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
  });

  testWidgets('a row of artists on a page does the same with the placeholder',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: scope(),
        child: const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                ArtistSquare(artist: person),
                ArtistSquare(artist: character),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.theater_comedy_outlined), findsOneWidget);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
  });
}
