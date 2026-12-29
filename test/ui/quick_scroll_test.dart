import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/core/os/platform_support.dart' show debugTouch;
import 'package:marmelade/domain/list_sections.dart';
import 'package:marmelade/widgets/quick_scroll.dart';

void main() {
  setUp(() => debugTouch = true);
  tearDown(() => debugTouch = null);

  /// Ten sections of [each] items, named A to J.
  Future<void> pump(WidgetTester tester, {required int columns, int each = 30}) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final letters = 'ABCDEFGHIJ'.split('');
    const padding = EdgeInsets.only(top: 8, bottom: 24);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: QuickScroll(
          sections: [
            for (final (i, letter) in letters.indexed) ListSection(start: i * each, label: letter, name: 'Letter $letter'),
          ],
          itemCount: letters.length * each,
          columns: columns,
          padding: padding,
          spacing: columns == 1 ? 0 : 22,
          builder: (context, controller) {
            Widget item(BuildContext context, int i) => Text('${letters[i ~/ each]}$i');
            return columns == 1
                ? ListView.builder(controller: controller, padding: padding, itemExtent: 56, itemCount: 300, itemBuilder: item)
                : GridView.builder(
                    controller: controller,
                    padding: padding,
                    itemCount: 300,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisSpacing: 22),
                    itemBuilder: item,
                  );
          },
        ),
      ),
    ));
  }

  final strip = find.byKey(const Key('quick-scroll'));

  for (final columns in [1, 2, 3]) {
    testWidgets('dragging along the strip goes to the section, $columns across', (tester) async {
      await pump(tester, columns: columns);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -100));
      await tester.pump(const Duration(milliseconds: 300));

      final box = tester.getRect(strip);
      final finger = await tester.startGesture(box.topCenter + Offset(0, box.height * 0.55));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Letter F'), findsOneWidget);
      // The first of F, 150, at the very top.
      expect(tester.getTopLeft(find.text('F150')).dy, closeTo(0, 1));

      await finger.moveTo(box.topCenter + const Offset(0, 2));
      await tester.pump();
      expect(find.text('Letter A'), findsOneWidget);
      expect(tester.getTopLeft(find.text('A0')).dy, closeTo(8, 1));
      await finger.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('quick-scroll-bubble')), findsNothing);
    });
  }

  testWidgets('a hidden strip is out of the way of what is under it', (tester) async {
    await pump(tester, columns: 1);
    expect(strip.hitTestable(), findsNothing);
  });

  testWidgets('a short list has none', (tester) async {
    await pump(tester, columns: 3, each: 30);
    debugTouch = false;
    await pump(tester, columns: 1);
    expect(strip, findsNothing);
  });
}
