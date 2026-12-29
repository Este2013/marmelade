import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/features/settings/report_dialog.dart';
import 'package:marmelade/features/settings/updates_tile.dart' show plainNotes;
import 'package:marmelade/services/feedback/issue_report.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _Launcher extends UrlLauncherPlatform {
  final opened = <Uri>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(Uri.parse(url));
    return true;
  }
}

void main() {
  late MarmeladeDatabase db;
  late _Launcher launcher;
  late UrlLauncherPlatform original;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher = _Launcher();
  });
  tearDown(() async {
    UrlLauncherPlatform.instance = original;
    await db.close();
  });

  Future<void> open(WidgetTester tester, IssueKind kind, {Size size = const Size(1000, 1000)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [databaseProvider.overrideWithValue(db), appVersionProvider.overrideWith((ref) async => '9.9.9')],
        child: MaterialApp(
          home: Scaffold(body: ReportDialog(kind: kind, logExcerptOverride: 'a line to keep')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a bug goes with the log as it was edited', (tester) async {
    await open(tester, IssueKind.bug);
    await tester.tap(find.text('Open on GitHub'));
    await tester.pumpAndSettle();
    expect(launcher.opened, isEmpty, reason: 'it needs a title first');

    await tester.enterText(find.widgetWithText(TextField, 'In a few words'), 'No sound');
    await tester.enterText(find.widgetWithText(TextField, 'a line to keep'), 'changed');
    await tester.pump();
    await tester.tap(find.text('Open on GitHub'));
    await tester.pumpAndSettle();

    final body = launcher.opened.single.queryParameters['body']!;
    expect(body, contains('Marmelade 9.9.9'));
    expect(body, contains('changed'));
    expect(body, isNot(contains('a line to keep')));
  });

  testWidgets('what is switched off stays out', (tester) async {
    await open(tester, IssueKind.bug);
    await tester.enterText(find.widgetWithText(TextField, 'In a few words'), 'No sound');
    await tester.tap(find.text('Add the log'));
    await tester.tap(find.text('Add the version and the device'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open on GitHub'));
    await tester.pumpAndSettle();
    expect(launcher.opened.single.queryParameters['body'], isEmpty);
  });

  testWidgets('a request has no log, and fits a phone', (tester) async {
    await open(tester, IssueKind.feature, size: const Size(360, 640));
    expect(find.text('Add the log'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what was typed is there again after closing, until it is discarded', (tester) async {
    await open(tester, IssueKind.feature);
    await tester.enterText(find.widgetWithText(TextField, 'In a few words'), 'A sleep timer');
    // Closed at once, before the pause in which it would be written down.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    await open(tester, IssueKind.bug);
    expect(find.text('A sleep timer'), findsNothing, reason: 'a bug has a draft of its own');
    await open(tester, IssueKind.feature, size: const Size(360, 640));
    expect(find.text('A sleep timer'), findsOne);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    await open(tester, IssueKind.feature);
    expect(find.text('A sleep timer'), findsNothing);
  });

  testWidgets('one opened on GitHub is kept, and says so', (tester) async {
    await open(tester, IssueKind.feature);
    await tester.enterText(find.widgetWithText(TextField, 'In a few words'), 'A sleep timer');
    await tester.pump();
    await tester.tap(find.text('Open on GitHub'));
    await tester.pumpAndSettle();
    await open(tester, IssueKind.feature);
    expect(find.text('A sleep timer'), findsOne);
    expect(find.text('Start over'), findsOne);
  });

  testWidgets('without an account there is another way on', (tester) async {
    await open(tester, IssueKind.feature, size: const Size(360, 640));
    await tester.enterText(find.widgetWithText(TextField, 'In a few words'), 'A sleep timer');
    await tester.pump();
    await tester.tap(find.text('No account?'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Create an account'));
    await tester.pumpAndSettle();
    expect(launcher.opened.single.host, 'github.com');
    expect(find.text('A sleep timer'), findsOne);
  });

  test('release notes lose their markup', () {
    expect(plainNotes('One.\r\n\r\n### Added\r\n\r\n- **A** thing\n- Another'), 'One.\n• A thing\n• Another');
  });
}
