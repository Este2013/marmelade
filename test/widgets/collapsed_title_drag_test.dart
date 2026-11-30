import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/window_chrome.dart';
import 'package:marmelade/widgets/collapsing_header.dart';
import 'package:window_manager/window_manager.dart';

/// A detail page scrolled past its title puts that title in the caption
/// strip. The strip has to go on moving the window: everywhere but a real
/// control has to fall through to the drag area behind it.
void main() {
  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: WindowChrome(
            content: Row(
              children: [
                IconButton(onPressed: () {}, icon: const Icon(Icons.arrow_back), tooltip: 'Back'),
                Expanded(
                  child: CollapsedTitle(
                    leading: const Icon(Icons.person_outline, key: Key('leading')),
                    title: 'sweet ARMS',
                    actions: [
                      IconButton(onPressed: () {}, icon: const Icon(Icons.edit_outlined), tooltip: 'Edit this artist'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  /// Whether a press at [at] reaches the strip's drag area.
  bool drags(WidgetTester tester, Offset at) {
    final area = tester.renderObject(find.descendant(
      of: find.byType(DragToMoveArea),
      matching: find.byType(Listener),
    ).first);
    return tester.hitTestOnBinding(at).path.any((entry) => entry.target == area);
  }

  testWidgets('the empty strip beside a collapsed title moves the window', (tester) async {
    await pump(tester);
    final edit = tester.getRect(find.byTooltip('Edit this artist'));
    // Well to the right of the title and its actions, inside the row the
    // title's hover region spans.
    expect(drags(tester, Offset(edit.right + 200, edit.center.dy)), isTrue);
  });

  testWidgets('so do the name and the picture', (tester) async {
    await pump(tester);
    expect(drags(tester, tester.getCenter(find.text('sweet ARMS'))), isTrue);
    expect(drags(tester, tester.getCenter(find.byKey(const Key('leading')))), isTrue);
  });

  testWidgets('the buttons still take their own clicks', (tester) async {
    await pump(tester);
    expect(drags(tester, tester.getCenter(find.byTooltip('Edit this artist'))), isFalse);
    expect(drags(tester, tester.getCenter(find.byTooltip('Back'))), isFalse);
  });

  testWidgets('hovering anywhere along the row still shows the actions', (tester) async {
    await pump(tester);
    double opacity() => tester
        .widget<AnimatedOpacity>(find.ancestor(of: find.byTooltip('Edit this artist'), matching: find.byType(AnimatedOpacity)))
        .opacity;
    expect(opacity(), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    final edit = tester.getRect(find.byTooltip('Edit this artist'));
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(Offset(edit.right + 200, edit.center.dy));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
  });
}
