import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart' show AliasRow;
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/edit/copyright_editor_view.dart';
import 'package:marmelade/features/edit/editor_save_state.dart';
import 'package:marmelade/services/art/art_store.dart';

/// The copyright editor: its fields and Save, its other titles, its characters,
/// and deleting it.
///
/// What each write does is covered against a real schema in
/// test/data/copyright_repository_test.dart; here the repository is a recording
/// fake, and what is checked is that the editor asks for the right thing. The
/// artist picker behind "Add a character" does read the database, so that one
/// part runs against a real one.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late _FakeCopyrights fake;
  late EditorSaveState saveState;
  final backs = <String>[];
  final opened = <int>[];

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_copyright_edit_');
    fake = _FakeCopyrights(db);
    saveState = EditorSaveState();
    backs.clear();
    opened.clear();
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  const madokaKaname = CharacterRef(
    id: 7,
    name: 'Madoka Kaname',
    copyrightId: 40,
    copyrightName: 'Puella Magi Madoka Magica',
    voices: [ArtistRef(id: 2, name: 'Aoi Yuki')],
  );
  const homura = CharacterRef(id: 8, name: 'Homura Akemi', copyrightId: 40);

  CopyrightEdit edit({
    String name = 'Puella Magi Madoka Magica',
    String? description = 'An anime.',
    List<AliasRow> aliases = const [
      AliasRow(id: 3, alias: 'Mahou Shoujo', kind: AliasKind.alias),
    ],
    List<CharacterRef> characters = const [madokaKaname, homura],
  }) =>
      CopyrightEdit(
        id: 40,
        name: name,
        description: description,
        aliases: aliases,
        characters: characters,
        trackCount: 3,
        albumCount: 1,
      );

  Future<void> open(WidgetTester tester, {CopyrightEdit? copyright}) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          copyrightRepositoryProvider.overrideWithValue(fake),
          copyrightEditProvider(40).overrideWith(
            (ref) => Stream.value(copyright),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CopyrightEditorView(
              copyrightId: 40,
              onBack: () => backs.add('back'),
              saveState: saveState,
              onOpenArtist: opened.add,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> openEdit(WidgetTester tester) => open(tester, copyright: edit());

  bool saveEnabled() => saveState.onSave != null;

  group('the form', () {
    testWidgets('has the sections, with what is stored in the fields',
        (tester) async {
      await openEdit(tester);

      for (final title in [
        'Name',
        'Picture',
        'Other titles',
        'Characters',
        'Delete',
      ]) {
        expect(find.text(title), findsWidgets, reason: title);
      }
      expect(find.widgetWithText(TextField, 'Puella Magi Madoka Magica'),
          findsOneWidget);
      expect(find.widgetWithText(TextField, 'An anime.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps Save inert until something changes', (tester) async {
      await openEdit(tester);

      expect(saveEnabled(), isFalse);

      await tester.enterText(
        find.widgetWithText(TextField, 'Puella Magi Madoka Magica'),
        'Madoka Magica',
      );
      await tester.pump();
      expect(saveEnabled(), isTrue);

      // And back to what is stored: nothing to save.
      await tester.enterText(
        find.widgetWithText(TextField, 'Madoka Magica'),
        'Puella Magi Madoka Magica',
      );
      await tester.pump();
      expect(saveEnabled(), isFalse);
    });

    testWidgets('notes alone are a change too', (tester) async {
      await openEdit(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'An anime.'),
        'An anime, with notes.',
      );
      await tester.pump();
      expect(saveEnabled(), isTrue);

      await tester.enterText(
        find.widgetWithText(TextField, 'An anime, with notes.'),
        'An anime.',
      );
      await tester.pump();
      expect(saveEnabled(), isFalse);
    });

    testWidgets('saves the name and notes as typed', (tester) async {
      await openEdit(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Puella Magi Madoka Magica'),
        '  Madoka Magica  ',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'An anime.'),
        'Four girls, one wish each.',
      );
      await tester.pump();
      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(fake.calls, ['save 40 "  Madoka Magica  " "Four girls, one wish each."']);
      expect(find.text('Saved'), findsOneWidget);
    });

    testWidgets('says so when nothing was saved, rather than claiming it was',
        (tester) async {
      await openEdit(tester);
      fake.saves = false;

      await tester.enterText(
        find.widgetWithText(TextField, 'Puella Magi Madoka Magica'),
        'Fate/stay night',
      );
      await tester.pump();
      saveState.onSave!();
      await tester.pumpAndSettle();

      expect(find.textContaining('Not saved'), findsOneWidget);
      expect(find.text('Saved'), findsNothing);
    });

    testWidgets('a copyright that is gone says so, with a way back',
        (tester) async {
      await open(tester);

      expect(find.text('That copyright is gone'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Back'));
      await tester.pumpAndSettle();
      expect(backs, ['back']);
    });
  });

  group('other titles', () {
    testWidgets('lists them, and adds one', (tester) async {
      await openEdit(tester);

      expect(find.text('Mahou Shoujo'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Add a title'),
        'まどか☆マギカ',
      );
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();

      expect(fake.calls, ['alias+ 40 まどか☆マギカ alias']);
    });

    testWidgets('removes one', (tester) async {
      await openEdit(tester);

      // The chip's own delete button.
      await tester.tap(find.byIcon(Icons.cancel).first);
      await tester.pumpAndSettle();

      expect(fake.calls, ['alias- 3']);
    });
  });

  group('characters', () {
    testWidgets('lists each, with who plays it', (tester) async {
      await openEdit(tester);

      expect(find.text('Madoka Kaname'), findsOneWidget);
      expect(find.text('Voiced by Aoi Yuki'), findsOneWidget);
      expect(find.text('Homura Akemi'), findsOneWidget);
      expect(find.text('No voice recorded'), findsOneWidget);
    });

    testWidgets('says so when there are none', (tester) async {
      await open(tester, copyright: edit(characters: const []));

      expect(find.text('No characters yet.'), findsOneWidget);
    });

    testWidgets('opens one from its row', (tester) async {
      await openEdit(tester);

      await tester.tap(find.text('Homura Akemi'));
      await tester.pumpAndSettle();

      expect(opened, [8]);
    });

    testWidgets('takes one out of the copyright, and leaves it a character',
        (tester) async {
      await openEdit(tester);

      await tester.tap(find.byTooltip('Take out of this copyright').first);
      await tester.pumpAndSettle();

      expect(fake.calls, ['franchise 7 none']);
    });

    testWidgets('adds an artist as a character, making them one first',
        (tester) async {
      final artist = await db.into(db.artists).insert(
            ArtistsCompanion.insert(name: 'Sayaka Miki', nameKey: 'sayaka miki'),
          );
      await openEdit(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Add a character'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'sayaka');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sayaka Miki'));
      await tester.pumpAndSettle();

      expect(fake.calls, ['define $artist', 'franchise $artist 40']);
    });

    testWidgets('does not make a character of one that already is',
        (tester) async {
      final artist = await db.into(db.artists).insert(
            ArtistsCompanion.insert(
              name: 'Kyubey',
              nameKey: 'kyubey',
              kind: const Value(ArtistKind.character),
            ),
          );
      await openEdit(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Add a character'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'kyubey');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kyubey'));
      await tester.pumpAndSettle();

      expect(fake.calls, ['franchise $artist 40']);
    });

    testWidgets('does not offer the characters that are already here',
        (tester) async {
      // Two artists with one name each: only the one that is not already in the
      // copyright can be found.
      await db.into(db.artists).insert(
            ArtistsCompanion.insert(
              id: const Value(7),
              name: 'Madoka Kaname',
              nameKey: 'madoka kaname',
              kind: const Value(ArtistKind.character),
            ),
          );
      await openEdit(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Add a character'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'madoka');
      await tester.pumpAndSettle();

      // Offered nowhere in the picker: the only "Madoka Kaname" on screen is the
      // row behind it, in the editor's own list.
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Madoka Kaname'),
        ),
        findsNothing,
      );
    });
  });

  group('deleting', () {
    testWidgets('asks first, and says what stays', (tester) async {
      await openEdit(tester);

      await tester.tap(find.text('Delete Puella Magi Madoka Magica'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Puella Magi Madoka Magica?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('characters, albums and songs stay'),
        ),
        findsOneWidget,
      );
      expect(fake.calls, isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(fake.calls, isEmpty);
      expect(backs, isEmpty);
    });

    testWidgets('deletes once it is confirmed, and goes back', (tester) async {
      await openEdit(tester);

      await tester.tap(find.text('Delete Puella Magi Madoka Magica'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(fake.calls, ['delete 40']);
      expect(backs, ['back']);
    });
  });

  group('the title bar', () {
    testWidgets('shows the name and what is in it, and a Save that follows '
        'the form', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            copyrightEditProvider(40)
                .overrideWith((ref) => Stream.value(edit())),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CopyrightEditorChrome(
                copyrightId: 40,
                onBack: () => backs.add('back'),
                saveState: saveState,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('2 characters · 3 tracks'), findsOneWidget);

      // Inert while the form is clean...
      FilledButton save() => tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save'),
          );
      expect(save().onPressed, isNull);

      // ...and live once the form says it is not.
      saveState.update(dirty: true, saving: false, onSave: () {});
      await tester.pump();
      expect(save().onPressed, isNotNull);

      saveState.update(dirty: true, saving: true, onSave: () {});
      await tester.pump();
      expect(save().onPressed, isNull, reason: 'not while it is saving');

      await tester.tap(find.byTooltip('Back'));
      expect(backs, ['back']);
    });
  });
}

/// Records what the editor asks for, and answers without anything to write to.
class _FakeCopyrights extends CopyrightRepository {
  _FakeCopyrights(MarmeladeDatabase db)
      : super(db: db, searchIndexer: SearchIndexer(db));

  final calls = <String>[];
  bool saves = true;

  @override
  Future<bool> save(int id, {required String name, String? description}) async {
    calls.add('save $id "$name" "${description ?? ''}"');
    return saves;
  }

  @override
  Future<void> addAlias(
    int copyrightId,
    String alias, {
    AliasKind kind = AliasKind.alias,
    String? locale,
  }) async =>
      calls.add('alias+ $copyrightId $alias ${kind.name}');

  @override
  Future<void> removeAlias(int aliasId) async => calls.add('alias- $aliasId');

  @override
  Future<void> delete(int id) async => calls.add('delete $id');

  @override
  Future<void> defineCharacter(int artistId) async =>
      calls.add('define $artistId');

  @override
  Future<void> setCharacterCopyright(int characterId, int? copyrightId) async =>
      calls.add('franchise $characterId ${copyrightId ?? 'none'}');
}
