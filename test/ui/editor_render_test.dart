import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/app/theme/app_theme.dart';
import 'package:marmelade/core/os/platform_support.dart' show debugTouch;
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/features/edit/album_editor_view.dart';
import 'package:marmelade/features/edit/artist_editor_view.dart';
import 'package:marmelade/features/edit/artwork_chain_section.dart';
import 'package:marmelade/features/edit/editor_save_state.dart';
import 'package:marmelade/features/edit/track_editor_view.dart';
import 'package:marmelade/l10n/tr.dart';
import 'package:marmelade/services/art/art_store.dart';

import '../support/phone_screen.dart';

/// Renders the editors and checks they lay out.
///
/// Fed from overridden providers rather than a database, for the same reason as
/// the rest of the widget tests: cancelling a drift query stream schedules a
/// cleanup timer that the test binding's fake clock never drains, and the test
/// hangs rather than failing. What the editors *write* is covered against a
/// real schema in test/data/edit_repository_test.dart, which is the right place
/// for it.
///
/// A layout overflow is reported as a FlutterError, so `takeException` catches
/// it. That is how the dropdowns which sized themselves to their widest item
/// and burst out of their boxes were found -- these tests exist mostly to stop
/// that happening again.
void main() {
  late Directory artRoot;

  setUp(() {
    artRoot = Directory.systemTemp.createTempSync('marmelade_editor_art_');
  });

  tearDown(() {
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  ArtistEdit artistEdit({
    String name = 'Koiflower,Bangler',
    ArtistKind kind = ArtistKind.unknown,
    List<AliasRow> aliases = const [],
    List<MembershipRow> members = const [],
    List<MembershipRow> memberOf = const [],
  }) =>
      ArtistEdit(
        id: 1,
        name: name,
        kind: kind,
        neverSplit: false,
        isVerified: false,
        trackCount: 3,
        aliases: aliases,
        members: members,
        memberOf: memberOf,
      );

  const albumEdit = AlbumEdit(
    id: 1,
    title: 'AD:HOUSE Winter 4',
    isVariousArtists: false,
    isVerified: false,
    trackCount: 18,
    releaseYear: 2024,
    albumArtistId: 7,
    albumArtistName: 'Diverse System',
    aliases: [
      AliasRow(id: 1, alias: 'アドハウス', kind: AliasKind.nativeScript),
    ],
  );

  const trackEdit = TrackEdit(
    id: 1,
    title: 'Feel Right',
    isVerified: false,
    trackNo: 2,
    albumId: 1,
    albumTitle: 'AD:HOUSE Winter 4',
    credits: [
      CreditEdit(artistId: 5, name: 'Koiflower', role: CreditRole.mainArtist),
      CreditEdit(artistId: 6, name: 'Bangler', role: CreditRole.featured),
    ],
    aliases: [],
  );

  Widget wrap(
    Widget child, {
    ArtistEdit? artist,
    AlbumEdit? album,
    TrackEdit? track,
  }) =>
      ProviderScope(
        overrides: [
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          artistEditProvider.overrideWith((ref, id) => Stream.value(artist)),
          albumEditProvider.overrideWith((ref, id) => Stream.value(album)),
          trackEditProvider.overrideWith((ref, id) => Stream.value(track)),
          trackArtworkChainProvider.overrideWith(
            (ref, id) => Stream.value(
              track == null
                  ? null
                  : TrackArtworkChain(
                      albumId: track.albumId,
                      albumTitle: track.albumTitle,
                    ),
            ),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          themeMode: ThemeMode.dark,
          darkTheme:
              buildTheme(seed: marmeladeSeed, brightness: Brightness.dark),
          home: Scaffold(body: child),
        ),
      );

  Future<void> open(WidgetTester tester, Widget app,
      {Size size = const Size(1200, 900)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Whether the Save button -- now in the chrome, not the editor's own
  /// widget tree -- would be enabled, per the bridge that drives it.
  bool saveEnabled(EditorSaveState state) => state.onSave != null;

  /// Chooses Romanisation for the empty alias field labelled [label], the way a
  /// person does, and returns what the field then holds.
  Future<String> chooseRomanisation(WidgetTester tester, String label) async {
    await tester.tap(find.byType(DropdownButtonFormField<AliasKind>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Romanisation').last);
    await tester.pumpAndSettle();
    return tester
        .widget<TextField>(find.widgetWithText(TextField, label))
        .controller!
        .text;
  }

  group('artist editor', () {
    testWidgets('shows every part of the artist', (tester) async {
      final saveState = EditorSaveState();
      await open(
        tester,
        wrap(
          ArtistEditorView(artistId: 1, onBack: _noop, saveState: saveState),
          artist: artistEdit(
            aliases: const [
              AliasRow(id: 1, alias: 'ピノキオピー', kind: AliasKind.nativeScript),
            ],
          ),
        ),
        // Tall enough that the lazy list builds every section: this test is
        // about what the editor offers, not about its scrolling.
        size: const Size(1200, 1800),
      );

      expect(find.text('Other names'), findsOne);
      expect(find.text('ピノキオピー'), findsOne);
      // Nothing recorded, so two small cards offer the things that could be
      // rather than a list of none: see "a group and a character" in
      // artist_character_editor_test.dart.
      expect(find.byKey(const Key('groups-compact')), findsOne);
      expect(find.byKey(const Key('character-compact')), findsOne);
      expect(find.byKey(const Key('groups-card')), findsNothing);
      // Links moved out to their own dialog, reached from the artist page --
      // see artist_links_dialog_test.dart.
      expect(find.text('Links'), findsNothing);
      // Both structural operations are offered, side by side, each with the one
      // button that does it.
      expect(find.text('Split into several artists'), findsOne);
      expect(find.text('Merge another artist into this one'), findsOne);
      expect(find.text('Split'), findsOne);
      expect(find.text('Merge'), findsOne);
      // Save is inert until something actually changes.
      expect(saveEnabled(saveState), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('romanises the name as it is in the form, not as stored',
        (tester) async {
      // The artist editor used to carry its own copy of the add-a-name row.
      // It shares the one the album and track editors use now, so a name
      // being corrected here is what a romanisation follows.
      await open(
        tester,
        wrap(
          ArtistEditorView(
              artistId: 1, onBack: _noop, saveState: EditorSaveState()),
          artist: artistEdit(name: 'Koiflower,Bangler'),
        ),
        size: const Size(1200, 1800),
      );

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'ピノキオピー');
      await tester.pump();

      expect(await chooseRomanisation(tester, 'Add a name'), 'Pinokiopii');
      expect(tester.takeException(), isNull);
    });

    testWidgets('adding a name still works from the shared row', (tester) async {
      // Nothing is stored here (the repository is not wired up in this file),
      // so this only checks the row is there and takes input.
      await open(
        tester,
        wrap(
          ArtistEditorView(
              artistId: 1, onBack: _noop, saveState: EditorSaveState()),
          artist: artistEdit(),
        ),
        size: const Size(1200, 1800),
      );

      expect(find.widgetWithText(TextField, 'Add a name'), findsOne);
      expect(find.byTooltip('Add'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a person has no members section', (tester) async {
      await open(
        tester,
        wrap(
          ArtistEditorView(
              artistId: 1, onBack: _noop, saveState: EditorSaveState()),
          artist: artistEdit(kind: ArtistKind.person),
        ),
      );
      expect(find.text('Members'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a group lists its members', (tester) async {
      await open(
        tester,
        wrap(
          ArtistEditorView(
              artistId: 1, onBack: _noop, saveState: EditorSaveState()),
          artist: artistEdit(
            name: 'Xista',
            kind: ArtistKind.group,
            members: const [
              MembershipRow(
                id: 1,
                artistId: 2,
                name: 'xi',
                kind: ArtistKind.person,
                role: 'composer',
                trackCount: 12,
              ),
            ],
          ),
        ),
        // The sections are a lazy list and Members now sits below a picture
        // section, so a short viewport never builds it.
        size: const Size(1200, 1800),
      );
      expect(find.text('Members'), findsOne);
      expect(find.text('xi'), findsOne);
      expect(find.textContaining('composer'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('typing a new name enables Save', (tester) async {
      final saveState = EditorSaveState();
      await open(
        tester,
        wrap(
          ArtistEditorView(artistId: 1, onBack: _noop, saveState: saveState),
          artist: artistEdit(name: 'LukHassh'),
        ),
      );
      expect(saveEnabled(saveState), isFalse);

      await tester.enterText(
        find.widgetWithText(TextField, 'LukHassh'),
        'LukHash',
      );
      await tester.pump();
      expect(saveEnabled(saveState), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a missing artist says so rather than showing a blank form',
        (tester) async {
      await open(
        tester,
        wrap(ArtistEditorView(
            artistId: 1, onBack: _noop, saveState: EditorSaveState())),
      );
      expect(find.text('That artist is gone'), findsOne);
    });

    testWidgets('lays out at the narrowest window the app allows',
        (tester) async {
      // Where the overflowing dropdowns showed up.
      await open(
        tester,
        wrap(
          ArtistEditorView(
              artistId: 1, onBack: _noop, saveState: EditorSaveState()),
          artist: artistEdit(kind: ArtistKind.group),
        ),
        size: const Size(860, 620),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('album editor', () {
    testWidgets('shows the release and its album artist', (tester) async {
      final saveState = EditorSaveState();
      await open(
        tester,
        wrap(
          AlbumEditorView(albumId: 1, onBack: _noop, saveState: saveState),
          album: albumEdit,
        ),
        // Picture, other titles and tags now sit above the album artist, so a
        // short viewport's lazy list never reaches it.
        size: const Size(1200, 1800),
      );

      expect(find.text('Diverse System'), findsOne);
      expect(find.text('Various artists'), findsOne);
      expect(find.widgetWithText(TextField, '2024'), findsOne);
      expect(saveEnabled(saveState), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lays out at the narrowest window', (tester) async {
      await open(
        tester,
        wrap(
          AlbumEditorView(
              albumId: 1, onBack: _noop, saveState: EditorSaveState()),
          album: albumEdit,
        ),
        size: const Size(860, 620),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('alias suggestions in the other editors', () {
    testWidgets('an album romanises its title', (tester) async {
      await open(
        tester,
        wrap(
          AlbumEditorView(
              albumId: 1, onBack: _noop, saveState: EditorSaveState()),
          album: const AlbumEdit(
            id: 1,
            title: 'ようこそジャパリパークへ',
            isVariousArtists: false,
            isVerified: false,
            trackCount: 8,
            aliases: [],
          ),
        ),
        size: const Size(1200, 1800),
      );

      expect(
        await chooseRomanisation(tester, 'Add a title'),
        'Youkosojaparipaaku e',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a track romanises its title', (tester) async {
      await open(
        tester,
        wrap(
          TrackEditorView(
              trackId: 1, onBack: _noop, saveState: EditorSaveState()),
          track: const TrackEdit(
            id: 1,
            title: 'メルト',
            isVerified: false,
            credits: [],
            aliases: [],
          ),
        ),
        size: const Size(1200, 2400),
      );

      expect(await chooseRomanisation(tester, 'Add a title'), 'Meruto');
      expect(tester.takeException(), isNull);
    });
  });

  group('track editor', () {
    testWidgets('shows the track and every credit with its role',
        (tester) async {
      await open(
        tester,
        wrap(
          TrackEditorView(
              trackId: 1, onBack: _noop, saveState: EditorSaveState()),
          track: trackEdit,
        ),
        size: const Size(1200, 1800),
      );

      expect(find.text('Credits'), findsOne);
      expect(find.text('Koiflower'), findsOne);
      expect(find.text('Bangler'), findsOne);
      expect(find.text('Main artist'), findsOne);
      expect(find.text('Featured'), findsOne);
      expect(find.byTooltip('Remove'), findsExactly(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('removing a credit enables Save', (tester) async {
      final saveState = EditorSaveState();
      await open(
        tester,
        wrap(
          TrackEditorView(trackId: 1, onBack: _noop, saveState: saveState),
          track: trackEdit,
        ),
        size: const Size(1200, 1800),
      );
      expect(saveEnabled(saveState), isFalse);

      await tester.tap(find.byTooltip('Remove').first);
      await tester.pump();

      expect(find.byTooltip('Remove'), findsOne);
      expect(saveEnabled(saveState), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lays out at the narrowest window', (tester) async {
      await open(
        tester,
        wrap(
          TrackEditorView(
              trackId: 1, onBack: _noop, saveState: EditorSaveState()),
          track: trackEdit,
        ),
        size: const Size(860, 620),
      );
      expect(tester.takeException(), isNull);
    });
  });

  // Last in the file: see loadPhoneFonts.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);
    setUp(() => debugTouch = true);
    tearDown(() => debugTouch = null);

    testWidgets('the buttons of the picture row leave the names readable',
        (tester) async {
      usePhoneScreen(tester, const Size(411, 2400));
      await open(
        tester,
        wrap(
          TrackEditorView(
              trackId: 1, onBack: _noop, saveState: EditorSaveState()),
          track: trackEdit,
        ),
        size: const Size(411, 2400),
      );
      final row = find.byType(TrackArtworkChainSection);
      final names = find.descendant(of: row, matching: find.text('Feel Right'));
      final button = find.descendant(of: row, matching: find.byType(IconButton));
      expect(names, findsOneWidget);
      expect(button, findsWidgets);
      for (final element in button.evaluate()) {
        final rect = tester.getRect(find.byWidget(element.widget));
        expect(rect.overlaps(tester.getRect(names)), isFalse);
      }
    });

    testWidgets('the name of what is edited fits the smallest title bar', (tester) async {
      debugTouch = false;
      appLanguage = AppLanguage.french;
      addTearDown(() => appLanguage = AppLanguage.english);
      // Less the window's own buttons and the margins.
      const strip = Size(238, 56);
      usePhoneScreen(tester, const Size(392, 395));
      for (final (child, name) in [
        (
          wrap(
            ArtistEditorChrome(artistId: 1, onBack: _noop, saveState: EditorSaveState()),
            artist: artistEdit(kind: ArtistKind.group),
          ),
          artistEdit(kind: ArtistKind.group).name,
        ),
        (wrap(AlbumEditorChrome(albumId: 1, onBack: _noop, saveState: EditorSaveState()), album: albumEdit), albumEdit.title),
        (wrap(TrackEditorChrome(trackId: 1, onBack: _noop, saveState: EditorSaveState()), track: trackEdit), trackEdit.title),
      ]) {
        await open(tester, child, size: strip);
        expect(tester.takeException(), isNull, reason: name);
        expect(find.byTooltip('Enregistrer'), findsOneWidget);
        expect(tester.getSize(find.text(name).first).width, greaterThan(50), reason: name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    // And in a small window on a computer: the smallest there is, and the
    // narrowest that keeps the rail, which takes 80 of it.
    for (final (size, touch, page) in [
      (phoneSize, true, phoneSize),
      (smallPhoneSize, true, smallPhoneSize),
      (const Size(392, 395), false, const Size(392, 395)),
      (const Size(720, 400), false, const Size(640, 400)),
    ]) {
      final editors = <String, Widget Function()>{
        'artist': () => wrap(
              ArtistEditorView(
                  artistId: 1, onBack: _noop, saveState: EditorSaveState()),
              artist: artistEdit(kind: ArtistKind.group),
            ),
        'album': () => wrap(
              AlbumEditorView(
                  albumId: 1, onBack: _noop, saveState: EditorSaveState()),
              album: albumEdit,
            ),
        'track': () => wrap(
              TrackEditorView(
                  trackId: 1, onBack: _noop, saveState: EditorSaveState()),
              track: trackEdit,
            ),
      };
      for (final MapEntry(key: name, value: build) in editors.entries) {
        testWidgets('the $name editor fits ${size.width.round()} across',
            (tester) async {
          debugTouch = touch;
          usePhoneScreen(tester, size);
          await open(tester, build(), size: page);
          expect(tester.takeException(), isNull);
          // To the bottom: what is off the screen is not laid out yet.
          for (var i = 0; i < 8; i++) {
            await tester.drag(
              find.byType(Scrollable).first,
              const Offset(0, -400),
              warnIfMissed: false,
            );
            await tester.pump(const Duration(milliseconds: 60));
            expect(tester.takeException(), isNull);
          }
        });
      }
    }
  });
}

void _noop() {}
