import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/features/settings/feedback_dialog.dart';
import 'package:marmelade/services/feedback/issue_tracker.dart';

void main() {
  late MarmeladeDatabase db;
  final asked = <Uri>[];

  setUp(() async {
    asked.clear();
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });
  tearDown(() => db.close());

  Map<String, Object> issue(int number, String title, {String by = 'sam', String state = 'open', String host = 'github.com'}) => {
        'number': number,
        'title': title,
        'html_url': 'https://$host/x/y/issues/$number',
        'updated_at': '2026-12-29T10:00:00Z',
        'state': state,
        'comments': 1,
        'user': {'login': by},
      };

  Future<void> pump(WidgetTester tester, {int status = 200}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        issueTrackerProvider.overrideWithValue(IssueTracker(
          repository: 'x/y',
          client: MockClient((request) async {
            asked.add(request.url);
            return http.Response(
              jsonEncode({
                'items': [
                  issue(1, 'No sound'),
                  issue(2, 'Darker theme', by: 'alex', state: 'closed'),
                  issue(3, 'Elsewhere', host: 'example.com'),
                ],
              }),
              status,
            );
          }),
        )),
      ],
      child: const MaterialApp(home: Scaffold(body: FeedbackDialog())),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('asks for a name once, then lists what that person wrote or joined', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'not a name');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);

    await tester.enterText(find.byType(TextField), '@sam');
    await tester.pump();
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(asked.single.queryParameters['q'], 'repo:x/y is:issue involves:sam');
    expect(find.text('No sound'), findsOneWidget);
    expect(find.text('Still open · 1 comment'), findsOneWidget);
    expect(find.text('Closed · 1 comment · by alex'), findsOneWidget);
    expect(find.text('Elsewhere'), findsNothing);
    expect(find.text('Issues you follow'), findsOneWidget);
    expect(await SettingsRepository(db).get(SettingKeys.githubUser, ''), 'sam');

    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(find.text('No sound'), findsOneWidget);
  });

  testWidgets('says so when GitHub does not know the name', (tester) async {
    await SettingsRepository(db).set(SettingKeys.githubUser, 'nobody');
    await pump(tester, status: 422);
    expect(find.text('GitHub knows nobody called nobody.'), findsOneWidget);
  });
}
