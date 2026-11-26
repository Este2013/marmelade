import 'dart:async';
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
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/edit/artist_editor_view.dart';
import 'package:marmelade/features/edit/editor_save_state.dart';
import 'package:marmelade/services/art/art_store.dart';

/// What the artist editor does about fictional characters.
///
/// An artist with nothing recorded as a group is offered two small cards in place
/// of an empty "Part of" list: a group they are in, or a fictional character
/// somebody else plays. Choosing the second is immediate -- the cards that follow
/// write as they are filled in -- and gives them somebody who plays them and
/// somewhere they are from.
///
/// A card with something in it is a card in full; one with nothing is a small one
/// under them, with a plus. [Key]s tell the two forms apart: the small card's
/// title is the full card's title, so the words alone cannot.
///
/// The repository is a recording fake (what the writes do is covered in
/// test/data/copyright_repository_test.dart); the artist stream is one the test
/// can push into, so "the editor reloads after a write" is the real shape and
/// not a guess. The pickers read the database, so that part is real.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late _FakeCopyrights fake;
  late StreamController<ArtistEdit?> artist;
  late EditorSaveState saveState;
  final opened = <String>[];

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_character_edit_');
    fake = _FakeCopyrights(db);
    artist = StreamController<ArtistEdit?>();
    saveState = EditorSaveState();
    opened.clear();
  });

  tearDown(() async {
    // Not awaited: a controller that nothing has listened to never completes its
    // close, so awaiting it would hang a test that failed before subscribing --
    // and the run would stop instead of reporting the failure.
    unawaited(artist.close());
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  ArtistEdit edit({
    ArtistKind kind = ArtistKind.unknown,
    List<ArtistRef> voices = const [],
    int? copyrightId,
    String? copyrightName,
    List<MembershipRow> memberOf = const [],
  }) =>
      ArtistEdit(
        id: 7,
        name: 'Madoka Kaname',
        kind: kind,
        neverSplit: false,
        isVerified: false,
        trackCount: 3,
        aliases: const [],
        members: const [],
        memberOf: memberOf,
        voices: voices,
        copyrightId: copyrightId,
        copyrightName: copyrightName,
      );

  /// Opens the editor on [first], leaving it on screen.
  Future<void> open(WidgetTester tester, ArtistEdit first) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    artist.add(first);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          copyrightRepositoryProvider.overrideWithValue(fake),
          artistEditProvider.overrideWith((ref, id) => artist.stream),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ArtistEditorView(
              artistId: 7,
              onBack: () {},
              saveState: saveState,
              onOpenArtist: (id) => opened.add('artist $id'),
              onOpenCopyright: (id) => opened.add('copyright $id'),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  bool saveEnabled() => saveState.onSave != null;

  Future<int> artistRow(
    String name, {
    ArtistKind kind = ArtistKind.person,
    int? id,
  }) =>
      db.into(db.artists).insert(
            ArtistsCompanion.insert(
              id: id == null ? const Value.absent() : Value(id),
              name: name,
              nameKey: name.toLowerCase(),
              kind: Value(kind),
            ),
          );

  group('an artist nobody is recorded for', () {
    testWidgets('is offered a group and a character, as small cards, not an '
        'empty list', (tester) async {
      await open(tester, edit());

      expect(find.byKey(const Key('groups-compact')), findsOneWidget);
      expect(find.byKey(const Key('character-compact')), findsOneWidget);
      expect(find.byTooltip('Add to a group'), findsOneWidget);
      expect(find.byTooltip('Define as a fictional character'), findsOneWidget);
      // The card that used to hold both, and the words it did it with.
      expect(find.text('Group or character'), findsNothing);
      expect(find.textContaining('Is this artist in a group'), findsNothing);
      // What a character has is not offered to an artist who is not one.
      expect(find.byKey(const Key('voices-compact')), findsNothing);
      expect(find.byKey(const Key('copyright-compact')), findsNothing);
      // And nothing is a card in full: there is nothing to list.
      expect(find.byKey(const Key('groups-card')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('can be made a character from there, at once', (tester) async {
      await open(tester, edit());

      await tester.tap(find.byTooltip('Define as a fictional character'));
      await tester.pumpAndSettle();
      // The write goes through, and the editor is told what it now is.
      expect(fake.calls, ['define 7']);
      artist.add(edit(kind: ArtistKind.character));
      await tester.pumpAndSettle();

      // Nobody has said who plays them yet, or where they are from: so they are
      // small cards, waiting.
      expect(find.byKey(const Key('voices-compact')), findsOneWidget);
      expect(find.byKey(const Key('copyright-compact')), findsOneWidget);
      expect(find.byKey(const Key('voices-card')), findsNothing);
      expect(find.byKey(const Key('copyright-card')), findsNothing);
      // Done: it is a character, so the choice has gone.
      expect(find.byKey(const Key('character-compact')), findsNothing);
      // And the form is not left thinking something is unsaved: the kind it
      // holds is the kind that is stored.
      expect(saveEnabled(), isFalse);
    });

    testWidgets('shows what a character has when Character is picked in the '
        'kind menu, and saves it with the form', (tester) async {
      await open(tester, edit());

      // Never set, so shown as a person.
      await tester.tap(find.byTooltip('Kind: Person'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Character'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('voices-compact')), findsOneWidget);
      expect(find.byKey(const Key('copyright-compact')), findsOneWidget);
      // A change to the form, like any other: it is written with Save.
      expect(saveEnabled(), isTrue);
      expect(fake.calls, isEmpty);
    });

    testWidgets('can still be put in a group', (tester) async {
      await open(tester, edit());

      await tester.tap(find.byTooltip('Add to a group'));
      await tester.pumpAndSettle();

      expect(find.text('Add Madoka Kaname to a group'), findsOneWidget);
    });
  });

  group('an artist in a group', () {
    testWidgets('keeps the list of groups, and is offered nothing else',
        (tester) async {
      await open(
        tester,
        edit(
          kind: ArtistKind.person,
          memberOf: const [
            MembershipRow(
              id: 1,
              artistId: 9,
              name: 'Poppin\'Party',
              kind: ArtistKind.group,
              trackCount: 20,
            ),
          ],
        ),
      );

      expect(find.byKey(const Key('groups-card')), findsOneWidget);
      expect(find.text('Poppin\'Party'), findsOneWidget);
      // In one, so no small card to say they could be: and no offer to make them
      // a character, which was only ever for an artist with nothing recorded.
      expect(find.byKey(const Key('groups-compact')), findsNothing);
      expect(find.byKey(const Key('character-compact')), findsNothing);
    });
  });

  group('a character', () {
    testWidgets('has no choice to make, and still has its own Part of',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      expect(find.byKey(const Key('character-compact')), findsNothing);
      // In no group: a small card, like the two it sits beside.
      expect(find.byKey(const Key('groups-compact')), findsOneWidget);
      expect(find.byKey(const Key('groups-card')), findsNothing);
      expect(find.text('Not recorded as part of any group.'), findsNothing);
    });

    group('voiced by', () {
      testWidgets('lists who plays them, and opens one', (tester) async {
        await open(
          tester,
          edit(
            kind: ArtistKind.character,
            voices: const [
              ArtistRef(id: 2, name: 'Aoi Yuki'),
              ArtistRef(id: 5, name: 'Another Voice'),
            ],
          ),
        );

        expect(find.text('Aoi Yuki'), findsOneWidget);
        expect(find.text('Another Voice'), findsOneWidget);

        await tester.tap(find.text('Another Voice'));
        await tester.pumpAndSettle();
        expect(opened, ['artist 5']);
      });

      testWidgets('takes one off', (tester) async {
        await open(
          tester,
          edit(
            kind: ArtistKind.character,
            voices: const [ArtistRef(id: 2, name: 'Aoi Yuki')],
          ),
        );

        // The voice's own remove button: the first, ahead of the one in Part of.
        await tester.tap(find.byTooltip('Remove').first);
        await tester.pumpAndSettle();

        expect(fake.calls, ['voice- 7 2']);
      });

      testWidgets('adds a real artist, and offers neither a character nor '
          'somebody who is already one of them', (tester) async {
        final aoi = await artistRow('Aoi Yuki');
        await artistRow('Aoi Character', kind: ArtistKind.character);
        final already = await artistRow('Aoi Already');
        fake.characters = {2}; // the character from the second row, by id
        await open(
          tester,
          edit(
            kind: ArtistKind.character,
            voices: [ArtistRef(id: already, name: 'Aoi Already')],
          ),
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Add a voice'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'aoi');
        await tester.pumpAndSettle();

        expect(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.text('Aoi Yuki')),
          findsOneWidget,
        );
        expect(
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Aoi Character')),
          findsNothing,
          reason: 'a character is not who plays a character',
        );
        expect(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.text('Aoi Already')),
          findsNothing,
          reason: 'already one of them',
        );

        await tester.tap(find.descendant(
            of: find.byType(AlertDialog), matching: find.text('Aoi Yuki')));
        await tester.pumpAndSettle();

        expect(fake.calls, ['voice+ 7 $aoi']);
      });
    });

    group('copyright', () {
      testWidgets('names where they are from, and opens it', (tester) async {
        await open(
          tester,
          edit(
            kind: ArtistKind.character,
            copyrightId: 40,
            copyrightName: 'Puella Magi Madoka Magica',
          ),
        );

        expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Change'), findsOneWidget);

        await tester.tap(find.text('Puella Magi Madoka Magica'));
        await tester.pumpAndSettle();
        expect(opened, ['copyright 40']);
      });

      testWidgets('takes them out of it', (tester) async {
        await open(
          tester,
          edit(
            kind: ArtistKind.character,
            copyrightId: 40,
            copyrightName: 'Puella Magi Madoka Magica',
          ),
        );

        await tester.tap(find.byTooltip('Take out of this copyright'));
        await tester.pumpAndSettle();

        expect(fake.calls, ['franchise 7 none']);
      });

      testWidgets('puts them in one that is chosen from the list',
          (tester) async {
        final madoka = (await fake.create('Puella Magi Madoka Magica'))!;
        await open(tester, edit(kind: ArtistKind.character));

        await tester.tap(find.byTooltip('Choose a copyright'));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Puella Magi Madoka Magica'),
        ));
        await tester.pumpAndSettle();

        expect(fake.calls, ['franchise 7 $madoka']);
      });

      testWidgets('can make the franchise on the way, when it is not there yet',
          (tester) async {
        await open(tester, edit(kind: ArtistKind.character));

        await tester.tap(find.byTooltip('Choose a copyright'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Touhou Project');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create copyright'));
        await tester.pumpAndSettle();

        final made = await db.select(db.copyrights).get();
        expect(made.map((c) => c.name), ['Touhou Project']);
        expect(fake.calls, ['franchise 7 ${made.single.id}']);
      });

      testWidgets('does not offer the one they are already in', (tester) async {
        await fake.create('Fate/stay night');
        final madoka = (await fake.create('Puella Magi Madoka Magica'))!;
        await open(
          tester,
          edit(
            kind: ArtistKind.character,
            copyrightId: madoka,
            copyrightName: 'Puella Magi Madoka Magica',
          ),
        );

        await tester.tap(find.text('Change'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Puella Magi Madoka Magica'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Fate/stay night'),
          ),
          findsOneWidget,
        );
      });
    });
  });
}

/// Records what the editor writes, and answers the reads from a real database.
class _FakeCopyrights extends CopyrightRepository {
  _FakeCopyrights(MarmeladeDatabase db)
      : super(db: db, searchIndexer: SearchIndexer(db));

  final calls = <String>[];
  Set<int> characters = {};

  @override
  Future<void> defineCharacter(int artistId) async =>
      calls.add('define $artistId');

  @override
  Future<bool> addVoice(int characterId, int actorId) async {
    calls.add('voice+ $characterId $actorId');
    return true;
  }

  @override
  Future<void> removeVoice(int characterId, int actorId) async =>
      calls.add('voice- $characterId $actorId');

  @override
  Future<void> setCharacterCopyright(int characterId, int? copyrightId) async =>
      calls.add('franchise $characterId ${copyrightId ?? 'none'}');

  @override
  Future<Set<int>> characterIds() async => characters;
}
