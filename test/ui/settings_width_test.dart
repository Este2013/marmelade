import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/features/settings/settings_view.dart';

/// Takes the page down before the test ends: letting go of what it follows in
/// the database takes a moment, which would count as a timer left running.
void settingsTest(String what, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(what, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

/// Settings' content stops growing at a readable width on a big window, and
/// still uses the whole width, less its margins, on a small one.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  Future<Rect> diagnosticsCard(WidgetTester tester, double width) async {
    await tester.binding.setSurfaceSize(Size(width, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          settingsTabRequestProvider.overrideWith(
            () => ViewSetting<SettingsTab?>(SettingsTab.feedback),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsView())),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.ancestor(of: find.text('Log level'), matching: find.byType(Card));
    return tester.getRect(card);
  }

  settingsTest('a maximised window centres the content at the cap', (tester) async {
    final card = await diagnosticsCard(tester, 1900);
    expect(card.width, closeTo(settingsContentMaxWidth, 0.5));
    expect(card.center.dx, closeTo(1900 / 2, 0.5));
  });

  settingsTest('a narrow window keeps the usual margins', (tester) async {
    final card = await diagnosticsCard(tester, 800);
    expect(card.left, closeTo(24, 0.5));
    expect(card.right, closeTo(800 - 24, 0.5));
  });
}
