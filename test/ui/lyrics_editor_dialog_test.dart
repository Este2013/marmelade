import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/lyrics_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/lyrics/lyrics_editor_dialog.dart';
import 'package:url_launcher_platform_interface/link.dart' show LinkDelegate;
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import '../support/phone_screen.dart';
import '../support/silent_player.dart';

/// Writing lyrics in several languages at once.
///
/// The report behind most of this: starting a new translation threw away
/// whatever had been typed in the language already open, so the only safe way
/// to work was one language, Save, next language. Each language is a draft of
/// its own now, and the one Save button writes them all.
void main() {
  const trackId = 7;
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    await db.into(db.tracks).insert(
          TracksCompanion.insert(
            id: const Value(trackId),
            title: 'Idol',
            nameKey: 'idol',
          ),
        );
  });
  tearDown(() => db.close());

  const row = TrackRow(
    id: trackId,
    title: 'Idol',
    credits: [
      TrackCreditRef(artistId: 1, name: 'YOASOBI', role: 'mainArtist'),
    ],
    durationMs: 240000,
  );

  Future<void> seed({
    String? original,
    Map<String, String> translations = const {},
  }) async {
    final lyrics = LyricsRepository(db);
    if (original != null) await lyrics.save(trackId, content: original);
    for (final entry in translations.entries) {
      await lyrics.save(trackId, language: entry.key, content: entry.value);
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1000, 800),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
          playbackPositionProvider
              .overrideWith((ref) => Stream.value(Duration.zero)),
          trackRowProvider.overrideWith((ref, id) => Stream.value(row)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            // The keyboard is the dialog's to make room for, as in the app.
            resizeToAvoidBottomInset: false,
            body: LyricsEditorDialog(trackId: trackId),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// Unmounts the tree while the test can still pump: the dialog watches a
  /// live drift stream, whose cancellation leaves a zero-duration timer that
  /// the binding would otherwise find still pending.
  Future<void> closeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  Finder chip(String label) => find.widgetWithText(ChoiceChip, label);

  /// What the open language's text field holds.
  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  Future<void> pick(WidgetTester tester, String label) async {
    await tester.tap(chip(label));
    await settle(tester);
  }

  /// Starts a translation the way a person does: through the button, and the
  /// one-tap chip for a common language.
  Future<void> addTranslation(WidgetTester tester, String code) async {
    await tester.tap(find.text('Add a translation'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ActionChip, code));
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save lyrics'));
    await settle(tester);
  }

  bool hasDot(Finder tab) => find
      .descendant(of: tab, matching: find.byIcon(Icons.circle))
      .evaluate()
      .isNotEmpty;

  /// What is stored, in the order the viewer would show it.
  Future<List<(String?, String)>> stored() async {
    final rows = await db
        .customSelect(
          'SELECT language, content FROM lyrics WHERE track_id = $trackId '
          'ORDER BY language IS NOT NULL, position IS NULL, position, language',
        )
        .get();
    return [
      for (final r in rows)
        (r.read<String?>('language'), r.read<String>('content')),
    ];
  }

  group('starting a translation', () {
    testWidgets('keeps what was typed in the original', (tester) async {
      // The reported bug, exactly: type in the original, add a translation.
      await seed(original: '星の歌');
      await open(tester);

      await type(tester, '星の歌 (edited)');
      await addTranslation(tester, 'en');

      // The new tab is open, and empty...
      expect(fieldText(tester), '');
      // ...and the original has not lost a character.
      await pick(tester, 'Original');
      expect(fieldText(tester), '星の歌 (edited)');
      expect(find.text('Unsaved'), findsOneWidget);
      await closeTree(tester);
    });

    testWidgets('does not write anything until Save', (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      await type(tester, 'changed');
      await addTranslation(tester, 'en');
      await type(tester, 'star song');

      expect(await stored(), [(null, '星の歌')]);
      await closeTree(tester);
    });

    testWidgets('the tab says which languages have unsaved changes',
        (tester) async {
      // Several can be mid-edit at once, and "Unsaved" in the header cannot
      // say which.
      await seed(original: '星の歌', translations: {'fr': 'chanson'});
      await open(tester);
      expect(hasDot(chip('Original')), isFalse);

      await type(tester, 'changed');
      expect(hasDot(chip('Original')), isTrue);
      expect(hasDot(chip('fr')), isFalse);
      await closeTree(tester);
    });

    testWidgets('a language that already exists is gone to, not started over',
        (tester) async {
      // Typing "en" again must not blank the English that is already there.
      await seed(original: '星の歌', translations: {'en': 'star song'});
      await open(tester);

      await addTranslation(tester, 'en');

      expect(fieldText(tester), 'star song');
      expect(find.text('Unsaved'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'en'), findsOneWidget);
      await closeTree(tester);
    });

    testWidgets('a tag is not case sensitive', (tester) async {
      await seed(original: 'words');
      await open(tester);

      await tester.tap(find.text('Add a translation'));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, 'PT-BR');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await settle(tester);

      expect(chip('pt-br'), findsOneWidget);
      expect(chip('PT-BR'), findsNothing);
      await closeTree(tester);
    });

    testWidgets('cannot add a language with no name', (tester) async {
      await seed(original: 'words');
      await open(tester);

      await tester.tap(find.text('Add a translation'));
      await settle(tester);

      final add = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add'),
      );
      expect(add.onPressed, isNull);
      await closeTree(tester);
    });
  });

  group('moving between languages', () {
    testWidgets('each keeps its own text', (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      await type(tester, 'original, edited');
      await addTranslation(tester, 'en');
      await type(tester, 'english, typed');
      await addTranslation(tester, 'fr');
      await type(tester, 'français, tapé');

      await pick(tester, 'Original');
      expect(fieldText(tester), 'original, edited');
      await pick(tester, 'en');
      expect(fieldText(tester), 'english, typed');
      await pick(tester, 'fr');
      expect(fieldText(tester), 'français, tapé');
      await closeTree(tester);
    });

    testWidgets('can be done with unsaved changes in the one being left',
        (tester) async {
      // It used to be disabled while anything was unsaved -- which was how the
      // dialog avoided losing it, and also why it was so awkward to use.
      await seed(original: '星の歌', translations: {'en': 'star song'});
      await open(tester);

      await type(tester, 'changed');
      await pick(tester, 'en');

      expect(fieldText(tester), 'star song');
      await closeTree(tester);
    });
  });

  group('saving', () {
    testWidgets('one Save writes every language that changed', (tester) async {
      await seed(original: '星の歌', translations: {'fr': 'chanson'});
      await open(tester);

      await type(tester, '星の歌 (edited)');
      await addTranslation(tester, 'en');
      await type(tester, 'star song');
      await pick(tester, 'fr');
      await type(tester, 'chanson (edited)');
      await save(tester);

      final written = await stored();
      expect(written.map((e) => e.$1), containsAll([null, 'en', 'fr']));
      expect(written.firstWhere((e) => e.$1 == null).$2, '星の歌 (edited)');
      expect(written.firstWhere((e) => e.$1 == 'en').$2, 'star song');
      expect(written.firstWhere((e) => e.$1 == 'fr').$2, 'chanson (edited)');
      await closeTree(tester);
    });

    testWidgets('leaves nothing unsaved afterwards', (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      await type(tester, 'changed');
      await addTranslation(tester, 'en');
      await type(tester, 'star song');
      await save(tester);

      expect(find.text('Unsaved'), findsNothing);
      expect(hasDot(chip('Original')), isFalse);
      expect(hasDot(chip('en')), isFalse);
      final saveButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save lyrics'),
      );
      expect(saveButton.onPressed, isNull, reason: 'nothing left to save');
      await closeTree(tester);
    });

    testWidgets('does not touch a language that was not changed',
        (tester) async {
      await seed(original: '星の歌', translations: {'en': 'star song'});
      await open(tester);

      await type(tester, 'changed');
      await save(tester);

      final written = await stored();
      expect(written.firstWhere((e) => e.$1 == 'en').$2, 'star song');
      await closeTree(tester);
    });

    testWidgets('an empty translation is not stored', (tester) async {
      // A tab begun and never typed in is not a document.
      await seed(original: '星の歌');
      await open(tester);

      await addTranslation(tester, 'en');
      await pick(tester, 'Original');
      await type(tester, 'changed');
      await save(tester);

      expect((await stored()).map((e) => e.$1), [null]);
      await closeTree(tester);
    });
  });

  group('closing', () {
    testWidgets('asks first when another language has unsaved changes',
        (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      await type(tester, 'changed');
      // Move to a language with nothing wrong with it, so only the original's
      // edit is what is unsaved.
      await addTranslation(tester, 'en');
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);

      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await settle(tester);
      await closeTree(tester);
    });

    testWidgets('does not ask when nothing changed', (tester) async {
      await seed(original: '星の歌', translations: {'en': 'star song'});
      await open(tester);

      await pick(tester, 'en');
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);

      expect(find.text('Discard unsaved changes?'), findsNothing);
      await closeTree(tester);
    });
  });

  group('deleting', () {
    testWidgets('a translation that was never saved is just dropped',
        (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      await addTranslation(tester, 'en');
      await type(tester, 'star song');
      await tester.tap(find.byTooltip('Discard this translation'));
      await settle(tester);

      expect(chip('en'), findsNothing);
      expect(fieldText(tester), '星の歌', reason: 'back on the original');
      expect(await stored(), [(null, '星の歌')]);
      await closeTree(tester);
    });

    testWidgets('a stored translation is removed from the library',
        (tester) async {
      await seed(original: '星の歌', translations: {'en': 'star song'});
      await open(tester);

      await pick(tester, 'en');
      await tester.tap(find.byTooltip('Delete these lyrics'));
      await settle(tester);

      expect(chip('en'), findsNothing);
      expect(await stored(), [(null, '星の歌')]);
      await closeTree(tester);
    });

    testWidgets('edits in another language survive it', (tester) async {
      await seed(original: '星の歌', translations: {'en': 'star song'});
      await open(tester);

      await type(tester, 'original, edited');
      await pick(tester, 'en');
      await tester.tap(find.byTooltip('Delete these lyrics'));
      await settle(tester);

      expect(fieldText(tester), 'original, edited');
      await closeTree(tester);
    });
  });

  group('putting the translations in order', () {
    /// Drags the tab for [code] sideways by [dx], the way a mouse would.
    ///
    /// A tab is swapped with a neighbour once the dragged one's start or end
    /// passes that neighbour's midpoint, so [dx] wants to land well inside a
    /// slot rather than on the edge between two: in the test font a slot is
    /// 70 wide, and -130 puts the third tab's start comfortably inside the
    /// first one's front half.
    Future<void> drag(WidgetTester tester, String code, double dx) async {
      final gesture = await tester.startGesture(tester.getCenter(chip(code)));
      await gesture.moveBy(Offset(dx.sign * 24, 0));
      await tester.pump();
      await gesture.moveBy(Offset(dx - dx.sign * 24, 0));
      await tester.pump();
      await gesture.up();
      await settle(tester);
    }

    double x(WidgetTester tester, String label) =>
        tester.getCenter(chip(label)).dx;

    Future<void> seedThree() => seed(
          original: '星の歌',
          translations: {'en': 'star', 'fr': 'étoile', 'ja': '星'},
        );

    testWidgets('they start in language order, the original first',
        (tester) async {
      await seedThree();
      await open(tester);

      expect(x(tester, 'Original'), lessThan(x(tester, 'en')));
      expect(x(tester, 'en'), lessThan(x(tester, 'fr')));
      expect(x(tester, 'fr'), lessThan(x(tester, 'ja')));
      await closeTree(tester);
    });

    testWidgets('a tab can be dragged ahead of the others', (tester) async {
      await seedThree();
      await open(tester);

      await drag(tester, 'ja', -130);

      expect(x(tester, 'ja'), lessThan(x(tester, 'en')));
      expect(x(tester, 'en'), lessThan(x(tester, 'fr')));
      expect(x(tester, 'Original'), lessThan(x(tester, 'ja')),
          reason: 'the original stays first');
      await closeTree(tester);
    });

    testWidgets('dragging is not selecting, and clicking is not dragging',
        (tester) async {
      await seedThree();
      await open(tester);
      await pick(tester, 'fr');

      // Dragging a different tab does not move the open language to it.
      await drag(tester, 'ja', -130);
      expect(tester.widget<ChoiceChip>(chip('fr')).selected, isTrue);

      // And a plain click opens a tab without moving it.
      final before = x(tester, 'en');
      await pick(tester, 'en');
      expect(tester.widget<ChoiceChip>(chip('en')).selected, isTrue);
      expect(x(tester, 'en'), before);
      await closeTree(tester);
    });

    testWidgets('rearranging is an unsaved change, like any other',
        (tester) async {
      await seedThree();
      await open(tester);
      expect(find.text('Unsaved'), findsNothing);

      await drag(tester, 'ja', -130);

      expect(find.text('Unsaved'), findsOneWidget);
      await closeTree(tester);
    });

    testWidgets('nothing is stored until Save', (tester) async {
      await seedThree();
      await open(tester);

      await drag(tester, 'ja', -130);

      expect((await stored()).map((e) => e.$1), [null, 'en', 'fr', 'ja']);
      await closeTree(tester);
    });

    testWidgets('Save keeps the order, and it is what comes back',
        (tester) async {
      await seedThree();
      await open(tester);

      await drag(tester, 'ja', -130);
      await save(tester);

      expect((await stored()).map((e) => e.$1), [null, 'ja', 'en', 'fr']);
      expect(find.text('Unsaved'), findsNothing);
      // And the tabs hold still, rather than snapping back while the stream
      // catches up with the write.
      expect(x(tester, 'ja'), lessThan(x(tester, 'en')));
      await closeTree(tester);
    });

    testWidgets('closing asks first when only the order changed',
        (tester) async {
      await seedThree();
      await open(tester);

      await drag(tester, 'ja', -130);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);

      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await settle(tester);
      await closeTree(tester);
    });

    testWidgets('a new translation saves where its tab was, not alphabetically',
        (tester) async {
      // "de" sorts ahead of "fr" and "ja", but its tab opened last. It must
      // not jump to the front the moment it is saved.
      await seed(original: '星の歌', translations: {'fr': 'étoile', 'ja': '星'});
      await open(tester);

      await tester.tap(find.text('Add a translation'));
      await settle(tester);
      await tester.tap(find.widgetWithText(ActionChip, 'de'));
      await settle(tester);
      await type(tester, 'Stern');
      await save(tester);

      expect((await stored()).map((e) => e.$1), [null, 'fr', 'ja', 'de']);
      expect(x(tester, 'fr'), lessThan(x(tester, 'de')));
      await closeTree(tester);
    });

    testWidgets('one translation has nothing to be ordered against',
        (tester) async {
      await seed(original: '星の歌', translations: {'en': 'star'});
      await open(tester);

      expect(find.byTooltip('Drag to reorder'), findsNothing);
      await closeTree(tester);
    });
  });

  group('layout', () {
    testWidgets('many translations scroll in the narrowest window, not overflow',
        (tester) async {
      // The tabs used to wrap onto a second line; they sit on one now, so the
      // list has to be what gives when there are more than fit.
      await seed(
        original: 'o',
        translations: {
          for (final l in ['de', 'en', 'es', 'fr', 'ja', 'ko', 'pt-br', 'zh'])
            l: l,
        },
      );
      await open(tester, size: const Size(860, 620));

      expect(tester.takeException(), isNull);
      // The buttons beside the tabs are still on screen and reachable.
      expect(find.text('Add a translation'), findsOneWidget);
      final add = tester.getRect(find.text('Add a translation'));
      expect(add.right, lessThan(860));
      // The original is open and has stored words, so there is a delete
      // button -- pushed to the far end, and still inside the window.
      final delete = find.byTooltip('Delete these lyrics');
      expect(delete, findsOneWidget);
      expect(tester.getRect(delete).right, lessThan(860));
      await closeTree(tester);
    });

    for (final size in const [Size(400, 400), Size(720, 400), Size(1320, 400)]) {
      testWidgets('a window of ${size.width.toInt()} by 400 scrolls to the buttons', (tester) async {
        usePhoneScreen(tester, size);
        await seed(original: 'o', translations: {'en': 'e'});
        await open(tester, size: size);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Save lyrics'));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.text('Save lyrics')).bottom, lessThan(400));
        // The words keep a few lines to themselves.
        expect(tester.getSize(find.byType(TextField).first).height, greaterThan(100));
        await closeTree(tester);
      });
    }

    testWidgets('the bottom row wraps rather than overflows when narrow',
        (tester) async {
      await seed(original: 'o', translations: {'en': 'e'});
      await open(tester, size: const Size(860, 620));

      expect(tester.takeException(), isNull);
      expect(find.text('Search the web'), findsOneWidget);
      await closeTree(tester);
    });
  });

  group('looking for lyrics elsewhere', () {
    late _FakeLauncher launcher;
    late UrlLauncherPlatform original;

    setUp(() {
      original = UrlLauncherPlatform.instance;
      launcher = _FakeLauncher();
      UrlLauncherPlatform.instance = launcher;
    });
    tearDown(() => UrlLauncherPlatform.instance = original);

    testWidgets('the bottom row has the same web search as the lyrics pane',
        (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      // Beside "Link a file", where the other ways of getting words in are.
      final row = find
          .ancestor(of: find.text('Link a file'), matching: find.byType(Wrap))
          .first;
      expect(
        find.descendant(of: row, matching: find.text('Search the web')),
        findsOneWidget,
      );
      await closeTree(tester);
    });

    testWidgets('and searches for this track', (tester) async {
      await seed(original: '星の歌');
      await open(tester);

      await tester.tap(find.text('Search the web'));
      await settle(tester);
      await tester.tap(find.text('Vocaloid Lyrics Wiki'));
      await settle(tester);

      final url = Uri.parse(launcher.launched.single);
      expect(url.host, 'vocaloidlyrics.miraheze.org');
      expect(url.queryParameters['search'], 'YOASOBI Idol');
      await closeTree(tester);
    });
  });

  // Last in the file: see loadPhoneFonts.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);

    testWidgets('it takes the whole screen', (tester) async {
      await seed(original: 'la');
      usePhoneScreen(tester);
      await open(tester, size: phoneSize);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(TextField)).width, greaterThan(360));
      await closeTree(tester);
    });

    testWidgets('several languages fit beside the buttons', (tester) async {
      await seed(original: 'la');
      usePhoneScreen(tester, smallPhoneSize);
      await open(tester, size: smallPhoneSize);
      await addTranslation(tester, 'en');
      expect(tester.takeException(), isNull);
      expect(chip('en'), findsOneWidget);
      expect(find.byTooltip('Add a translation'), findsOneWidget);
      await closeTree(tester);
    });

    testWidgets('the keyboard leaves the words room, and Save in reach',
        (tester) async {
      await seed(original: 'la');
      usePhoneScreen(tester);
      await open(tester, size: phoneSize);
      expect(find.text('Link a file'), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 330);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Link a file'), findsNothing);
      expect(find.text('Save lyrics'), findsOneWidget);
      expect(tester.getSize(find.byType(TextField)).height, greaterThan(120));
      await closeTree(tester);
    });
  });
}

/// Records what would have been opened, instead of opening it.
class _FakeLauncher extends UrlLauncherPlatform {
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}
