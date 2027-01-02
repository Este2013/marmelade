import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/app/screen_size.dart';
import 'package:marmelade/core/os/platform_support.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/review_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/credit_review_view.dart';
import 'package:marmelade/features/settings/settings_view.dart';
import 'package:marmelade/l10n/tr.dart';
import 'package:marmelade/services/audio/playback_engine.dart';
import 'package:marmelade/services/audio/player_controller.dart';
import 'package:marmelade/widgets/track_list.dart';

import '../support/phone_screen.dart';
import '../support/silent_player.dart';

/// Says what it was asked to play, and shows it as playing.
class _Player extends IdlePlayer {
  _Player(super.db);

  /// The songs queued and the one started, as text to compare.
  final played = <String>[];
  var toggles = 0;

  @override
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) async {
    played.add('$trackIds from $startIndex');
    state = PlayerSnapshot(
      status: PlaybackStatus.playing,
      current: PlayableTrack(trackId: trackIds[startIndex], title: 'Now', filePath: '', artistLine: '', durationMs: 185000),
    );
  }

  @override
  Future<void> togglePlayPause() async {
    toggles++;
    state = state.copyWith(
      status: state.isPlaying ? PlaybackStatus.paused : PlaybackStatus.playing,
    );
  }
}

/// The credits waiting for a decision: the way to them from settings, and the
/// songs behind each.
void main() {
  late MarmeladeDatabase db;
  late _Player player;
  late Directory art;

  const titles = ['Feel Right', 'Another One', 'Third Song'];
  const waiting = PendingCreditGroup(
    rawCredit: 'Koiflower,Bangler',
    pendingIds: [1, 2, 3],
    trackIds: [1, 2, 3],
    reason: 'separator "," also occurs inside real names',
    confidence: 0.4,
    whole: [CreditOption(creditedAs: 'Koiflower,Bangler', role: 'main')],
    parts: [
      CreditOption(creditedAs: 'Koiflower', role: 'main'),
      CreditOption(creditedAs: 'Bangler', role: 'main'),
    ],
    sampleTitles: titles,
  );

  setUp(() async {
    db = MarmeladeDatabase.memory();
    player = _Player(db);
    art = Directory.systemTemp.createTempSync('marmelade_review_');
    final artist = await db.into(db.artists).insert(
          ArtistsCompanion.insert(name: waiting.rawCredit, nameKey: 'koiflower,bangler'),
        );
    final album = await db.into(db.albums).insert(
          AlbumsCompanion.insert(title: 'Garden', nameKey: 'garden'),
        );
    for (final (i, title) in titles.indexed) {
      await db.into(db.tracks).insert(
            TracksCompanion.insert(
              id: Value(i + 1),
              title: title,
              nameKey: title.toLowerCase(),
              albumId: Value(album),
              trackNo: Value(i + 1),
              durationMs: const Value(185000),
            ),
          );
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(
              trackId: i + 1,
              artistId: artist,
              creditedAs: Value(waiting.rawCredit),
            ),
          );
    }
  });

  tearDown(() async {
    appLanguage = AppLanguage.english;
    debugTouch = null;
    await db.close();
    art.deleteSync(recursive: true);
  });

  Future<void> show(WidgetTester tester, Widget page, {List<PendingCreditGroup> pending = const [waiting]}) async {
    await tester.pumpWidget(
      RepaintBoundary(
        child: ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            artStoreProvider.overrideWithValue(ArtStore(art)),
            playerProvider.overrideWith(() => player),
            pendingCreditsProvider.overrideWith((ref) => Stream.value(pending)),
            pendingCreditCountProvider.overrideWith((ref) => Stream.value(pending.length)),
            settingsTabRequestProvider.overrideWith(() => ViewSetting<SettingsTab?>(SettingsTab.library)),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Roboto'),
            builder: fitDialogs,
            home: Scaffold(body: page),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A few frames: the bars beside the playing song never settle.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Lets go of the database's streams before the test ends.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final dir = Platform.environment['MARMELADE_UI_SHOTS'];
    if (dir == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      File('$dir/$name.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Finder row(String title) => find.widgetWithText(TrackTile, title);

  testWidgets('songs play and pause from the list, and the answers stay', (tester) async {
    usePhoneScreen(tester, const Size(1400, 900));
    await show(tester, CreditReviewView(onBack: () {}));
    await tester.enterText(find.widgetWithText(TextField, 'Bangler'), 'Bangler!');

    await tester.tap(find.text('3 tracks'));
    await settle(tester);
    expect(find.byType(TrackTile), findsNWidgets(3));

    await tester.tap(find.text('Another One'));
    await settle(tester);
    expect(player.played, ['[1, 2, 3] from 1']);
    await capture(tester, 'desktop-songs');

    // The one playing pauses, rather than starting over.
    await tester.tap(find.text('Another One'));
    await settle(tester);
    expect(player.played, hasLength(1));
    expect(player.toggles, 1);

    // The names play too: their pages would lead away from here.
    await tester.tap(find.descendant(of: row('Feel Right'), matching: find.text('Garden')));
    await settle(tester);
    expect(player.played.last, '[1, 2, 3] from 0');
    await tester.tap(find.descendant(of: row('Third Song'), matching: find.text(waiting.rawCredit)));
    await settle(tester);
    expect(player.played.last, '[1, 2, 3] from 2');

    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Bangler!'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('settings says nothing when nothing waits', (tester) async {
    await show(tester, SettingsView(onOpenReview: () {}), pending: const []);
    expect(find.text('Library'), findsWidgets);
    expect(find.textContaining('to review'), findsNothing);
    expect(find.text('Click to resolve'), findsNothing);
    await close(tester);
  });

  // Last in the file: see loadPhoneFonts.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);
    setUp(() => debugTouch = true);

    for (final (language, size) in [
      (AppLanguage.english, phoneSize),
      (AppLanguage.french, phoneSize),
      (AppLanguage.french, smallPhoneSize),
    ]) {
      final name = '${language.name}-${size.width.round()}';

      testWidgets('the page and its songs fit, $name', (tester) async {
        appLanguage = language;
        usePhoneScreen(tester, size);
        await show(tester, CreditReviewView(onBack: () {}));
        expect(tester.takeException(), isNull);
        await capture(tester, '$name-review');

        await tester.tap(find.byType(ActionChip));
        await settle(tester);
        await tester.tap(find.text('Another One'));
        await settle(tester);
        expect(player.played, ['[1, 2, 3] from 1']);
        expect(tester.takeException(), isNull);
        await capture(tester, '$name-songs');
        await close(tester);
      });

      testWidgets('settings leads to it, in one line, $name', (tester) async {
        appLanguage = language;
        usePhoneScreen(tester, size);
        var opened = 0;
        await show(tester, SettingsView(onOpenReview: () => opened++));
        final subtitle = find.text(tr('Tap to resolve'));
        await tester.scrollUntilVisible(subtitle, 200, scrollable: find.byType(Scrollable).last);
        await tester.pumpAndSettle();
        expect(tester.getSize(subtitle).height, lessThan(24));
        await capture(tester, '$name-settings');
        await tester.tap(subtitle);
        expect(opened, 1);
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }
  });
}
