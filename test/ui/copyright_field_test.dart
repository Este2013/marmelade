import 'dart:io';

import 'package:drift/drift.dart' show Value;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/lyrics_repository.dart' show TrackLyrics;
import 'package:marmelade/domain/models/library_views.dart' show ArtistRef;
import 'package:marmelade/features/edit/album_editor_view.dart';
import 'package:marmelade/features/edit/copyright_field.dart';
import 'package:marmelade/features/edit/editor_save_state.dart';
import 'package:marmelade/features/edit/track_editor_view.dart';
import 'package:marmelade/services/art/art_store.dart';

/// Which franchise an album or a song says it is from, in its editor.
///
/// The choice is part of the form, written with Save like the album artist or the
/// album a song is on. A song that says nothing follows its album, and the editor
/// says so -- otherwise a song in a franchise would read as filed nowhere.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late _FakeCopyrights fake;
  late EditorSaveState saveState;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_copyright_field_');
    fake = _FakeCopyrights(db);
    saveState = EditorSaveState();
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  group('the section by itself', () {
    Future<void> pump(
      WidgetTester tester, {
      String? name,
      String? followedName,
      bool enabled = true,
      VoidCallback? onChoose,
      VoidCallback? onClear,
    }) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CopyrightFieldSection(
              subtitle: 'Where it is from.',
              name: name,
              followedName: followedName,
              enabled: enabled,
              onChoose: onChoose ?? () {},
              onClear: onClear ?? () {},
            ),
          ),
        ),
      );
    }

    testWidgets('says where it is filed, and offers to change or clear it',
        (tester) async {
      await pump(tester, name: 'Madoka');

      expect(find.text('Copyright'), findsOneWidget);
      expect(find.text('Madoka'), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
      expect(find.byTooltip('Clear'), findsOneWidget);
    });

    testWidgets('says what it follows when it says nothing itself, and has '
        'nothing to clear', (tester) async {
      await pump(tester, followedName: 'Madoka');

      expect(find.text('Follows its album: Madoka'), findsOneWidget);
      expect(find.text('Choose'), findsOneWidget);
      expect(find.byTooltip('Clear'), findsNothing);
    });

    testWidgets('its own beats what it would follow', (tester) async {
      await pump(tester, name: 'Fate', followedName: 'Madoka');

      expect(find.text('Fate'), findsOneWidget);
      expect(find.textContaining('Follows'), findsNothing);
    });

    testWidgets('says it is filed nowhere', (tester) async {
      await pump(tester);

      expect(find.text('Not filed under any copyright'), findsOneWidget);
      expect(find.text('Choose'), findsOneWidget);
    });

    testWidgets('calls back to choose and to clear', (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        name: 'Madoka',
        onChoose: () => calls.add('choose'),
        onClear: () => calls.add('clear'),
      );

      await tester.tap(find.text('Change'));
      await tester.tap(find.byTooltip('Clear'));

      expect(calls, ['choose', 'clear']);
    });

    testWidgets('does neither while a save is under way', (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        name: 'Madoka',
        enabled: false,
        onChoose: () => calls.add('choose'),
        onClear: () => calls.add('clear'),
      );

      await tester.tap(find.text('Change'));
      await tester.tap(find.byTooltip('Clear'));

      expect(calls, isEmpty);
    });
  });

  Widget scope(Widget child, {AlbumEdit? album, TrackEdit? track}) =>
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          copyrightRepositoryProvider.overrideWithValue(fake),
          albumEditProvider.overrideWith((ref, id) => Stream.value(album)),
          trackEditProvider.overrideWith((ref, id) => Stream.value(track)),
          // The lyrics section reads its own stream, which is live drift unless
          // answered here: cancelling one leaves a cleanup timer behind.
          trackLyricsProvider.overrideWith(
            (ref, id) => Stream.value(TrackLyrics(trackId: id)),
          ),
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
        child: MaterialApp(home: Scaffold(body: child)),
      );

  Future<void> open(WidgetTester tester, Widget app) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  bool saveEnabled() => saveState.onSave != null;

  /// Chooses [name] in the picker that is open, making it first.
  Future<void> choose(WidgetTester tester, String name) async {
    await tester.tap(find.byType(OutlinedButton).last);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(name),
    ));
    await tester.pumpAndSettle();
  }

  group('the album editor', () {
    AlbumEdit album({int? copyrightId, String? copyrightName}) => AlbumEdit(
          id: 1,
          title: 'Soundtrack',
          isVariousArtists: false,
          isVerified: false,
          trackCount: 3,
          aliases: const [],
          copyrightId: copyrightId,
          copyrightName: copyrightName,
        );

    Future<int> insertAlbum() => db.into(db.albums).insert(
          AlbumsCompanion.insert(title: 'Soundtrack', nameKey: 'soundtrack'),
        );

    Widget editor() => AlbumEditorView(
          albumId: 1,
          onBack: () {},
          saveState: saveState,
        );

    testWidgets('says where the album is filed', (tester) async {
      await open(tester, scope(editor(),
          album: album(copyrightId: 40, copyrightName: 'Madoka')));

      expect(find.text('Madoka'), findsOneWidget);
      expect(find.textContaining('Every song on it follows'), findsOneWidget);
      expect(saveEnabled(), isFalse);
    });

    testWidgets('files it under a franchise that is chosen, with Save',
        (tester) async {
      await insertAlbum();
      final fate = (await fake.create('Fate/stay night'))!;
      await open(tester, scope(editor(), album: album()));

      await choose(tester, 'Fate/stay night');

      expect(find.text('Fate/stay night'), findsOneWidget);
      expect(saveEnabled(), isTrue);
      expect(fake.calls, isEmpty, reason: 'nothing is written before Save');

      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, ['album 1 $fate']);
    });

    testWidgets('takes it out of one, with Save', (tester) async {
      await insertAlbum();
      await open(tester, scope(editor(),
          album: album(copyrightId: 40, copyrightName: 'Madoka')));

      await tester.tap(find.byTooltip('Clear'));
      await tester.pump();
      expect(saveEnabled(), isTrue);

      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, ['album 1 none']);
    });

    testWidgets('writes nothing about it when it was not touched',
        (tester) async {
      await insertAlbum();
      await open(tester, scope(editor(),
          album: album(copyrightId: 40, copyrightName: 'Madoka')));

      // Something else on the form changes, and that is all that is saved.
      await tester.enterText(
        find.widgetWithText(TextField, 'Soundtrack'),
        'Soundtrack II',
      );
      await tester.pump();
      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, isEmpty);
    });
  });

  group('the track editor', () {
    TrackEdit track({
      int? copyrightId,
      String? copyrightName,
      String? albumCopyrightName,
    }) =>
        TrackEdit(
          id: 1,
          title: 'Theme',
          isVerified: false,
          trackNo: 1,
          albumId: 1,
          albumTitle: 'Soundtrack',
          credits: const [],
          aliases: const [],
          copyrightId: copyrightId,
          copyrightName: copyrightName,
          albumCopyrightName: albumCopyrightName,
        );

    Future<void> insertTrack() async {
      await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Soundtrack', nameKey: 'soundtrack'),
          );
      await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Theme',
              nameKey: 'theme',
              albumId: const Value(1),
            ),
          );
    }

    Widget editor() => TrackEditorView(
          trackId: 1,
          onBack: () {},
          saveState: saveState,
        );

    testWidgets('says a song follows its album until it says otherwise',
        (tester) async {
      await open(tester, scope(editor(),
          track: track(albumCopyrightName: 'Madoka')));

      expect(find.text('Follows its album: Madoka'), findsOneWidget);
      expect(saveEnabled(), isFalse);
    });

    testWidgets('says where a song of its own is filed', (tester) async {
      await open(
        tester,
        scope(
          editor(),
          track: track(
            copyrightId: 41,
            copyrightName: 'Fate',
            albumCopyrightName: 'Madoka',
          ),
        ),
      );

      expect(find.text('Fate'), findsOneWidget);
      expect(find.textContaining('Follows'), findsNothing);
    });

    testWidgets('files a song under a franchise of its own, with Save',
        (tester) async {
      await insertTrack();
      final fate = (await fake.create('Fate/stay night'))!;
      await open(tester, scope(editor(),
          track: track(albumCopyrightName: 'Madoka')));

      await choose(tester, 'Fate/stay night');

      expect(saveEnabled(), isTrue);
      expect(fake.calls, isEmpty);

      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, ['track 1 $fate']);
    });

    testWidgets('writes nothing about it when it was not touched',
        (tester) async {
      await insertTrack();
      await open(
        tester,
        scope(
          editor(),
          track: track(
            copyrightId: 41,
            copyrightName: 'Fate',
            albumCopyrightName: 'Madoka',
          ),
        ),
      );

      // Something else on the form changes, and that is all that is saved.
      await tester.enterText(
        find.widgetWithText(TextField, 'Theme'),
        'Theme (Reprise)',
      );
      await tester.pump();
      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, isEmpty);
    });

    testWidgets('sends it back to following its album, with Save',
        (tester) async {
      await insertTrack();
      await open(
        tester,
        scope(
          editor(),
          track: track(
            copyrightId: 41,
            copyrightName: 'Fate',
            albumCopyrightName: 'Madoka',
          ),
        ),
      );

      await tester.tap(find.byTooltip('Clear'));
      await tester.pump();
      // And it says what it follows again straight away.
      expect(find.text('Follows its album: Madoka'), findsOneWidget);
      expect(saveEnabled(), isTrue);

      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, ['track 1 none']);
    });

    testWidgets('says who a song is about, and a removal is written with Save',
        (tester) async {
      await insertTrack();
      Future<int> character(String name) => db.into(db.artists).insert(
          ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase()));
      final lune = await character('Lune');
      final sciel = await character('Sciel');
      await db.into(db.trackSubjects).insert(
          TrackSubjectsCompanion.insert(trackId: 1, artistId: lune));
      await db.into(db.trackSubjects).insert(TrackSubjectsCompanion.insert(
          trackId: 1, artistId: sciel, sortOrder: const Value(1)));
      final edit = TrackEdit(
        id: 1,
        title: 'Theme',
        isVerified: false,
        trackNo: 1,
        albumId: 1,
        albumTitle: 'Soundtrack',
        credits: const [],
        aliases: const [],
        subjects: [ArtistRef(id: lune, name: 'Lune'), ArtistRef(id: sciel, name: 'Sciel')],
      );
      await open(tester, scope(editor(), track: edit));

      expect(find.byKey(const Key('theme-of')), findsOneWidget);
      expect(find.byKey(ValueKey('theme-of-$lune')), findsOneWidget);
      expect(saveEnabled(), isFalse);

      await tester.tap(find.descendant(
        of: find.byKey(ValueKey('theme-of-$sciel')),
        matching: find.byTooltip('Remove'),
      ));
      await tester.pump();
      expect(find.byKey(ValueKey('theme-of-$sciel')), findsNothing);
      expect(saveEnabled(), isTrue);

      saveState.onSave!();
      await tester.pumpAndSettle();
      final rows = await db.select(db.trackSubjects).get();
      expect([for (final r in rows) r.artistId], [lune]);
      expect(fake.calls, isEmpty, reason: 'nothing about its franchise');
    });
  });
}

/// Records what the editors file, and answers the pickers from a real database.
class _FakeCopyrights extends CopyrightRepository {
  _FakeCopyrights(MarmeladeDatabase db)
      : super(db: db, searchIndexer: SearchIndexer(db));

  final calls = <String>[];

  @override
  Future<void> setAlbumCopyright(int albumId, int? copyrightId, {bool verified = true}) async =>
      calls.add('album $albumId ${copyrightId ?? 'none'}');

  @override
  Future<void> setTrackCopyright(int trackId, int? copyrightId, {bool verified = true}) async =>
      calls.add('track $trackId ${copyrightId ?? 'none'}');
}
