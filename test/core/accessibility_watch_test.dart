import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/core/logging/app_log.dart';
import 'package:marmelade/core/os/accessibility_watch.dart';

/// Putting "accessibility was on" in the log.
///
/// The engine's Windows accessibility bridge can end the process with nothing
/// in the Dart log, so the only way a crash log can say whether that bug was
/// even possible is for this line to be there. These drive the platform flag
/// the way a real client does, through `onSemanticsEnabledChanged`.
///
/// `testWidgets` switches semantics on for the whole test by default, which
/// would hide every transition below, so each test opts out with
/// `semanticsEnabled: false` and sets the starting state itself. Each also ends
/// with the override off: turning semantics on through the platform creates a
/// handle, and the end-of-test check for undisposed handles runs before any
/// `addTearDown` does.
void main() {
  List<String> a11yLines() => [
        for (final line in AppLog.instance.recentLines())
          if (line.contains('[a11y]')) line,
      ];

  testWidgets('records the baseline, then each switch the platform makes',
      (tester) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearSemanticsEnabledTestValue);
    platform.semanticsEnabledTestValue = false;

    final before = a11yLines().length;
    final watch = AccessibilityWatch()..start();
    addTearDown(watch.stop);

    expect(a11yLines().length, before + 1);
    expect(a11yLines().last, contains('accessibility is off at startup'));

    // What a UI Automation client enumerating the window ends up doing.
    platform.semanticsEnabledTestValue = true;
    expect(a11yLines().length, before + 2);
    expect(a11yLines().last, contains('switched on by the platform'));

    platform.semanticsEnabledTestValue = false;
    expect(a11yLines().length, before + 3);
    expect(a11yLines().last, contains('switched off by the platform'));
  }, semanticsEnabled: false);

  testWidgets('says when accessibility was already on at startup',
      (tester) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearSemanticsEnabledTestValue);
    platform.semanticsEnabledTestValue = true;

    final watch = AccessibilityWatch()..start();
    addTearDown(watch.stop);

    expect(a11yLines().last, contains('accessibility is on at startup'));

    platform.semanticsEnabledTestValue = false;
  }, semanticsEnabled: false);

  testWidgets('starting twice does not log or listen twice', (tester) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearSemanticsEnabledTestValue);
    platform.semanticsEnabledTestValue = false;

    final before = a11yLines().length;
    final watch = AccessibilityWatch()
      ..start()
      ..start();
    addTearDown(watch.stop);

    platform.semanticsEnabledTestValue = true;

    // One baseline line and one switch line, not two of each.
    expect(a11yLines().length, before + 2);

    platform.semanticsEnabledTestValue = false;
  }, semanticsEnabled: false);

  testWidgets('says nothing once stopped', (tester) async {
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearSemanticsEnabledTestValue);
    platform.semanticsEnabledTestValue = false;

    final watch = AccessibilityWatch()..start();
    final afterStart = a11yLines().length;

    watch.stop();
    platform.semanticsEnabledTestValue = true;

    expect(a11yLines().length, afterStart);

    platform.semanticsEnabledTestValue = false;
  }, semanticsEnabled: false);
}
