import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/features/edit/edit_widgets.dart';

/// The copyright picker: every franchise before anything is typed, narrowed by
/// name or by another title, and a way to make one that is not there.
///
/// Against a real schema, like the artist picker's tests: nothing here is a
/// stream, so there is no cleanup timer to trip over.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  /// Makes a franchise directly, with some characters and another title.
  Future<int> make(
    String name, {
    int characters = 0,
    String? alias,
  }) async {
    final id = (await _repository(db).create(name))!;
    if (alias != null) await _repository(db).addAlias(id, alias);
    for (var i = 1; i <= characters; i++) {
      final character = await db.into(db.artists).insert(
            ArtistsCompanion.insert(
              name: '$name $i',
              nameKey: '${name.toLowerCase()} $i',
              kind: const Value(ArtistKind.character),
              copyrightId: Value(id),
            ),
          );
      expect(character, isPositive);
    }
    return id;
  }

  /// Opens the picker, leaving it on screen. [picked] catches what it returns.
  Future<void> open(
    WidgetTester tester, {
    Set<int> exclude = const {},
    List<PickedCopyright?>? picked,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    final result = await pickCopyright(
                      context,
                      ref,
                      title: 'Copyright for Antenna',
                      exclude: exclude,
                    );
                    picked?.add(result);
                  },
                  child: const Text('Choose'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  testWidgets('lists every one before a key is pressed, with its characters',
      (tester) async {
    await make('Puella Magi Madoka Magica', characters: 2);
    await make('Fate/stay night');

    await open(tester);

    expect(find.text('Copyright for Antenna'), findsOneWidget);
    expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
    expect(find.text('2 characters'), findsOneWidget);
    expect(find.text('Fate/stay night'), findsOneWidget);
    // Nothing to say about a franchise with no characters.
    expect(find.textContaining('character'), findsOneWidget);
  });

  testWidgets('says so when there are none, and that a name makes one',
      (tester) async {
    await open(tester);

    expect(find.textContaining('No copyrights yet'), findsOneWidget);
  });

  testWidgets('narrows by name, and by another title', (tester) async {
    await make('Puella Magi Madoka Magica', alias: 'Mahou Shoujo');
    await make('Fate/stay night');
    await open(tester);

    await type(tester, 'fate');
    expect(find.text('Fate/stay night'), findsOneWidget);
    expect(find.text('Puella Magi Madoka Magica'), findsNothing);

    await type(tester, 'shoujo');
    expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
    expect(find.text('Fate/stay night'), findsNothing);
  });

  testWidgets('says so when nothing matches', (tester) async {
    await make('Fate/stay night');
    await open(tester);

    await type(tester, 'zzzz');

    expect(find.text('Nothing matches that.'), findsOneWidget);
  });

  testWidgets('leaves out the ones it was asked to', (tester) async {
    final madoka = await make('Puella Magi Madoka Magica');
    await make('Fate/stay night');

    await open(tester, exclude: {madoka});

    expect(find.text('Puella Magi Madoka Magica'), findsNothing);
    expect(find.text('Fate/stay night'), findsOneWidget);
  });

  testWidgets('returns the one that is tapped', (tester) async {
    final fate = await make('Fate/stay night');
    final picked = <PickedCopyright?>[];
    await open(tester, picked: picked);

    await tester.tap(find.text('Fate/stay night'));
    await tester.pumpAndSettle();

    expect(picked, [(id: fate, name: 'Fate/stay night')]);
  });

  testWidgets('returns nothing when it is cancelled', (tester) async {
    await make('Fate/stay night');
    final picked = <PickedCopyright?>[];
    await open(tester, picked: picked);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(picked, [null]);
  });

  group('making one', () {
    testWidgets('is offered for what is typed, when nothing is called that',
        (tester) async {
      await make('Fate/stay night');
      await open(tester);

      await type(tester, 'Touhou Project');

      expect(find.text('No copyright called "Touhou Project" yet.'),
          findsOneWidget);
      expect(find.text('Create copyright'), findsOneWidget);
    });

    testWidgets('is not offered when one already goes by that name',
        (tester) async {
      await make('Fate/stay night');
      await open(tester);

      await type(tester, 'fate/stay night');

      expect(find.text('Create copyright'), findsNothing);
    });

    testWidgets('makes it and returns it', (tester) async {
      await make('Fate/stay night');
      final picked = <PickedCopyright?>[];
      await open(tester, picked: picked);

      await type(tester, 'Touhou Project');
      await tester.tap(find.text('Create copyright'));
      await tester.pumpAndSettle();

      final made = await db.select(db.copyrights).get();
      expect(made.map((c) => c.name), contains('Touhou Project'));
      final id = made.singleWhere((c) => c.name == 'Touhou Project').id;
      expect(picked, [(id: id, name: 'Touhou Project')]);
    });

    testWidgets('says so, and stays open, for a name with nothing in it',
        (tester) async {
      final picked = <PickedCopyright?>[];
      await open(tester, picked: picked);

      await type(tester, '???');
      await tester.tap(find.text('Create copyright'));
      await tester.pumpAndSettle();

      expect(find.text('That name has nothing in it to go by.'), findsOneWidget);
      expect(picked, isEmpty, reason: 'the dialog is still open');
      expect(await db.select(db.copyrights).get(), isEmpty);
    });
  });
}

CopyrightRepository _repository(MarmeladeDatabase db) =>
    CopyrightRepository(db: db, searchIndexer: SearchIndexer(db));
