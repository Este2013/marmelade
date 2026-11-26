import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/widgets/side_by_side.dart';

/// Two things side by side and as tall as each other: the first as wide as it
/// is, the second the rest, both the height of the taller.
void main() {
  Future<void> pump(
    WidgetTester tester, {
    required Widget leading,
    required Widget trailing,
    double width = 600,
    double gap = 16,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            // Unbounded height, as in a list: what the two come to is up to them.
            child: SingleChildScrollView(
              child: SideBySide(gap: gap, leading: leading, trailing: trailing),
            ),
          ),
        ),
      ),
    );
  }

  Finder key(String name) => find.byKey(Key(name));

  /// Something of a size it says, whatever it is given -- until it is told how
  /// tall to be.
  Widget box(String name, {double? width, required double height}) => ConstrainedBox(
        key: Key(name),
        constraints: BoxConstraints(minHeight: height),
        child: SizedBox(width: width),
      );

  testWidgets('the first is as wide as it is, the second the rest beyond the gap',
      (tester) async {
    await pump(
      tester,
      leading: box('a', width: 120, height: 50),
      trailing: box('b', height: 50),
    );

    expect(tester.getRect(key('a')), const Rect.fromLTWH(0, 0, 120, 50));
    expect(tester.getRect(key('b')), const Rect.fromLTWH(136, 0, 464, 50));
  });

  testWidgets('a shorter second is made as tall as the first', (tester) async {
    await pump(
      tester,
      leading: box('a', width: 120, height: 200),
      trailing: box('b', height: 80),
    );

    expect(tester.getSize(key('a')).height, 200);
    expect(tester.getSize(key('b')).height, 200);
    expect(tester.getSize(find.byType(SideBySide)), const Size(600, 200));
  });

  testWidgets('and a shorter first as tall as the second', (tester) async {
    await pump(
      tester,
      leading: box('a', width: 120, height: 80),
      trailing: box('b', height: 260),
    );

    expect(tester.getSize(key('a')), const Size(120, 260));
    expect(tester.getSize(key('b')).height, 260);
  });

  testWidgets('works around what cannot say how tall it would be: a LayoutBuilder',
      (tester) async {
    // What IntrinsicHeight cannot do, and the reason this exists.
    await pump(
      tester,
      leading: box('a', width: 120, height: 80),
      trailing: LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          key: const Key('b'),
          height: constraints.maxWidth / 4,
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    // 464 wide, so 116 tall -- and the first follows it.
    expect(tester.getSize(key('b')).height, 116);
    expect(tester.getSize(key('a')).height, 116);
  });

  testWidgets('what is in either can be pressed', (tester) async {
    final pressed = <String>[];
    await pump(
      tester,
      leading: TextButton(onPressed: () => pressed.add('a'), child: const Text('a')),
      trailing: Center(
        child: TextButton(onPressed: () => pressed.add('b'), child: const Text('b')),
      ),
    );

    await tester.tap(find.text('a'));
    await tester.tap(find.text('b'));
    expect(pressed, ['a', 'b']);
  });

  testWidgets('when what is in one grows later, both are made as tall again',
      (tester) async {
    // A child at a fixed size is laid out on its own when something in it
    // changes, and the pair would never hear of it: the grown one spills out of
    // the old height, and the other stays short.
    var tall = 80.0;
    late StateSetter grow;
    await pump(
      tester,
      leading: box('a', width: 120, height: 120),
      trailing: StatefulBuilder(
        builder: (context, setState) {
          grow = setState;
          return Column(
            children: [SizedBox(key: const Key('b'), height: tall)],
          );
        },
      ),
    );
    expect(tester.getSize(key('a')).height, 120);

    grow(() => tall = 300);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.getSize(key('a')).height, 300);
    expect(tester.getSize(find.byType(SideBySide)).height, 300);
  });

  testWidgets('the gap can change', (tester) async {
    await pump(tester, leading: box('a', width: 100, height: 10), trailing: box('b', height: 10));
    await pump(tester, leading: box('a', width: 100, height: 10), trailing: box('b', height: 10), gap: 40);

    expect(tester.getRect(key('b')).left, 140);
  });
}
