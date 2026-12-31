import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/core/os/platform_support.dart' show debugTouch;
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/bulk_actions.dart';
import 'package:marmelade/widgets/artwork.dart';
import 'package:marmelade/widgets/favourite_tap.dart';
import 'package:marmelade/widgets/selection.dart';
import 'package:marmelade/widgets/spectrum_bars.dart';
import 'package:marmelade/widgets/track_list.dart';

import '../support/silent_player.dart';

/// Two taps favourite a song on a phone, and never make one tap slower than
/// it was on most of the row.
void main() {
  late MarmeladeDatabase db;
  late int id;
  late int plays;

  setUp(() async {
    debugTouch = true;
    plays = 0;
    db = MarmeladeDatabase.memory();
    id = await db
        .into(db.tracks)
        .insert(TracksCompanion.insert(title: 'Melt', nameKey: 'melt'));
  });
  tearDown(() async {
    debugTouch = null;
    await db.close();
  });

  Future<bool?> favourite() =>
      LibraryRepository(db).isFavourite(FavouriteKind.track, id);

  Future<void> pump(
    WidgetTester tester, {
    bool isFavorite = false,
    bool isCurrent = false,
    SelectionScope? scope,
  }) async {
    tester.view.physicalSize = const Size(411, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final track = TrackRow(
      id: id,
      title: 'Melt',
      credits: const [],
      durationMs: 1000,
      isFavorite: isFavorite,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Align(
                alignment: Alignment.topCenter,
                child: TrackTile(
                  track: track,
                  index: 0,
                  isCurrent: isCurrent,
                  isPlaying: false,
                  selectionScope: scope,
                  order: [id],
                  onPlay: () => plays++,
                  menu: () => trackContextMenu(context, ref, track),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tapTwice(WidgetTester tester, Finder finder) async {
    final at = tester.getCenter(finder);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('one tap on the title plays without waiting', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Melt'));
    expect(plays, 1);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(plays, 1);
    expect(await favourite(), false);
  });

  testWidgets('two taps on the title play it once and favourite it', (tester) async {
    await pump(tester);
    await tapTwice(tester, find.text('Melt'));
    expect(find.byIcon(Icons.favorite), findsOneWidget, reason: 'the heart shows');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(plays, 1);
    expect(await favourite(), true);
  });

  testWidgets('two taps on the cover favourite it and play nothing', (tester) async {
    await pump(tester);
    await tapTwice(tester, find.byType(Artwork));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(plays, 0);
    expect(await favourite(), true);
  });

  testWidgets('one tap on the cover still plays', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(Artwork));
    expect(plays, 0);
    await tester.pump(const Duration(milliseconds: 310));
    expect(plays, 1);
  });

  testWidgets('a tap on another song wins over one still waiting', (tester) async {
    final played = <int>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Column(
            children: [
              for (final i in [1, 2])
                FavouriteTap(
                  trackId: i,
                  isFavourite: false,
                  isCurrent: i == 1,
                  coverWidth: 0,
                  onTap: () => played.add(i),
                  builder: (down, tap) => GestureDetector(
                    onTapDown: down,
                    onTap: tap,
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(key: ValueKey(i), width: 200, height: 50),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey(1)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey(2)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(played, [2]);
  });

  testWidgets('a third tap does nothing more', (tester) async {
    await pump(tester);
    final at = tester.getCenter(find.byType(Artwork));
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(plays, 0);
    expect(await favourite(), true);
  });

  testWidgets('the song that is playing is not started over', (tester) async {
    await pump(tester, isCurrent: true);
    expect(find.byType(PlayingIndicator), findsOneWidget);
    await tapTwice(tester, find.text('Melt'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(plays, 0);
    expect(await favourite(), true);
  });

  testWidgets('two taps on a favourite take the heart away', (tester) async {
    await LibraryRepository(db).setFavourite(FavouriteKind.track, id, true);
    await pump(tester, isFavorite: true);
    expect(find.byIcon(Icons.favorite), findsOneWidget, reason: 'marked in the list');
    await tapTwice(tester, find.byType(Artwork));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(await favourite(), false);
  });

  testWidgets('while selecting, taps only select', (tester) async {
    await pump(tester, scope: SelectionScope.songs);
    final container = ProviderScope.containerOf(tester.element(find.byType(TrackTile)));
    container.read(selectionProvider(SelectionScope.songs).notifier).only(99);
    await tapTwice(tester, find.byType(Artwork));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(plays, 0);
    expect(await favourite(), false);
    expect(container.read(selectionProvider(SelectionScope.songs)).ids, {99});
  });

  testWidgets('holding the song offers it in the menu', (tester) async {
    await pump(tester);
    await tester.longPress(find.text('Melt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favourite'));
    await tester.pumpAndSettle();
    expect(await favourite(), true);
    expect(plays, 0);
  });

  testWidgets('with a mouse, two clicks play as before', (tester) async {
    debugTouch = false;
    await pump(tester);
    await tapTwice(tester, find.text('Melt'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(plays, 2);
    expect(await favourite(), false);
  });

  testWidgets('two taps on the cover of what plays favourite it', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          trackRowProvider.overrideWith(
            (ref, trackId) => Stream.value(
              TrackRow(id: trackId, title: 'Melt', credits: const [], durationMs: 1),
            ),
          ),
        ],
        child: MaterialApp(
          home: Center(
            child: FavouriteCover(
              trackId: id,
              builder: (onDoubleTap) => GestureDetector(
                onTap: () => opened++,
                onDoubleTap: onDoubleTap,
                child: const ColoredBox(
                  key: Key('cover'),
                  color: Colors.black,
                  child: SizedBox.square(dimension: 200),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tapTwice(tester, find.byKey(const Key('cover')));
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(opened, 0);
    expect(await favourite(), true);
  });
}
