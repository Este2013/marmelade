import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/features/settings/settings_view.dart';

/// A database whose optimise is held until the test lets it go, or fails it:
/// the real one finishes in milliseconds, which is no time to look at what the
/// tile does while it waits.
class _HeldDatabase extends MarmeladeDatabase {
  _HeldDatabase() : super(NativeDatabase.memory());

  final gate = Completer<OptimizeResult>();

  @override
  Future<OptimizeResult> optimize() => gate.future;
}

/// Takes the page down before the test ends: letting go of what it follows in
/// the database takes a moment, which would count as a timer left running.
void settingsTest(String what, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(what, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

/// Settings, Feedback: the log, and below it a place for things to press.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  Future<void> openDiagnostics(
    WidgetTester tester, {
    MarmeladeDatabase? database,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database ?? db),
          settingsTabRequestProvider.overrideWith(
            () => ViewSetting<SettingsTab?>(SettingsTab.feedback),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsView())),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Real artists to analyse: statistics are only recorded for a table that
  /// has rows.
  Future<void> addArtists() => db.customStatement('''
        WITH RECURSIVE n(i) AS (
          SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 300
        )
        INSERT INTO artists (name, name_key, created_at, updated_at)
        SELECT 'Artist ' || i, 'artist ' || i,
               strftime('%s', 'now'), strftime('%s', 'now')
          FROM n
      ''');

  Future<bool> hasStatistics() async => (await db
          .customSelect(
              "SELECT 1 FROM sqlite_master WHERE name = 'sqlite_stat1'")
          .get())
      .isNotEmpty;

  settingsTest('has a Tools section under the log', (tester) async {
    await openDiagnostics(tester);

    expect(find.text('Tools'), findsOneWidget);
    expect(find.text('Optimise database'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Tools')).dy,
      greaterThan(tester.getTopLeft(find.text('Log level')).dy),
      reason: 'a second section, below the first',
    );
  });

  settingsTest('says nothing runs unless it is pressed, and nothing has',
      (tester) async {
    await addArtists();
    await openDiagnostics(tester);

    expect(find.textContaining('Nothing here runs unless you press it'),
        findsOneWidget);
    expect(find.textContaining('Updated the statistics'), findsNothing);
    expect(find.textContaining('Nothing to do'), findsNothing);
    expect(await hasStatistics(), isFalse,
        reason: 'opening the page must not have gathered anything');
  });

  settingsTest('Run gathers the statistics and says how many tables',
      (tester) async {
    await addArtists();
    await openDiagnostics(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Updated the statistics of'), findsOneWidget);
    expect(find.textContaining(' tables in '), findsOneWidget);
    expect(await hasStatistics(), isTrue);
  });

  settingsTest('a second press says there was nothing to do', (tester) async {
    await addArtists();
    await openDiagnostics(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pumpAndSettle();

    expect(
      find.text('Nothing to do -- the statistics were already up to date.'),
      findsOneWidget,
    );
    expect(find.textContaining('Updated the statistics'), findsNothing,
        reason: 'the last run replaces the one before it');
  });

  settingsTest('shows progress while it runs, and gives the button back after',
      (tester) async {
    final held = _HeldDatabase();
    addTearDown(held.close);
    await openDiagnostics(tester, database: held);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pump();

    expect(
      find.byWidgetPredicate((w) =>
          w is CircularProgressIndicator && w.semanticsLabel == 'Optimising'),
      findsOneWidget,
    );
    expect(find.widgetWithText(OutlinedButton, 'Run'), findsNothing,
        reason: 'a second press while one is running would queue another');

    held.gate.complete(
      const OptimizeResult(tables: ['artists', 'tracks'], elapsed: Duration(milliseconds: 7)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Updated the statistics of 2 tables in 7 ms.'),
        findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Run'), findsOneWidget);
  });

  settingsTest('says the count of one table in the singular', (tester) async {
    final held = _HeldDatabase();
    addTearDown(held.close);
    await openDiagnostics(tester, database: held);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pump();
    held.gate.complete(
      const OptimizeResult(tables: ['artists'], elapsed: Duration(milliseconds: 3)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Updated the statistics of 1 table in 3 ms.'),
        findsOneWidget);
  });

  settingsTest('says so when it fails, and can be pressed again',
      (tester) async {
    final held = _HeldDatabase();
    addTearDown(held.close);
    await openDiagnostics(tester, database: held);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pump();
    held.gate.completeError(StateError('disk I/O error'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not optimise the database'),
        findsOneWidget);
    expect(find.textContaining('disk I/O error'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Run'), findsOneWidget);
  });

  settingsTest('announces what it did to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    await addArtists();
    await openDiagnostics(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Run'));
    await tester.pumpAndSettle();

    final result = tester
        .getSemantics(find.textContaining('Updated the statistics of'))
        .getSemanticsData();
    expect(result.flagsCollection.isLiveRegion, isTrue);
    handle.dispose();
  });
}
