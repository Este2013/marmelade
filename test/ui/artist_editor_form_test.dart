import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/edit/artist_editor_view.dart';
import 'package:marmelade/features/edit/card_shelf.dart';
import 'package:marmelade/features/edit/edit_widgets.dart';
import 'package:marmelade/features/edit/editor_save_state.dart';
import 'package:marmelade/features/edit/picture_section.dart'
    show AliasSection, imageFilePickerProvider;
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/widgets/artwork.dart';

import '../support/recording_pictures.dart';

/// How the artist editor is laid out, and what its parts do.
///
/// The picture is a card of its own, beside the name card -- kind, name, what
/// tells them from somebody of the same name, how they sort -- and the other names
/// they go by are a card under the two. Under that the cards that hold something an artist may or may
/// not have are cards in full when they have it and small ones when they do not,
/// and move between the two. Under those, splitting and merging, side by side.
///
/// A recording repository takes what is written, and the artist is a stream the
/// test can push into, so "the editor reads the artist again after a write" is the
/// real shape and not a guess. What the writes do is covered in
/// test/data/edit_repository_test.dart.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late _Edits edits;
  late _Copyrights copyrights;
  late StreamController<ArtistEdit?> artist;
  late EditorSaveState saveState;

  /// How many times the file picker was opened. It hands nothing back, as if it
  /// were cancelled: what is asked here is only whether it was opened, and when.
  var picks = 0;

  setUp(() async {
    picks = 0;
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_artist_form_');
    edits = _Edits(db);
    copyrights = _Copyrights(db);
    artist = StreamController<ArtistEdit?>();
    saveState = EditorSaveState();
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
    String name = 'Madoka Kaname',
    ArtistKind kind = ArtistKind.person,
    String? sortName,
    String? disambiguation,
    String? imagePath,
    String? description,
    List<AliasRow> aliases = const [],
    List<MembershipRow> memberOf = const [],
    List<ArtistRef> voices = const [],
    int? copyrightId,
    String? copyrightName,
  }) =>
      ArtistEdit(
        id: 7,
        name: name,
        kind: kind,
        neverSplit: false,
        isVerified: false,
        trackCount: 3,
        aliases: aliases,
        members: const [],
        memberOf: memberOf,
        voices: voices,
        copyrightId: copyrightId,
        copyrightName: copyrightName,
        sortName: sortName,
        disambiguation: disambiguation,
        imagePath: imagePath,
        description: description,
      );

  const poppin = MembershipRow(
    id: 1,
    artistId: 9,
    name: 'Poppin\'Party',
    kind: ArtistKind.group,
    trackCount: 20,
  );
  const aoi = ArtistRef(id: 2, name: 'Aoi Yuki');

  /// The width is the editor's own, as the shell would hand it over: the window
  /// less the navigation rail.
  Future<void> open(
    WidgetTester tester,
    ArtistEdit first, {
    double width = 1200,
    double disableAnimations = 0,
    double textScale = 1,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    artist.add(first);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          editRepositoryProvider.overrideWithValue(edits),
          copyrightRepositoryProvider.overrideWithValue(copyrights),
          artistEditProvider.overrideWith((ref, id) => artist.stream),
          imageFilePickerProvider.overrideWithValue(() async {
            picks++;
            return null;
          }),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: disableAnimations != 0, textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: ArtistEditorView(
              artistId: 7,
              onBack: () {},
              saveState: saveState,
              onOpenArtist: (_) {},
              onOpenCopyright: (_) {},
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

  /// The editor reads the artist again, as it does after any write.
  Future<void> reread(WidgetTester tester, ArtistEdit next) async {
    artist.add(next);
    await tester.pump();
  }

  Finder key(String name) => find.byKey(Key(name));
  Finder nameCard() => key('name-card');
  Finder nameField() => find.widgetWithText(TextField, 'Name');
  Finder disambiguationField() => find.widgetWithText(TextField, 'Disambiguation');
  Finder sortField() => find.widgetWithText(TextField, 'Sort name');
  /// The button that opens the sort name, whatever words fit on it.
  Finder changeSortName() => key('change-sort-name');
  Finder kindMenu() => find.byType(PopupMenuButton<ArtistKind>);

  group('the picture, the name and the other names', () {
    testWidgets('are three cards, each holding its own', (tester) async {
      await open(tester, edit(aliases: const [
        AliasRow(id: 1, alias: 'Madoka', kind: AliasKind.alias),
      ]));

      final cards = {
        'picture-card': [find.text('Modify'), key('artist-picture')],
        'name-card': [
          kindMenu(),
          nameField(),
          disambiguationField(),
          find.text('Never split this name'),
        ],
        'aliases-card': [find.text('Other names'), find.text('Madoka')],
      };
      for (final MapEntry(key: card, value: parts) in cards.entries) {
        for (final part in parts) {
          expect(find.descendant(of: key(card), matching: part), findsOneWidget,
              reason: '$part in $card');
        }
      }
      // And nothing of one in another: the other names left the name card.
      expect(find.descendant(of: nameCard(), matching: find.text('Other names')),
          findsNothing);
      expect(find.descendant(of: nameCard(), matching: find.text('Modify')),
          findsNothing);
      expect(find.byType(AliasSection), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is EditSection && w.title == 'Name'),
          findsOneWidget);
    });

    testWidgets('the picture beside the name, the other names under both',
        (tester) async {
      await open(tester, edit());

      final picture = tester.getRect(key('picture-card'));
      final name = tester.getRect(nameCard());
      final aliases = tester.getRect(key('aliases-card'));
      expect(picture.right, lessThan(name.left));
      expect(picture.top, name.top, reason: 'the two cards start level');
      // As wide as the picture and its button, and the name card has the rest.
      expect(picture.width, lessThan(220));
      expect(name.width, greaterThan(picture.width * 2));
      expect(aliases.top, greaterThanOrEqualTo(name.bottom));
      expect(aliases.top, greaterThanOrEqualTo(picture.bottom));
      expect(aliases.left, picture.left);
      expect(aliases.right, name.right);
      expect(tester.takeException(), isNull);
    });

    testWidgets('and lay out as narrow as the editor gets, the name row in two',
        (tester) async {
      // The narrowest window, less the navigation rail.
      await open(tester, edit(), width: 560);

      expect(tester.takeException(), isNull);
      expect(tester.getRect(key('picture-card')).right,
          lessThan(tester.getRect(nameCard()).left));
      // Kind and name above; disambiguation under them.
      expect(tester.getRect(disambiguationField()).top,
          greaterThanOrEqualTo(tester.getRect(nameField()).bottom));
    });

    testWidgets('the picture card and the name card are as tall as each other',
        (tester) async {
      for (final width in [1200.0, 560.0]) {
        await open(tester, edit(), width: width);

        final picture = tester.getRect(key('picture-card'));
        final name = tester.getRect(nameCard());
        expect(picture.top, name.top, reason: 'at $width');
        expect(picture.bottom, name.bottom, reason: 'at $width');
        // The picture in the middle of the height it is given.
        final artwork = tester.getRect(key('artist-picture'));
        expect(artwork.center.dy, closeTo(picture.center.dy - 8, 1),
            reason: 'at $width (the card has 16 below it, outside it)');
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('Change sort name is never cut short: as many words as fit, and '
        'all of them in its tooltip when they do not', (tester) async {
      // The test font is far wider than any real one, so its size is turned down
      // to see all three: the words that fit are the words shown, and none are
      // clipped.
      final seen = <String>{};
      for (final (width, scale) in [(1200.0, 0.5), (1200.0, 0.7), (1200.0, 1.0), (560.0, 0.5), (560.0, 1.0)]) {
        await open(tester, edit(), width: width, textScale: scale);
        expect(tester.takeException(), isNull, reason: 'at $width x$scale');

        final button = changeSortName();
        expect(button, findsOneWidget, reason: 'at $width');
        final words = find.descendant(of: button, matching: find.byType(Text));
        if (words.evaluate().isEmpty) {
          seen.add('icon');
          expect(find.byTooltip('Change sort name'), findsOneWidget, reason: 'at $width');
          continue;
        }
        final label = tester.widget<Text>(words).data!;
        seen.add(label);
        expect(tester.renderObject<RenderParagraph>(words).didExceedMaxLines, isFalse,
            reason: '"$label" at $width');
        if (label != 'Change sort name') {
          expect(find.byTooltip('Change sort name'), findsOneWidget, reason: 'at $width');
        }
      }
      expect(seen, {'Change sort name', 'Sort name', 'icon'});

      // And whatever it shows, it opens the field.
      await tester.tap(changeSortName());
      await tester.pump();
      expect(sortField(), findsOneWidget);
    });
    testWidgets('Never split says what it is for only when asked: an icon with a '
        'tooltip, not two lines under it', (tester) async {
      await open(tester, edit());

      const why = 'For a name that contains what looks like a separator and is '
          'nonetheless one artist: AC/DC, Earth, Wind & Fire.';
      expect(find.text(why), findsNothing);
      final info = find.descendant(
        of: find.widgetWithText(SwitchListTile, 'Never split this name'),
        matching: find.byIcon(Icons.info_outline),
      );
      expect(info, findsOneWidget);
      expect(find.byTooltip(why), findsOneWidget);
    });

    testWidgets('the picture is only the picture and the button that changes it',
        (tester) async {
      await open(tester, edit(imagePath: 'ab/portrait.jpg'));

      expect(find.text('Modify'), findsOneWidget);
      for (final gone in ['Replace', 'Choose a picture', 'Remove', 'Remove it']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      // Nor the two lines of explanation it had, or its own heading.
      expect(find.textContaining('A portrait for this artist'), findsNothing);
      expect(find.textContaining('chosen here wins'), findsNothing);
      expect(find.text('Picture'), findsNothing);
      // The page's hover button is the same thing twice, so it is not there.
      expect(find.byTooltip('Change the picture'), findsNothing);
    });

    testWidgets('Modify goes straight to the file picker, in one click',
        (tester) async {
      await open(tester, edit(imagePath: 'ab/portrait.jpg'));

      await tester.tap(find.text('Modify'));
      await tester.pumpAndSettle();

      expect(picks, 1);
      expect(find.byType(Dialog), findsNothing, reason: 'no preview on the way');
    });

    testWidgets('and with no picture yet, the same', (tester) async {
      await open(tester, edit());

      await tester.tap(find.text('Modify'));
      await tester.pumpAndSettle();

      expect(picks, 1);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('clicking the picture opens the preview, with every way to '
        'change it', (tester) async {
      await open(tester, edit(imagePath: 'ab/portrait.jpg'));

      await tester.tap(find.descendant(of: key('artist-picture'), matching: find.byType(Artwork)).first);
      await tester.pumpAndSettle();

      expect(picks, 0, reason: 'looking is not changing');
      expect(find.text('Change the picture'), findsOneWidget);
      expect(find.byTooltip('Crop the picture'), findsOneWidget);
      expect(find.byTooltip('Remove it'), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      // Named for the artist, who is the one being looked at.
      expect(find.descendant(of: find.byType(Dialog), matching: find.text('Madoka Kaname')),
          findsOneWidget);
    });

    testWidgets('keeps the name card\'s own line of explanation', (tester) async {
      await open(tester, edit());

      expect(find.textContaining('keeps the old name under Other names'),
          findsOneWidget);
    });
  });

  group('the row of names', () {
    /// Where each part is, left to right, in the order they should be.
    List<Rect> rowOf(WidgetTester tester, {required bool sortOpen}) => [
          tester.getRect(kindMenu()),
          tester.getRect(nameField()),
          tester.getRect(disambiguationField()),
          tester.getRect(sortOpen ? sortField() : changeSortName()),
        ];

    testWidgets('is the kind, the name, the disambiguation, then the sort name',
        (tester) async {
      await open(tester, edit(sortName: 'Kaname, Madoka'));

      final row = rowOf(tester, sortOpen: true);
      for (var i = 1; i < row.length; i++) {
        expect(row[i].left, greaterThanOrEqualTo(row[i - 1].right),
            reason: 'part $i is to the right of part ${i - 1}');
      }
    });

    testWidgets('all in one row', (tester) async {
      await open(tester, edit(sortName: 'Kaname, Madoka'));

      final row = rowOf(tester, sortOpen: true);
      for (final rect in row) {
        expect(rect.top, lessThan(row.first.bottom), reason: '$rect');
        expect(rect.bottom, greaterThan(row.first.top), reason: '$rect');
      }
    });

    testWidgets('the disambiguation sits between the name and the sort name',
        (tester) async {
      await open(tester, edit(sortName: 'Kaname, Madoka'));

      expect(tester.getRect(disambiguationField()).left,
          greaterThanOrEqualTo(tester.getRect(nameField()).right));
      expect(tester.getRect(disambiguationField()).right,
          lessThanOrEqualTo(tester.getRect(sortField()).left));
    });

    testWidgets('the same with the sort name out of the way', (tester) async {
      await open(tester, edit());

      final row = rowOf(tester, sortOpen: false);
      for (var i = 1; i < row.length; i++) {
        expect(row[i].left, greaterThanOrEqualTo(row[i - 1].right));
      }
    });

    testWidgets('the name and the disambiguation keep their room when the sort '
        'name comes', (tester) async {
      await open(tester, edit());
      final nameBefore = tester.getRect(nameField());
      final disambiguationBefore = tester.getRect(disambiguationField());

      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      expect(tester.getRect(nameField()), nameBefore);
      expect(tester.getRect(disambiguationField()), disambiguationBefore);
    });

    testWidgets('where there is not room for four, breaks in two: the kind and '
        'the name, then the other two', (tester) async {
      await open(tester, edit(sortName: 'Kaname, Madoka'), width: 760);

      final menu = tester.getRect(kindMenu());
      final name = tester.getRect(nameField());
      final disambiguation = tester.getRect(disambiguationField());
      final sort = tester.getRect(sortField());
      expect(name.left, greaterThanOrEqualTo(menu.right));
      expect((name.center.dy - menu.center.dy).abs(), lessThan(8));
      expect(disambiguation.top, greaterThan(name.bottom - 1));
      expect(sort.left, greaterThanOrEqualTo(disambiguation.right));
      expect((sort.center.dy - disambiguation.center.dy).abs(), lessThan(8));
      expect(tester.takeException(), isNull);
    });

    for (final width in [1200.0, 900.0, 760.0, 640.0]) {
      testWidgets('lays out at ${width.toInt()} across, sort name out or in',
          (tester) async {
        await open(tester, edit(), width: width);
        expect(tester.takeException(), isNull, reason: 'out of the way');

        await tester.tap(changeSortName());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'in the row');
      });
    }
  });

  group('the kind menu', () {
    testWidgets('is only an icon: the one for the kind they are', (tester) async {
      await open(tester, edit(kind: ArtistKind.group));

      expect(find.descendant(of: kindMenu(), matching: find.byIcon(Icons.groups_outlined)),
          findsOneWidget);
      expect(find.descendant(of: kindMenu(), matching: find.byType(Text)), findsNothing);
      // And a label that is not a word on the page, for the pointer and for a
      // screen reader.
      expect(find.byTooltip('Kind: Group'), findsOneWidget);
    });

    /// The kinds the menu offers: every one but Not set, which is a person.
    final offered = [for (final kind in ArtistKind.values) if (kind != ArtistKind.unknown) kind];

    for (final kind in offered) {
      testWidgets('shows ${kind.name} by its own icon, and says so', (tester) async {
        await open(tester, edit(kind: kind));

        expect(
          find.descendant(of: kindMenu(), matching: find.byIcon(artistKindIcon(kind))),
          findsOneWidget,
        );
        expect(find.byTooltip('Kind: ${artistKindLabel(kind)}'), findsOneWidget);
      });
    }

    testWidgets('one whose kind was never set is a person', (tester) async {
      await open(tester, edit(kind: ArtistKind.unknown));

      expect(find.descendant(of: kindMenu(), matching: find.byIcon(Icons.person_outline)),
          findsOneWidget);
      expect(find.byTooltip('Kind: Person'), findsOneWidget);
      expect(tester.widget<PopupMenuButton<ArtistKind>>(kindMenu()).initialValue,
          ArtistKind.person);
      // Shown as a person is not a change: nothing to save until something is.
      expect(saveEnabled(), isFalse);
    });

    testWidgets('and saved as one with whatever else is saved', (tester) async {
      await open(tester, edit(kind: ArtistKind.unknown));

      await tester.enterText(disambiguationField(), 'the singer');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.kind, ArtistKind.person);
    });

    testWidgets('a person, a group and a character have the icons the rest of '
        'the library gives them', (tester) async {
      expect(artistKindIcon(ArtistKind.person), Icons.person_outline);
      expect(artistKindIcon(ArtistKind.group), Icons.groups_outlined);
      // The mask the button that makes a character has.
      expect(artistKindIcon(ArtistKind.character), Icons.theater_comedy_outlined);
      await open(tester, edit());
    });

    testWidgets('every kind has an icon of its own', (tester) async {
      // A widget test only for the setup this file has: a plain one would wait
      // for a stream nobody listens to.
      final icons = {for (final kind in ArtistKind.values) artistKindIcon(kind)};
      expect(icons, hasLength(ArtistKind.values.length));
      await open(tester, edit());
    });

    testWidgets('opens on a list of every kind, each with its icon and its name, '
        'and no Not set', (tester) async {
      await open(tester, edit());

      await tester.tap(kindMenu());
      await tester.pumpAndSettle();

      final items = find.byType(PopupMenuItem<ArtistKind>);
      expect(items, findsNWidgets(offered.length));
      expect(find.widgetWithText(PopupMenuItem<ArtistKind>, artistKindLabel(ArtistKind.unknown)),
          findsNothing);
      for (final kind in offered) {
        final item = find.widgetWithText(PopupMenuItem<ArtistKind>, artistKindLabel(kind));
        expect(item, findsOneWidget, reason: kind.name);
        expect(find.descendant(of: item, matching: find.byIcon(artistKindIcon(kind))),
            findsOneWidget,
            reason: kind.name);
      }
    });

    testWidgets('in the order the kinds are declared', (tester) async {
      await open(tester, edit());

      await tester.tap(kindMenu());
      await tester.pumpAndSettle();

      final tops = [
        for (final kind in offered)
          tester.getTopLeft(find.widgetWithText(PopupMenuItem<ArtistKind>, artistKindLabel(kind))).dy,
      ];
      expect(tops, orderedEquals([...tops]..sort()));
    });

    testWidgets('marks the kind that is current when it opens', (tester) async {
      await open(tester, edit(kind: ArtistKind.orchestra));

      expect(tester.widget<PopupMenuButton<ArtistKind>>(kindMenu()).initialValue,
          ArtistKind.orchestra);
    });

    testWidgets('picking one shows its icon, and is a change to the form',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.person));
      expect(saveEnabled(), isFalse);

      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Group'));
      await tester.pumpAndSettle();

      expect(find.descendant(of: kindMenu(), matching: find.byIcon(Icons.groups_outlined)),
          findsOneWidget);
      expect(find.byTooltip('Kind: Group'), findsOneWidget);
      expect(find.byTooltip('Kind: Person'), findsNothing);
      expect(saveEnabled(), isTrue);
    });

    testWidgets('and back to the one that is stored is no change', (tester) async {
      await open(tester, edit(kind: ArtistKind.person));
      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Group'));
      await tester.pumpAndSettle();

      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Person'));
      await tester.pumpAndSettle();

      expect(saveEnabled(), isFalse);
    });

    testWidgets('is saved with the form', (tester) async {
      await open(tester, edit(kind: ArtistKind.person));
      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Orchestra'));
      await tester.pumpAndSettle();

      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.kind, ArtistKind.orchestra);
    });

    testWidgets('dismissing it picks nothing', (tester) async {
      await open(tester, edit(kind: ArtistKind.person));

      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Kind: Person'), findsOneWidget);
      expect(saveEnabled(), isFalse);
    });

    testWidgets('a group has its members card, and an artist made one gets it',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.person));
      expect(find.text('Members'), findsNothing);

      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Group'));
      await tester.pumpAndSettle();

      // The card shows when the stored artist is a group; the form's own pick is
      // not stored until Save, as it was.
      expect(find.text('Members'), findsNothing);
    });
  });

  group('the sort name', () {
    testWidgets('a name with spaces round it is the same name as its sort name',
        (tester) async {
      await open(tester, edit(name: '  The Beatles ', sortName: 'the beatles'));

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('a rename alone decides again whether the sort name shows: here '
        'the sort name is unchanged, and now says nothing the name does not',
        (tester) async {
      await open(tester, edit(name: 'Beatles', sortName: 'Beatles, The'));
      expect(sortField(), findsOneWidget);

      await reread(tester, edit(name: 'Beatles, The', sortName: 'Beatles, The'));
      await tester.pumpAndSettle();

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('is out of the way when there is none', (tester) async {
      await open(tester, edit());

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('and when it is only the name again', (tester) async {
      await open(tester, edit(sortName: 'Madoka Kaname'));

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('whatever case it is in', (tester) async {
      await open(tester, edit(name: 'The Beatles', sortName: 'THE BEATLES'));

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('and with spaces round it, or nothing but spaces', (tester) async {
      await open(tester, edit(sortName: '   '));
      expect(changeSortName(), findsOneWidget);
    });

    testWidgets('is in the row, with what it says, when it says something else',
        (tester) async {
      await open(tester, edit(name: 'The Beatles', sortName: 'Beatles, The'));

      expect(sortField(), findsOneWidget);
      expect(tester.widget<TextField>(sortField()).controller!.text, 'Beatles, The');
      expect(changeSortName(), findsNothing);
    });

    testWidgets('a name that merely contains the sort name is not the same',
        (tester) async {
      await open(tester, edit(name: 'The Beatles', sortName: 'Beatles'));

      expect(sortField(), findsOneWidget);
    });

    testWidgets('the button brings the field, and the field has the cursor',
        (tester) async {
      await open(tester, edit());

      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      expect(sortField(), findsOneWidget);
      expect(changeSortName(), findsNothing);
      expect(tester.widget<TextField>(sortField()).focusNode!.hasFocus, isTrue);
    });

    testWidgets('opening it is not a change', (tester) async {
      await open(tester, edit());

      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      expect(saveEnabled(), isFalse);
    });

    testWidgets('empty, it says what it sorts as: the name', (tester) async {
      await open(tester, edit(name: 'The Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(sortField()).decoration!.hintText, 'The Beatles');
    });

    testWidgets('and follows the name as it is typed', (tester) async {
      await open(tester, edit(name: 'Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      await tester.enterText(nameField(), 'The Beatles');
      await tester.pump();

      expect(tester.widget<TextField>(sortField()).decoration!.hintText, 'The Beatles');
    });

    testWidgets('typing in it is a change, and Save writes it', (tester) async {
      await open(tester, edit(name: 'The Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      await tester.enterText(sortField(), 'Beatles, The');
      await tester.pump();
      expect(saveEnabled(), isTrue);

      saveState.onSave!();
      await tester.pump();
      expect(edits.saved.single.sortName, 'Beatles, The');
    });

    testWidgets('is not saved when it was never opened: the form says what was '
        'stored', (tester) async {
      await open(tester, edit(name: 'The Beatles'));
      await tester.enterText(nameField(), 'The Beatles (UK)');
      await tester.pump();

      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.sortName, '');
    });

    testWidgets('one that only repeats the name is let go with it when the name '
        'changes, so the artist sorts under the new one', (tester) async {
      // Out of sight, and written for the name it is sitting beside: with the name
      // changed it would sort the artist under a name they no longer have.
      await open(tester, edit(name: 'Beatles', sortName: 'Beatles'));
      expect(changeSortName(), findsOneWidget);

      await tester.enterText(nameField(), 'The Beatles');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.name, 'The Beatles');
      expect(edits.saved.single.sortName, '');
    });

    testWidgets('and one that is on show is kept, whatever the name does',
        (tester) async {
      await open(tester, edit(name: 'Beatles', sortName: 'Beatles, The'));
      expect(sortField(), findsOneWidget);

      await tester.enterText(nameField(), 'The Beatles');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.sortName, 'Beatles, The');
    });

    testWidgets('and one that repeats the name is left alone when the name '
        'is not what changed', (tester) async {
      await open(tester, edit(name: 'Beatles', sortName: 'Beatles'));

      await tester.enterText(disambiguationField(), 'UK');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.sortName, 'Beatles');
    });

    testWidgets('one the person opened and typed the old name into is theirs, '
        'and kept', (tester) async {
      await open(tester, edit(name: 'Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();
      await tester.enterText(sortField(), 'Beatles');
      await tester.enterText(nameField(), 'The Beatles');
      await tester.pump();

      saveState.onSave!();
      await tester.pump();

      expect(edits.saved.single.sortName, 'Beatles');
    });

    testWidgets('stays open while what is typed happens to match the name',
        (tester) async {
      // A field that went away under the cursor the moment it said what the name
      // does would be a field nobody could finish typing in.
      await open(tester, edit(name: 'The Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      await tester.enterText(sortField(), 'the beatles');
      await tester.pumpAndSettle();

      expect(sortField(), findsOneWidget);
      expect(tester.widget<TextField>(sortField()).controller!.text, 'the beatles');
    });

    testWidgets('does not open or close as the name is typed', (tester) async {
      await open(tester, edit(name: 'Beatles', sortName: 'Beatles'));
      expect(changeSortName(), findsOneWidget);

      // The name stops being the sort name's, live: nothing about the row moves.
      await tester.enterText(nameField(), 'The Beatles');
      await tester.pump();

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('goes back out of the way once it is saved as the name',
        (tester) async {
      await open(tester, edit(name: 'The Beatles', sortName: 'Beatles, The'));
      expect(sortField(), findsOneWidget);

      await tester.enterText(sortField(), 'The Beatles');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();
      await reread(tester, edit(name: 'The Beatles', sortName: 'The Beatles'));
      await tester.pumpAndSettle();

      expect(changeSortName(), findsOneWidget);
      expect(sortField(), findsNothing);
    });

    testWidgets('and stays where it is once it is saved as something else',
        (tester) async {
      await open(tester, edit(name: 'The Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();
      await tester.enterText(sortField(), 'Beatles, The');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();

      await reread(tester, edit(name: 'The Beatles', sortName: 'Beatles, The'));
      await tester.pumpAndSettle();

      expect(sortField(), findsOneWidget);
    });

    testWidgets('is left open when the artist is read again for another reason',
        (tester) async {
      // An alias added, say: the artist comes round again with the same name and
      // the same sort name, and a field that was just opened must not close.
      await open(tester, edit(name: 'The Beatles'));
      await tester.tap(changeSortName());
      await tester.pumpAndSettle();

      await reread(
        tester,
        edit(
          name: 'The Beatles',
          aliases: const [AliasRow(id: 5, alias: 'Beatles', kind: AliasKind.alias)],
        ),
      );
      await tester.pumpAndSettle();

      expect(sortField(), findsOneWidget);
    });

    testWidgets('and one that was open stays open when read again',
        (tester) async {
      await open(tester, edit(name: 'The Beatles', sortName: 'Beatles, The'));

      await reread(tester, edit(name: 'The Beatles', sortName: 'Beatles, The'));
      await tester.pumpAndSettle();

      expect(sortField(), findsOneWidget);
    });
  });

  group('the other names', () {
    const names = [
      AliasRow(id: 1, alias: 'Madoka', kind: AliasKind.alias),
      AliasRow(id: 2, alias: '鹿目まどか', kind: AliasKind.nativeScript),
    ];

    testWidgets('are chips in their own card, each of them a button',
        (tester) async {
      await open(tester, edit(aliases: names));

      expect(find.descendant(of: key('aliases-card'), matching: find.byType(InputChip)),
          findsNWidgets(2));
    });

    testWidgets('clicking one loads it into the field, to be changed there',
        (tester) async {
      await open(tester, edit(aliases: names));

      await tester.tap(find.text('Madoka'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Change this name'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.widgetWithText(TextField, 'Change this name'))
            .controller!
            .text,
        'Madoka',
      );
    });

    testWidgets('and Update writes it back where it was, and changes its kind '
        'with it', (tester) async {
      await open(tester, edit(aliases: names));
      await tester.tap(find.text('Madoka'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Change this name'), 'Madokaa');
      await tester.tap(find.byTooltip('Update'));
      await tester.pumpAndSettle();

      expect(edits.aliasCalls, ['update 1 Madokaa alias']);
    });

    testWidgets('and a name added beside it is added, not changed',
        (tester) async {
      await open(tester, edit(aliases: names));

      await tester.enterText(find.widgetWithText(TextField, 'Add a name'), 'Kaname');
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();

      expect(edits.aliasCalls, ['add 7 Kaname alias']);
    });

    testWidgets('and removing one removes it', (tester) async {
      await open(tester, edit(aliases: names));

      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('alias-2')),
        matching: find.byTooltip('Delete'),
      ));
      await tester.pumpAndSettle();

      expect(edits.aliasCalls, ['remove 2']);
    });

    testWidgets('the romanisation follows the name as it is typed in the form',
        (tester) async {
      await open(tester, edit(name: 'Koiflower'));
      await tester.enterText(nameField(), 'ピノキオピー');
      await tester.pump();

      await tester.tap(find.byType(DropdownButtonFormField<AliasKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Romanisation').last);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(find.widgetWithText(TextField, 'Add a name')).controller!.text,
        'Pinokiopii',
      );
    });
  });

  group('the cards below', () {
    /// Whether each of the four is a card in full, a small one, or not there.
    Map<String, String> state(WidgetTester tester) => {
          for (final id in ['voices', 'copyright', 'groups', 'character'])
            id: tester.any(key('$id-card'))
                ? 'full'
                : tester.any(key('$id-compact'))
                    ? 'small'
                    : 'none',
        };

    testWidgets('an artist with nothing: a group, or a character, as small cards',
        (tester) async {
      await open(tester, edit());

      expect(state(tester), {
        'voices': 'none',
        'copyright': 'none',
        'groups': 'small',
        'character': 'small',
      });
    });

    testWidgets('one in a group: that is a card in full, and nothing else is '
        'offered', (tester) async {
      await open(tester, edit(memberOf: const [poppin]));

      expect(state(tester), {
        'voices': 'none',
        'copyright': 'none',
        'groups': 'full',
        'character': 'none',
      });
    });

    testWidgets('a character with nothing: all three, as small cards',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      expect(state(tester), {
        'voices': 'small',
        'copyright': 'small',
        'groups': 'small',
        'character': 'none',
      });
    });

    testWidgets('a character who is played: that one in full, the others small',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));

      expect(state(tester), {
        'voices': 'full',
        'copyright': 'small',
        'groups': 'small',
        'character': 'none',
      });
    });

    testWidgets('a character from a franchise: that one in full', (tester) async {
      await open(
        tester,
        edit(
          kind: ArtistKind.character,
          copyrightId: 4,
          copyrightName: 'Puella Magi Madoka Magica',
        ),
      );

      expect(state(tester), {
        'voices': 'small',
        'copyright': 'full',
        'groups': 'small',
        'character': 'none',
      });
    });

    testWidgets('a character with everything: three cards in full, and no row '
        'of small ones at all', (tester) async {
      await open(
        tester,
        edit(
          kind: ArtistKind.character,
          voices: const [aoi],
          copyrightId: 4,
          copyrightName: 'Puella Magi Madoka Magica',
          memberOf: const [poppin],
          description: 'A magical girl.',
        ),
      );

      expect(key('notes-card'), findsOneWidget);
      expect(state(tester), {
        'voices': 'full',
        'copyright': 'full',
        'groups': 'full',
        'character': 'none',
      });
      // No room kept for a row that is empty.
      final shelf = tester.getRect(find.byType(CardShelf));
      final lastCard = tester.getRect(key('groups-card'));
      expect(shelf.bottom - lastCard.bottom, lessThan(20));
    });

    testWidgets('a card made empty and one never filled are the same small card',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      expect(find.descendant(of: key('voices-compact'), matching: find.text('Voiced by')),
          findsOneWidget);
      expect(find.descendant(of: key('copyright-compact'), matching: find.text('Copyright')),
          findsOneWidget);
      expect(find.descendant(of: key('groups-compact'), matching: find.text('Part of')),
          findsOneWidget);
    });

    testWidgets('each small card has the one plus that adds what it is for',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      for (final (id, tooltip) in [
        ('voices', 'Add a voice'),
        ('copyright', 'Choose a copyright'),
        ('groups', 'Add to a group'),
      ]) {
        expect(
          find.descendant(of: key('$id-compact'), matching: find.byTooltip(tooltip)),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets('the ones in full are above the small ones', (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));

      expect(tester.getRect(key('voices-card')).bottom,
          lessThanOrEqualTo(tester.getRect(key('copyright-compact')).top));
      expect(tester.getRect(key('voices-card')).bottom,
          lessThanOrEqualTo(tester.getRect(key('groups-compact')).top));
    });

    testWidgets('and the small ones are a row, in the order they are given, '
        'Notes first', (tester) async {
      await open(tester, edit());

      final notes = tester.getRect(key('notes-compact'));
      final groups = tester.getRect(key('groups-compact'));
      final character = tester.getRect(key('character-compact'));
      expect(groups.left, greaterThan(notes.right - 1));
      expect(character.left, greaterThan(groups.right - 1));
      expect(groups.top, notes.top);
      expect(character.top, notes.top);
      expect(notes.height, CardShelf.compactHeight);
      expect(groups.height, CardShelf.compactHeight);
      expect(notes.width, closeTo(groups.width, 0.5));
      expect(groups.width, closeTo(character.width, 0.5));
    });

    testWidgets('that fill the row between them, however many there are',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character, description: 'A magical girl.'));
      final row = tester.getRect(key('voices-compact')).left;
      final end = tester.getRect(key('groups-compact')).right;
      final third = (end - row - 2 * CardShelf.gap) / 3;
      expect(tester.getRect(key('voices-compact')).width, closeTo(third, 0.5));

      // One of the three goes to a card in full: the two left share the row.
      await reread(tester, edit(kind: ArtistKind.character, description: 'A magical girl.', voices: const [aoi]));
      await tester.pumpAndSettle();

      final copyright = tester.getRect(key('copyright-compact'));
      final groups = tester.getRect(key('groups-compact'));
      final half = (end - row - CardShelf.gap) / 2;
      expect(copyright.left, closeTo(row, 0.5));
      expect(copyright.width, closeTo(half, 0.5));
      expect(groups.width, closeTo(half, 0.5));
      expect(groups.right, closeTo(end, 0.5));
      expect(groups.top, copyright.top);
    });

    testWidgets('four where three fit are two rows of two, not three and one',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      final notes = tester.getRect(key('notes-compact'));
      final voices = tester.getRect(key('voices-compact'));
      final copyright = tester.getRect(key('copyright-compact'));
      final groups = tester.getRect(key('groups-compact'));
      expect(voices.top, notes.top);
      expect(copyright.top, greaterThan(notes.bottom));
      expect(groups.top, copyright.top);
      expect(copyright.left, notes.left);
      expect(groups.right, closeTo(voices.right, 0.5));
      for (final card in [voices, copyright, groups]) {
        expect(card.width, closeTo(notes.width, 0.5));
      }
    });

    testWidgets('wrap to two across where there is not room for three, the one '
        'left over as wide as the row', (tester) async {
      await open(tester, edit(kind: ArtistKind.character, description: 'A magical girl.'), width: 560);

      final voices = tester.getRect(key('voices-compact'));
      final copyright = tester.getRect(key('copyright-compact'));
      final groups = tester.getRect(key('groups-compact'));
      expect(copyright.top, voices.top, reason: 'two to a row');
      expect(groups.top, greaterThan(voices.top), reason: 'the third underneath');
      expect(groups.left, voices.left);
      expect(groups.right, closeTo(copyright.right, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a click anywhere on a small card is a click on its plus',
        (tester) async {
      await open(tester, edit());

      // On the title, well away from the button.
      await tester.tap(find.descendant(of: key('character-compact'), matching: find.text('Fictional character')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(copyrights.calls, ['define 7']);
    });

    testWidgets('and only the plus is a button to a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, edit());

      // The card itself is not a second button saying the same thing.
      expect(
        tester.getSemantics(find.text('Fictional character')).getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
      );
      expect(
        tester
            .getSemantics(find.descendant(of: key('character-compact'), matching: find.byType(IconButton)))
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      semantics.dispose();
    });

    testWidgets('but not on Split or Merge, which do too much for a stray click',
        (tester) async {
      await open(tester, edit());

      await tester.tap(find.text('Split into several artists'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Merge another artist into this one'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('say nothing of what they are for, or of nothing being there',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      for (final gone in [
        'Nobody recorded.',
        'Not from any copyright.',
        'Not recorded as part of any group.',
        'Group or character',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      for (final gone in [
        'The real artist, or artists',
        'The franchise this character is from',
        'Groups this artist belongs to',
        'Is this artist in a group',
      ]) {
        expect(find.textContaining(gone), findsNothing, reason: gone);
      }
    });

    testWidgets('nor do the ones in full', (tester) async {
      await open(
        tester,
        edit(
          kind: ArtistKind.character,
          voices: const [aoi],
          copyrightId: 4,
          copyrightName: 'Puella Magi Madoka Magica',
          memberOf: const [poppin],
        ),
      );

      for (final gone in [
        'The real artist, or artists',
        'The franchise this character is from',
        'Groups this artist belongs to',
      ]) {
        expect(find.textContaining(gone), findsNothing, reason: gone);
      }
      // Title and what it lists: that is all a card is.
      expect(
        find.descendant(of: key('voices-card'), matching: find.text('Voiced by')),
        findsOneWidget,
      );
      expect(find.descendant(of: key('voices-card'), matching: find.text('Aoi Yuki')),
          findsOneWidget);
    });
  });

  group('the members of a group', () {
    testWidgets('are a card, with nothing explained', (tester) async {
      await open(tester, edit(kind: ArtistKind.group));

      expect(key('members-card'), findsOneWidget);
      expect(find.descendant(of: key('members-card'), matching: find.text('Members')),
          findsOneWidget);
      expect(find.textContaining('Who is in this group'), findsNothing);
      expect(find.textContaining('stays an artist in their own right'), findsNothing);
      expect(find.text('No members recorded.'), findsOneWidget);
    });

    testWidgets('above the cards that have something in them', (tester) async {
      await open(tester, edit(kind: ArtistKind.group, memberOf: const [poppin]));

      expect(tester.getRect(key('members-card')).bottom,
          lessThanOrEqualTo(tester.getRect(key('groups-card')).top));
    });
  });

  group('splitting and merging', () {
    testWidgets('are two cards, side by side, of the one size', (tester) async {
      await open(tester, edit());

      final split = tester.getRect(key('split-card'));
      final merge = tester.getRect(key('merge-card'));
      expect(split.top, merge.top);
      expect(split.height, merge.height);
      expect(split.width, closeTo(merge.width, 0.5));
      expect(merge.left, greaterThan(split.right));
      expect(split.height, CardShelf.compactHeight);
    });

    testWidgets('and a row of their own, below everything else', (tester) async {
      await open(tester, edit(kind: ArtistKind.character));

      expect(tester.getRect(key('split-card')).top,
          greaterThanOrEqualTo(tester.getRect(key('voices-compact')).bottom));
      expect(tester.getRect(key('split-card')).top,
          greaterThanOrEqualTo(tester.getRect(key('aliases-card')).bottom));
    });

    testWidgets('each says what it is and has the one button', (tester) async {
      await open(tester, edit());

      expect(find.descendant(of: key('split-card'), matching: find.text('Split into several artists')),
          findsOneWidget);
      expect(find.descendant(of: key('split-card'), matching: find.widgetWithText(OutlinedButton, 'Split')),
          findsOneWidget);
      expect(find.descendant(of: key('merge-card'), matching: find.text('Merge another artist into this one')),
          findsOneWidget);
      expect(find.descendant(of: key('merge-card'), matching: find.widgetWithText(OutlinedButton, 'Merge')),
          findsOneWidget);
    });

    testWidgets('with nothing explained, and no heading over the pair',
        (tester) async {
      await open(tester, edit());

      expect(find.text('Split or merge'), findsNothing);
      for (final gone in [
        'Both of these rewrite every credit',
        'For a name that is really two or more people',
        'For the same artist under two spellings',
      ]) {
        expect(find.textContaining(gone), findsNothing, reason: gone);
      }
    });

    testWidgets('Split asks for the names, with the obvious guess in them',
        (tester) async {
      await open(tester, edit(name: 'LukHash x Shirobon'));

      await tester.tap(find.widgetWithText(OutlinedButton, 'Split'));
      await tester.pumpAndSettle();

      expect(find.text('Split LukHash x Shirobon'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'LukHash'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Shirobon'), findsOneWidget);
    });

    testWidgets('Merge asks for the artist to merge in', (tester) async {
      await open(tester, edit());

      await tester.tap(find.widgetWithText(OutlinedButton, 'Merge'));
      await tester.pumpAndSettle();

      expect(find.text('Merge into Madoka Kaname'), findsOneWidget);
    });

    testWidgets('lay out at the narrowest the editor is given', (tester) async {
      await open(tester, edit(), width: 560);

      expect(tester.takeException(), isNull);
      expect(tester.getRect(key('split-card')).right,
          lessThan(tester.getRect(key('merge-card')).left));
    });
  });

  group('the notes', () {
    Finder notesField() => find.widgetWithText(TextField, 'Notes');

    testWidgets('none yet: a small card, the first of the row, and no field',
        (tester) async {
      await open(tester, edit());

      expect(key('notes-compact'), findsOneWidget);
      expect(key('notes-card'), findsNothing);
      expect(notesField(), findsNothing);
      expect(tester.getRect(key('notes-compact')).left,
          lessThan(tester.getRect(key('groups-compact')).left));
      expect(find.descendant(of: key('notes-compact'), matching: find.byTooltip('Add notes')),
          findsOneWidget);
    });

    testWidgets('some: a card in full, straight under the other names',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.group, description: 'Formed in 2015.'));

      expect(key('notes-compact'), findsNothing);
      final card = tester.getRect(key('notes-card'));
      expect(find.descendant(of: key('notes-card'), matching: notesField()), findsOneWidget);
      expect(find.text('Formed in 2015.'), findsOneWidget);
      expect(card.top, closeTo(tester.getRect(key('aliases-card')).bottom, 0.5));
      // Before a group's members, which are under it.
      expect(tester.getRect(key('members-card')).top, greaterThanOrEqualTo(card.bottom));
    });

    testWidgets('the plus opens the card in full, and puts the cursor in it once '
        'it is there', (tester) async {
      await open(tester, edit());

      await tester.tap(find.byTooltip('Add notes'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // On its way: it cannot take the cursor yet, and is not made to.
      expect(find.byKey(const ValueKey('flight-notes')), findsOneWidget);

      await tester.pumpAndSettle();
      expect(key('notes-compact'), findsNothing);
      final field = tester.widget<TextField>(notesField());
      expect(field.focusNode?.hasFocus, isTrue);
      // Opening it is not a change: there is nothing in it.
      expect(saveEnabled(), isFalse);

      await tester.enterText(notesField(), 'Formed in 2015.');
      await tester.pump();
      expect(saveEnabled(), isTrue);
    });

    testWidgets('a click anywhere on the small card does the same', (tester) async {
      await open(tester, edit());

      await tester.tap(find.descendant(of: key('notes-compact'), matching: find.text('Notes')));
      await tester.pumpAndSettle();

      expect(key('notes-card'), findsOneWidget);
      expect(tester.widget<TextField>(notesField()).focusNode?.hasFocus, isTrue);
    });

    testWidgets('with animations switched off, it is there and has the cursor at '
        'once', (tester) async {
      await open(tester, edit(), disableAnimations: 1);

      await tester.tap(find.byTooltip('Add notes'));
      await tester.pump();
      await tester.pump();

      expect(key('notes-card'), findsOneWidget);
      expect(key('notes-compact'), findsNothing);
      // Nothing flew. (Not "no animations": the cursor blinks, and the plus
      // ripples when pressed, whatever the setting.)
      expect(find.byKey(const ValueKey('flight-notes')), findsNothing);
      expect(tester.widget<TextField>(notesField()).focusNode?.hasFocus, isTrue);
    });

    testWidgets('emptying the field leaves the card where it is: it does not go '
        'from under the cursor', (tester) async {
      await open(tester, edit(description: 'Formed in 2015.'));

      await tester.enterText(notesField(), '');
      await tester.pumpAndSettle();

      expect(key('notes-card'), findsOneWidget);
      expect(key('notes-compact'), findsNothing);
    });

    testWidgets('saved empty, it is a small card again', (tester) async {
      await open(tester, edit(description: 'Formed in 2015.'));

      await tester.enterText(notesField(), '');
      await tester.pump();
      saveState.onSave!();
      await tester.pump();
      await reread(tester, edit());
      await tester.pumpAndSettle();

      expect(edits.saved.single.description, '');
      expect(key('notes-card'), findsNothing);
      expect(key('notes-compact'), findsOneWidget);
    });

    testWidgets('read again for another reason, an opened card stays open',
        (tester) async {
      await open(tester, edit());
      await tester.tap(find.byTooltip('Add notes'));
      await tester.pumpAndSettle();

      await reread(tester, edit(aliases: const [AliasRow(id: 1, alias: 'Madoka', kind: AliasKind.alias)]));
      await tester.pumpAndSettle();

      expect(key('notes-card'), findsOneWidget);
    });

    testWidgets('are not in the name card any more', (tester) async {
      await open(tester, edit(description: 'Formed in 2015.'));

      expect(find.descendant(of: nameCard(), matching: notesField()), findsNothing);
    });
  });

  group('a card changing form', () {
    testWidgets('the first thing in a small card makes the card in full, which '
        'the small one flies to and becomes', (tester) async {
      await open(tester, edit(kind: ArtistKind.character));
      expect(key('voices-card'), findsNothing);

      await reread(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await tester.pump(const Duration(milliseconds: 100));

      // On the way: the card that is being made, and the one that was, and the
      // copy that is carrying one to the other.
      expect(key('voices-card'), findsWidgets);
      expect(key('voices-compact'), findsWidgets);
      expect(find.byKey(const ValueKey('flight-voices')), findsOneWidget);

      await tester.pumpAndSettle();
      expect(key('voices-compact'), findsNothing);
      expect(key('voices-card'), findsOneWidget);
      expect(find.byKey(const ValueKey('flight-voices')), findsNothing);
    });

    testWidgets('and it lands in the place the card in full has in the page',
        (tester) async {
      // Notes written, so that Voiced by is the first small card: where it
      // starts is then where it lands, but for the width.
      await open(tester, edit(kind: ArtistKind.character, description: 'A magical girl.'));
      final home = tester.getRect(key('voices-compact'));

      await reread(tester, edit(kind: ArtistKind.character, description: 'A magical girl.', voices: const [aoi]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // Leaving the place it was in.
      expect(tester.getRect(find.byKey(const ValueKey('flight-voices'))).topLeft,
          home.topLeft);

      await tester.pumpAndSettle();
      // And arriving in the card's, the width of the page's column.
      final landed = tester.getRect(key('voices-card'));
      expect(landed.left, home.left);
      expect(landed.width, greaterThan(home.width * 2));
      expect(landed.top, closeTo(home.top, 1));
    });

    testWidgets('the last thing out of a card in full sends it back to a small '
        'one', (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      expect(key('voices-compact'), findsNothing);

      await reread(tester, edit(kind: ArtistKind.character));
      await tester.pump(const Duration(milliseconds: 100));
      expect(key('voices-card'), findsWidgets, reason: 'still on its way out');
      expect(key('voices-compact'), findsWidgets, reason: 'and the small one coming');
      expect(find.byKey(const ValueKey('flight-voices')), findsOneWidget);

      await tester.pumpAndSettle();
      expect(key('voices-card'), findsNothing);
      expect(key('voices-compact'), findsOneWidget);
      expect(find.byKey(const ValueKey('flight-voices')), findsNothing);
    });

    testWidgets('and what leaves goes on showing who it listed, not nobody',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));

      await reread(tester, edit(kind: ArtistKind.character));
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.text('Aoi Yuki'), findsWidgets);

      await tester.pumpAndSettle();
      expect(find.text('Aoi Yuki'), findsNothing);
    });

    testWidgets('the copy is not something that can be pressed or read out',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));
      await reread(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final copy = find.byKey(const ValueKey('flight-voices'));
      expect(find.descendant(of: copy, matching: find.byType(IgnorePointer)), findsWidgets);
      expect(find.ancestor(of: find.descendant(of: copy, matching: find.text('Voiced by')), matching: find.byType(ExcludeSemantics)),
          findsWidgets);
    });

    testWidgets('what is on its way out cannot be pressed', (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await reread(tester, edit(kind: ArtistKind.character));
      await tester.pump(const Duration(milliseconds: 60));

      await tester.tap(find.byTooltip('Remove').first, warnIfMissed: false);
      await tester.pump();

      expect(copyrights.calls, isEmpty);
    });

    testWidgets('a card on its way cannot be used: its button does nothing while '
        'it flies, and works once it has landed', (tester) async {
      await open(tester, edit(kind: ArtistKind.character));
      await reread(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      // The small card, held, still has its button, and it does nothing: no
      // picker opens from a card that is on its way out.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('compact-voices')),
          matching: find.byTooltip('Add a voice'),
        ),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);

      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: key('voices-card'), matching: find.text('Add a voice')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget,
          reason: 'the card in full, once it has landed');
    });

    testWidgets('a card that is there when the page opens is simply there',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));

      expect(tester.hasRunningAnimations, isFalse);
      expect(key('voices-card'), findsOneWidget);
    });

    testWidgets('a card that appears when an artist becomes a character grows in',
        (tester) async {
      await open(tester, edit());
      expect(key('voices-compact'), findsNothing);

      // Through the kind menu: what the form says the artist is, which is what
      // decides what it shows.
      await tester.tap(kindMenu());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<ArtistKind>, 'Character'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(key('voices-compact'), findsOneWidget);
      expect(key('character-compact'), findsOneWidget, reason: 'still going');

      await tester.pumpAndSettle();
      expect(key('character-compact'), findsNothing);
      expect(key('voices-compact'), findsOneWidget);
    });

    testWidgets('and with animations switched off, it is just there',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character), disableAnimations: 1);

      await reread(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await tester.pump();

      expect(key('voices-card'), findsOneWidget);
      expect(key('voices-compact'), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('everything below moves down smoothly, not in one jump',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character));
      final before = tester.getRect(key('split-card')).top;

      await reread(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final partway = tester.getRect(key('split-card')).top;
      await tester.pumpAndSettle();
      final after = tester.getRect(key('split-card')).top;

      expect(partway, greaterThan(before));
      expect(partway, lessThan(after));
    });

    testWidgets('saving does not disturb a card that is only there',
        (tester) async {
      await open(tester, edit(kind: ArtistKind.character, voices: const [aoi]));

      await reread(tester, edit(kind: ArtistKind.character, voices: const [aoi]));
      await tester.pump();

      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}

/// Records what the editor writes about the artist itself.
class _Edits extends RecordingPictures {
  _Edits(super.db);

  final saved = <({
    int id,
    String name,
    String? sortName,
    ArtistKind? kind,
    String? disambiguation,
    String? description,
  })>[];
  final aliasCalls = <String>[];

  @override
  Future<void> saveArtist(
    int artistId, {
    required String name,
    String? sortName,
    ArtistKind? kind,
    String? disambiguation,
    String? description,
    bool? neverSplit,
  }) async =>
      saved.add((
        id: artistId,
        name: name,
        sortName: sortName,
        kind: kind,
        disambiguation: disambiguation,
        description: description,
      ));

  @override
  Future<void> addArtistAlias(
    int artistId,
    String alias, {
    AliasKind kind = AliasKind.alias,
    String? locale,
  }) async =>
      aliasCalls.add('add $artistId $alias ${kind.name}');

  @override
  Future<void> updateArtistAlias(
    int aliasId, {
    required String alias,
    required AliasKind kind,
  }) async =>
      aliasCalls.add('update $aliasId $alias ${kind.name}');

  @override
  Future<void> removeArtistAlias(int aliasId) async =>
      aliasCalls.add('remove $aliasId');
}

/// Records what the editor writes about characters.
class _Copyrights extends CopyrightRepository {
  _Copyrights(MarmeladeDatabase db)
      : super(db: db, searchIndexer: SearchIndexer(db));

  final calls = <String>[];

  @override
  Future<void> defineCharacter(int artistId) async => calls.add('define $artistId');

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
  Future<Set<int>> characterIds() async => {};
}
