import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, TextInputAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/features/edit/picture_section.dart';

/// Adding an alternative name, and the romanisation that fills itself in.
///
/// The report behind it: a title in kana has an obvious romanisation, and
/// typing it out by hand for every one is exactly the sort of work a computer
/// should have done. Choosing "Romanisation" for an empty field now does it.
/// The things worth pinning are the ways that could go wrong -- overwriting
/// somebody's typing, offering a "romanisation" of something already in Latin
/// letters, and pretending to have read a kanji.
void main() {
  /// What the section was told to add, in order.
  late List<(String, AliasKind)> added;

  setUp(() => added = []);

  Widget host({
    String source = '',
    List<AliasRow> aliases = const [],
    bool enabled = true,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AliasSection(
            title: 'Other titles',
            subtitle: 'Other names.',
            aliases: aliases,
            sourceName: source,
            enabled: enabled,
            onAdd: (alias, kind) async => added.add((alias, kind)),
            onRemove: (_) async {},
          ),
        ),
      ),
    );
  }

  Future<void> pump(WidgetTester tester, Widget app) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app);
  }

  Future<void> choose(WidgetTester tester, String kind) async {
    await tester.tap(find.byType(DropdownButtonFormField<AliasKind>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(kind).last);
    await tester.pumpAndSettle();
  }

  TextField field(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField));

  String text(WidgetTester tester) => field(tester).controller!.text;

  group('choosing Romanisation', () {
    testWidgets('fills an empty field from the title', (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      expect(text(tester), isEmpty, reason: 'nothing until a kind is chosen');

      await choose(tester, 'Romanisation');

      expect(text(tester), 'Pinokiopii');
    });

    testWidgets('and leaves the caret at the end, ready to add', (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');

      final selection = field(tester).controller!.selection;
      expect(selection.isCollapsed, isTrue);
      expect(selection.baseOffset, 'Pinokiopii'.length);
    });

    testWidgets('and puts the caret in the field', (tester) async {
      // Whoever chose it is about to press Add or fix a letter; either way the
      // next key belongs here, not on the dropdown they just used.
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');

      expect(field(tester).focusNode!.hasFocus, isTrue);
    });

    testWidgets('selects what it could not read, to be typed over',
        (tester) async {
      await pump(tester, host(source: '夜に駆ける'));
      await choose(tester, 'Romanisation');

      expect(text(tester), '夜 ni 駆 keru');
      final selection = field(tester).controller!.selection;
      expect(selection.start, 0);
      expect(selection.end, 1, reason: 'the first kanji, and only it');
    });

    testWidgets('and says that kanji are left to the person', (tester) async {
      await pump(tester, host(source: '夜に駆ける'));
      expect(find.textContaining('left as it is'), findsNothing);

      await choose(tester, 'Romanisation');

      expect(find.textContaining('left as it is'), findsOneWidget);
    });

    testWidgets('and stops saying so once the kanji are gone', (tester) async {
      await pump(tester, host(source: '夜に駆ける'));
      await choose(tester, 'Romanisation');

      await tester.enterText(find.byType(TextField), 'Yoru ni Kakeru');
      await tester.pump();

      expect(find.textContaining('left as it is'), findsNothing);
    });

    testWidgets('does not overwrite what was already typed', (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      await tester.enterText(find.byType(TextField), 'Pinoko');
      await tester.pump();

      await choose(tester, 'Romanisation');

      expect(text(tester), 'Pinoko');
    });

    testWidgets('offers nothing for a name already in Latin letters',
        (tester) async {
      await pump(tester, host(source: 'PinocchioP'));
      await choose(tester, 'Romanisation');

      expect(text(tester), isEmpty);
      expect(find.textContaining('kanji especially'), findsNothing);
    });

    testWidgets('offers nothing that is only the same name in another width',
        (tester) async {
      await pump(tester, host(source: 'ＲＥＯＬ'));
      await choose(tester, 'Romanisation');

      expect(text(tester), isEmpty);
    });

    testWidgets('offers nothing when it is already there', (tester) async {
      await pump(
        tester,
        host(
          source: 'ぴのきおぴー',
          aliases: const [
            AliasRow(id: 1, alias: 'pinokiopii', kind: AliasKind.romanization),
          ],
        ),
      );
      await choose(tester, 'Romanisation');

      expect(text(tester), isEmpty, reason: 'differs only in case');
    });

    testWidgets('says why when a title is all kanji', (tester) async {
      // Silence here would read as the feature being broken.
      await pump(tester, host(source: '千本桜'));
      await choose(tester, 'Romanisation');

      expect(text(tester), isEmpty);
      expect(find.textContaining("can't read these"), findsOneWidget);
    });

    testWidgets('says the same of Hangul, which it does not read either',
        (tester) async {
      await pump(tester, host(source: '방탄소년단'));
      await choose(tester, 'Romanisation');

      expect(text(tester), isEmpty);
      expect(find.textContaining("can't read these"), findsOneWidget);
    });

    testWidgets('does not guess a reading for a kanji', (tester) async {
      await pump(tester, host(source: '初音ミク'));
      await choose(tester, 'Romanisation');

      expect(text(tester), '初音 Miku');
    });

    testWidgets('follows the title as it stands now', (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      // The title was edited in the form, and the section was handed the new
      // text with it.
      await tester.pumpWidget(host(source: 'ようこそ'));

      await choose(tester, 'Romanisation');

      expect(text(tester), 'Youkoso');
    });

    testWidgets('does nothing without a title to go on', (tester) async {
      await pump(tester, host());
      await choose(tester, 'Romanisation');

      expect(text(tester), isEmpty);
      expect(find.textContaining('kanji especially'), findsNothing);
    });
  });

  group('choosing a different kind afterwards', () {
    testWidgets('takes its own suggestion back', (tester) async {
      // It was a romanisation; as an abbreviation it is just wrong.
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');
      expect(text(tester), 'Pinokiopii');

      await choose(tester, 'Abbreviation');

      expect(text(tester), isEmpty);
    });

    testWidgets('but not text that has been changed since', (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');
      await tester.enterText(find.byType(TextField), 'Pinokio-P');
      await tester.pump();

      await choose(tester, 'Abbreviation');

      expect(text(tester), 'Pinokio-P');
    });

    testWidgets('and comes back when Romanisation is chosen again',
        (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');
      await choose(tester, 'Abbreviation');

      await choose(tester, 'Romanisation');

      expect(text(tester), 'Pinokiopii');
    });

    testWidgets('never fills anything for a kind that is not a romanisation',
        (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Native script');

      expect(text(tester), isEmpty);
    });
  });

  group('changing a name that is there', () {
    // The names an artist has can be clicked: the one clicked is loaded into the
    // field, kind and all, to be changed where it stands.
    late List<(int, String, AliasKind)> updated;
    late List<int> removed;

    const pino = AliasRow(id: 1, alias: 'Pino', kind: AliasKind.abbreviation);
    const native =
        AliasRow(id: 2, alias: 'ぴのきおぴー', kind: AliasKind.nativeScript);

    setUp(() {
      updated = [];
      removed = [];
    });

    Widget editable({
      List<AliasRow> aliases = const [pino, native],
      bool enabled = true,
      String source = '',
    }) {
      return MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AliasSection(
              title: 'Other names',
              subtitle: 'Other names.',
              aliases: aliases,
              sourceName: source,
              enabled: enabled,
              onAdd: (alias, kind) async => added.add((alias, kind)),
              onRemove: (id) async => removed.add(id),
              onUpdate: (id, alias, kind) async => updated.add((id, alias, kind)),
            ),
          ),
        ),
      );
    }

    Finder chip(AliasRow alias) => find.byKey(ValueKey('alias-${alias.id}'));

    Future<void> click(WidgetTester tester, AliasRow alias) async {
      await tester.tap(find.descendant(of: chip(alias), matching: find.text(alias.alias)));
      await tester.pumpAndSettle();
    }

    /// The kind the menu is showing.
    Finder shows(String kind) => find.descendant(
          of: find.byType(DropdownButtonFormField<AliasKind>),
          matching: find.text(kind),
        );

    testWidgets('the names are plain chips where nothing can change them',
        (tester) async {
      await pump(tester, host(aliases: const [pino, native]));

      expect(find.byType(InputChip), findsNothing);
      expect(find.byType(Chip), findsNWidgets(2));
    });

    testWidgets('and buttons where something can', (tester) async {
      await pump(tester, editable());

      expect(find.byType(InputChip), findsNWidgets(2));
    });

    testWidgets('clicking one loads what it says into the field', (tester) async {
      await pump(tester, editable());

      await click(tester, native);

      expect(text(tester), 'ぴのきおぴー');
    });

    testWidgets('and what kind it is', (tester) async {
      await pump(tester, editable());
      expect(shows('Alias'), findsOneWidget);

      await click(tester, native);

      expect(shows('Native script'), findsOneWidget);
      expect(shows('Alias'), findsNothing);
    });

    testWidgets('puts the cursor in the field, ready to type', (tester) async {
      // What the platform does with the text of a field that has just been given
      // the focus -- select it, on a desktop; leave it, on a phone -- is its own
      // business, and not something to pin here.
      await pump(tester, editable());

      await click(tester, pino);

      expect(field(tester).focusNode!.hasFocus, isTrue);
      expect(text(tester), 'Pino');
    });

    testWidgets('marks which name it is, and no other', (tester) async {
      await pump(tester, editable());

      await click(tester, pino);

      expect(tester.widget<InputChip>(chip(pino)).selected, isTrue);
      expect(tester.widget<InputChip>(chip(native)).selected, isFalse);
    });

    testWidgets('says the field is for changing it, not adding', (tester) async {
      await pump(tester, editable());
      expect(find.widgetWithText(TextField, 'Add a name'), findsOneWidget);

      await click(tester, pino);

      expect(find.widgetWithText(TextField, 'Change this name'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Add a name'), findsNothing);
    });

    testWidgets('and its button is Update, with a way out beside it',
        (tester) async {
      await pump(tester, editable());
      expect(find.byTooltip('Update'), findsNothing);
      expect(find.byTooltip('Cancel'), findsNothing);

      await click(tester, pino);

      expect(find.byTooltip('Update'), findsOneWidget);
      expect(find.byTooltip('Cancel'), findsOneWidget);
      expect(find.byTooltip('Add'), findsNothing);
    });

    testWidgets('Update writes what the field says, for that name',
        (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await tester.enterText(find.byType(TextField), 'Pinoko');
      await tester.tap(find.byTooltip('Update'));
      await tester.pumpAndSettle();

      expect(updated, [(1, 'Pinoko', AliasKind.abbreviation)]);
      expect(added, isEmpty, reason: 'changed where it stands, not added');
    });

    testWidgets('and the kind chosen beside it', (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await choose(tester, 'Misspelling');
      await tester.tap(find.byTooltip('Update'));
      await tester.pumpAndSettle();

      expect(updated, [(1, 'Pino', AliasKind.misspelling)]);
    });

    testWidgets('Enter does the same', (tester) async {
      await pump(tester, editable());
      await click(tester, native);

      await tester.enterText(find.byType(TextField), 'ぴのきお');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(updated, [(2, 'ぴのきお', AliasKind.nativeScript)]);
    });

    testWidgets('and the row is for adding again afterwards', (tester) async {
      await pump(tester, editable());
      await click(tester, pino);
      await tester.enterText(find.byType(TextField), 'Pinoko');
      await tester.tap(find.byTooltip('Update'));
      await tester.pumpAndSettle();

      expect(text(tester), isEmpty);
      expect(find.widgetWithText(TextField, 'Add a name'), findsOneWidget);
      expect(find.byTooltip('Add'), findsOneWidget);
      expect(find.byTooltip('Update'), findsNothing);
      expect(find.byTooltip('Cancel'), findsNothing);
      expect(shows('Alias'), findsOneWidget,
          reason: 'the kind it was on before, not the one of the name written');
    });

    testWidgets('a field emptied of its name writes nothing, and stays loaded',
        (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.byTooltip('Update'));
      await tester.pumpAndSettle();

      expect(updated, isEmpty);
      expect(find.byTooltip('Update'), findsOneWidget);
      expect(tester.widget<InputChip>(chip(pino)).selected, isTrue);
    });

    testWidgets('Cancel lets it go without writing anything', (tester) async {
      await pump(tester, editable());
      await click(tester, native);
      await tester.enterText(find.byType(TextField), 'something else');

      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();

      expect(updated, isEmpty);
      expect(text(tester), isEmpty);
      expect(find.widgetWithText(TextField, 'Add a name'), findsOneWidget);
      expect(tester.widget<InputChip>(chip(native)).selected, isFalse);
      expect(shows('Alias'), findsOneWidget, reason: 'the kind it was before');
    });

    testWidgets('Escape does too', (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(updated, isEmpty);
      expect(text(tester), isEmpty);
      expect(find.byTooltip('Update'), findsNothing);
    });

    testWidgets('and so does clicking the same name again', (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await click(tester, pino);

      expect(text(tester), isEmpty);
      expect(find.byTooltip('Update'), findsNothing);
      expect(tester.widget<InputChip>(chip(pino)).selected, isFalse);
    });

    testWidgets('clicking another name swaps to it, and the way back is still '
        'to where the row started', (tester) async {
      await pump(tester, editable());
      await click(tester, pino);
      await click(tester, native);

      expect(text(tester), 'ぴのきおぴー');
      expect(shows('Native script'), findsOneWidget);
      expect(tester.widget<InputChip>(chip(pino)).selected, isFalse);
      expect(tester.widget<InputChip>(chip(native)).selected, isTrue);

      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(shows('Alias'), findsOneWidget,
          reason: 'not the kind of the first name clicked');
    });

    testWidgets('what had been typed for a new name comes back when the loaded '
        'one is let go', (tester) async {
      await pump(tester, editable());
      await tester.enterText(find.byType(TextField), 'half a name');
      await tester.pump();

      await click(tester, pino);
      expect(text(tester), 'Pino', reason: 'loaded over it');

      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(text(tester), 'half a name');
    });

    testWidgets('and when it is written', (tester) async {
      await pump(tester, editable());
      await tester.enterText(find.byType(TextField), 'half a name');
      await tester.pump();
      await click(tester, pino);

      await tester.tap(find.byTooltip('Update'));
      await tester.pumpAndSettle();

      expect(text(tester), 'half a name');
    });

    testWidgets('removing the name that is loaded lets it go as well',
        (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await tester.tap(find.descendant(
        of: chip(pino),
        matching: find.byTooltip('Delete'),
      ));
      await tester.pumpAndSettle();

      expect(removed, [1]);
      expect(text(tester), isEmpty);
      expect(find.byTooltip('Update'), findsNothing);
    });

    testWidgets('removing another one does not disturb it', (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await tester.tap(find.descendant(
        of: chip(native),
        matching: find.byTooltip('Delete'),
      ));
      await tester.pumpAndSettle();

      expect(removed, [2]);
      expect(text(tester), 'Pino');
      expect(find.byTooltip('Update'), findsOneWidget);
    });

    testWidgets('a name that is taken away from under it lets it go',
        (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      // The names as they are once it is gone: nothing here removed it.
      await tester.pumpWidget(editable(aliases: const [native]));
      await tester.pumpAndSettle();

      expect(text(tester), isEmpty);
      expect(find.byTooltip('Update'), findsNothing);
      expect(find.widgetWithText(TextField, 'Add a name'), findsOneWidget);
    });

    testWidgets('a name that is still there after the names change is kept',
        (tester) async {
      await pump(tester, editable());
      await click(tester, pino);

      await tester.pumpWidget(editable(aliases: const [pino, native]));
      await tester.pumpAndSettle();

      expect(text(tester), 'Pino');
      expect(find.byTooltip('Update'), findsOneWidget);
    });

    testWidgets('is not offered while editing is switched off', (tester) async {
      await pump(tester, editable(enabled: false));

      await tester.tap(find.descendant(of: chip(pino), matching: find.text('Pino')));
      await tester.pumpAndSettle();

      expect(text(tester), isEmpty);
      expect(tester.widget<InputChip>(chip(pino)).onPressed, isNull);
    });

    testWidgets('Enter does nothing while editing is switched off',
        (tester) async {
      await pump(tester, editable());
      await click(tester, pino);
      await tester.pumpWidget(editable(enabled: false));
      await tester.pump();

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(updated, isEmpty);
      expect(text(tester), 'Pino');
    });

    testWidgets('choosing Romanisation while one is loaded leaves its text '
        'alone', (tester) async {
      await pump(tester, editable(source: 'ぴのきおぴー'));
      await click(tester, pino);

      await choose(tester, 'Romanisation');

      expect(text(tester), 'Pino');
    });

    testWidgets('adding a new one still works beside it', (tester) async {
      await pump(tester, editable());

      await tester.enterText(find.byType(TextField), 'Pinoko');
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();

      expect(added, [('Pinoko', AliasKind.alias)]);
      expect(updated, isEmpty);
    });
  });

  group('adding', () {
    testWidgets('sends what was filled in, as a romanisation', (tester) async {
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();

      expect(added, [('Pinokiopii', AliasKind.romanization)]);
      expect(text(tester), isEmpty);
    });

    testWidgets('and what was typed over it', (tester) async {
      await pump(tester, host(source: '夜に駆ける'));
      await choose(tester, 'Romanisation');

      await tester.enterText(find.byType(TextField), 'Yoru ni Kakeru');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(added, [('Yoru ni Kakeru', AliasKind.romanization)]);
    });

    testWidgets('a field emptied by adding is not refilled with the same one',
        (tester) async {
      // The kind stays on Romanisation, and it is not a new choice.
      await pump(tester, host(source: 'ぴのきおぴー'));
      await choose(tester, 'Romanisation');
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();

      expect(text(tester), isEmpty);
    });

    testWidgets('Enter does nothing while editing is disabled, and keeps '
        'what was typed', (tester) async {
      // Enter reaches the add without going through the greyed-out button.
      await pump(tester, host(enabled: false));
      await tester.enterText(find.byType(TextField), 'Something');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(added, isEmpty);
      expect(text(tester), 'Something');
    });
  });
}
