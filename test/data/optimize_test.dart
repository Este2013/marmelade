import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';

/// `PRAGMA optimize`, from a button.
///
/// SQLite plans from statistics it gathers when asked, and the app never asked,
/// so on a very large library a page can be planned from a bad guess. What is
/// worth pinning down is that the call really does leave statistics behind, that
/// it can say "nothing to do" -- SQLite's own pragma cannot, because it offers to
/// analyse an empty table every time -- that it notices a library that has grown
/// a great deal, and that it never touches what a person entered.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  /// [count] artists, numbered from [from]. In bulk, and with the timestamps
  /// set by hand: a column's `clientDefault` is not a default SQLite knows.
  Future<void> addArtists(int count, {int from = 1}) =>
      db.customStatement('''
        WITH RECURSIVE n(i) AS (
          SELECT $from UNION ALL SELECT i + 1 FROM n WHERE i < ${from + count - 1}
        )
        INSERT INTO artists (name, name_key, created_at, updated_at)
        SELECT 'Artist ' || i, 'artist ' || i,
               strftime('%s', 'now'), strftime('%s', 'now')
          FROM n
      ''');

  /// Whether `sqlite_stat1`, which only exists once something has analysed a
  /// table, has a row for [table].
  Future<bool> hasStatisticsFor(String table) async {
    final exists = await db.customSelect(
      "SELECT 1 FROM sqlite_master WHERE name = 'sqlite_stat1'",
    ).get();
    if (exists.isEmpty) return false;
    final rows = await db
        .customSelect('SELECT 1 FROM sqlite_stat1 WHERE tbl = ?', variables: [
      Variable(table),
    ]).get();
    return rows.isNotEmpty;
  }

  test('leaves statistics behind for a table that never had any', () async {
    await addArtists(500);
    expect(await hasStatisticsFor('artists'), isFalse);

    final result = await db.optimize();

    expect(await hasStatisticsFor('artists'), isTrue);
    expect(result.tables, contains('artists'));
    expect(result.wasUpToDate, isFalse);
  });

  test('lists the tables it changed, by name and in order', () async {
    await addArtists(50);

    final result = await db.optimize();

    expect(result.tables, [...result.tables]..sort());
    expect(result.tables.toSet().length, result.tables.length,
        reason: 'a table with several indexes is still one table');
  });

  test('says there was nothing to do the second time', () async {
    // The library has empty tables, and SQLite offers to analyse every one of
    // them again each time because an empty table never gets a statistics row.
    // That must not make a second press look like work.
    await addArtists(500);
    await db.optimize();

    final again = await db.optimize();

    expect(again.wasUpToDate, isTrue);
    expect(again.tables, isEmpty);
  });

  test('works on a database that has never held a song', () async {
    // Only what the app seeds itself is in it.
    final first = await db.optimize();
    final second = await db.optimize();

    expect(first.elapsed, greaterThanOrEqualTo(Duration.zero));
    expect(second.wasUpToDate, isTrue);
  });

  test('brings the statistics up to date once the library has grown a great '
      'deal', () async {
    // SQLite re-analyses a table that is 25 times what the last analysis saw,
    // and leaves one that merely grew alone: a button pressed again after a big
    // import should do something, and pressed after a few songs should not.
    await addArtists(20);
    await db.optimize();

    await addArtists(5, from: 21);
    expect((await db.optimize()).wasUpToDate, isTrue,
        reason: 'a quarter more is not worth another look');

    await addArtists(3000, from: 26);
    final result = await db.optimize();

    expect(result.tables, contains('artists'));
  });

  test('changes nothing a person entered', () async {
    await addArtists(300);
    Future<List<Object?>> names() async => [
          for (final row in await db
              .customSelect('SELECT name FROM artists ORDER BY id')
              .get())
            row.read<String>('name'),
        ];
    final before = await names();

    await db.optimize();

    expect(await names(), before);
  });

  test('is quick enough to be pressed on a whim', () async {
    await addArtists(5000);

    final result = await db.optimize();

    // Bounded by SQLite's own sampling, not by the size of the table.
    expect(result.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
