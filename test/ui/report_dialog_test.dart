import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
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
  late _Launcher launcher;
  late UrlLauncherPlatform original;

  setUp(() {
    original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher = _Launcher();
  });
  tearDown(() => UrlLauncherPlatform.instance = original);

  Future<void> open(WidgetTester tester, IssueKind kind, {Size size = const Size(1000, 1000)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appVersionProvider.overrideWith((ref) async => '9.9.9')],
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

  test('release notes lose their markup', () {
    expect(plainNotes('One.\r\n\r\n### Added\r\n\r\n- **A** thing\n- Another'), 'One.\n• A thing\n• Another');
  });
}
