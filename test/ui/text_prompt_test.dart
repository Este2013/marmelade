import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/widgets/text_prompt.dart';

void main() {
  testWidgets('survives the keyboard closing while it fades out',
      (tester) async {
    addTearDown(tester.view.reset);
    String? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await askForText(
              context,
              title: 'New playlist',
              confirm: 'Create',
            ),
            child: const Text('ask'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ask'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Mix');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 20));
    // The keyboard goes, and the fading dialog is laid out and built again.
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.platformDispatcher.textScaleFactorTestValue = 1.1;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpAndSettle();
    expect(answer, 'Mix');
    expect(tester.takeException(), isNull);
  });
}
