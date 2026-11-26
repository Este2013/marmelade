import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/search_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/search/search_view.dart';

import '../support/silent_player.dart';

/// Copyrights in the search page: their own heading, their place as the top
/// result, and the way to the whole list when there are more than are shown.
///
/// What a search *finds* is covered against a real index in
/// test/data/copyright_repository_test.dart and search_repository_test.dart; here
/// the answer is handed in, as it is for the other kinds.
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
  );
  const fate = CopyrightCard(id: 2, name: 'Fate/stay night', trackCount: 1);

  final opened = <int>[];
  final seeMore = <SearchEntity>[];

  Future<void> open(
    WidgetTester tester,
    SearchResults results, {
    String query = 'madoka',
  }) async {
    opened.clear();
    seeMore.clear();
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
          searchQueryProvider.overrideWith(() => ViewSetting(query)),
          searchResultsProvider.overrideWith((ref) async => results),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SearchView(
              onClear: () {},
              onOpenCopyright: opened.add,
              onSeeMore: seeMore.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  SearchResults results({
    List<CopyrightCard> copyrights = const [madoka, fate],
    Map<SearchEntity, int>? totals,
    ({SearchEntity entity, int id})? best,
  }) =>
      SearchResults(
        query: 'madoka',
        artists: const [],
        albums: const [],
        tracks: const [],
        tags: const [],
        playlists: const [],
        copyrights: copyrights,
        totals: totals ?? {SearchEntity.copyright: copyrights.length},
        truncated: false,
        best: best,
      );

  testWidgets('has a Copyrights heading, a row for each, and opens one',
      (tester) async {
    await open(tester, results());

    expect(find.text('Copyrights'), findsOneWidget);
    expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
    expect(find.text('5 characters · 42 tracks'), findsOneWidget);
    expect(find.text('Fate/stay night'), findsOneWidget);
    // Nothing to say about characters it has none of.
    expect(find.text('1 track'), findsOneWidget);

    await tester.tap(find.text('Fate/stay night'));
    await tester.pumpAndSettle();
    expect(opened, [2]);
  });

  testWidgets('has no heading when nothing in it matched', (tester) async {
    // Only a name that is not a copyright matched: some other kind has the
    // answer, and the copyrights heading must not be there with nothing under it.
    await open(
      tester,
      SearchResults(
        query: 'madoka',
        artists: const [
          ArtistCard(
            id: 3,
            name: 'Madoka Kaname',
            kind: 'character',
            trackCount: 3,
            albumCount: 0,
          ),
        ],
        albums: const [],
        tracks: const [],
        tags: const [],
        playlists: const [],
        totals: {SearchEntity.artist: 1},
        truncated: false,
        best: null,
      ),
    );

    expect(find.text('Copyrights'), findsNothing);
    expect(find.text('Artists'), findsOneWidget);
    // A character is called one, and is not given a person's placeholder.
    expect(find.textContaining('Character'), findsOneWidget);
    expect(find.byIcon(Icons.theater_comedy_outlined), findsOneWidget);
  });

  testWidgets('says how many more there are, and goes to the whole list',
      (tester) async {
    await open(
      tester,
      results(totals: {SearchEntity.copyright: 9}),
    );

    expect(find.text('7 more'), findsOneWidget);

    await tester.tap(find.text('7 more'));
    await tester.pumpAndSettle();

    expect(seeMore, [SearchEntity.copyright]);
  });

  testWidgets('leads with a copyright when that is the best answer',
      (tester) async {
    await open(
      tester,
      results(best: (entity: SearchEntity.copyright, id: 1)),
    );

    expect(find.text('Top result'), findsOneWidget);
    expect(find.text('Copyright · 42 tracks'), findsOneWidget);

    await tester.tap(find.byTooltip('Open'));
    await tester.pumpAndSettle();
    expect(opened, [1]);
  });

  test('counts as a result: a search that only finds one is not "nothing '
      'matched"', () {
    expect(results().isEmpty, isFalse);
    expect(const SearchResults.empty('x').isEmpty, isTrue);
  });

  testWidgets('says copyrights are among what could have matched, when '
      'nothing did', (tester) async {
    await open(tester, const SearchResults.empty('zzz'), query: 'zzz');

    expect(find.text('Nothing matched'), findsOneWidget);
    expect(find.textContaining('copyright'), findsOneWidget);
  });
}
