import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/widgets/reveal.dart';

/// A thing that grows in when it is wanted and shrinks away when it is not.
///
/// What matters, in order: it is there at once when the page opens (only a
/// *change* is animated); what leaves goes on showing what it showed, not what it
/// has become; once gone it is gone from the tree rather than parked at no size;
/// and while it is on its way it cannot be reached.
void main() {
  const child = SizedBox(key: Key('thing'), width: 200, height: 100);

  Widget host({
    required bool show,
    Axis? axis = Axis.vertical,
    Widget content = child,
    bool disableAnimations = false,
    bool hidden = false,
    Duration duration = const Duration(milliseconds: 200),
  }) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Reveal(
                  show: show,
                  axis: axis,
                  duration: duration,
                  hidden: hidden,
                  child: content,
                ),
                const SizedBox(key: Key('after'), height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Size sizeOf(WidgetTester tester) => tester.getSize(find.byKey(const Key('thing')));

  double opacityOf(WidgetTester tester) => tester
      .widget<FadeTransition>(find.descendant(
        of: find.byType(Reveal),
        matching: find.byType(FadeTransition),
      ))
      .opacity
      .value;

  group('the first time', () {
    testWidgets('it is there, as it is, when it is wanted', (tester) async {
      await tester.pumpWidget(host(show: true));

      expect(sizeOf(tester), const Size(200, 100));
      expect(opacityOf(tester), 1);
      expect(tester.hasRunningAnimations, isFalse,
          reason: 'a card on a page that has just opened does not grow in');
    });

    testWidgets('it is not there when it is not wanted, and takes no room',
        (tester) async {
      await tester.pumpWidget(host(show: false));

      expect(find.byKey(const Key('thing')), findsNothing);
      expect(tester.getSize(find.byType(Reveal)), Size.zero);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('coming', () {
    testWidgets('grows from nothing to its size, and fades in', (tester) async {
      await tester.pumpWidget(host(show: false));
      await tester.pumpWidget(host(show: true));

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final partway = tester.getSize(find.byType(Reveal)).height;
      final partlyThere = opacityOf(tester);
      expect(partway, greaterThan(0));
      expect(partway, lessThan(100));
      expect(partlyThere, greaterThan(0));
      expect(partlyThere, lessThan(1));

      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Reveal)).height, 100);
      expect(opacityOf(tester), 1);
    });

    testWidgets('grows the way it was told to: across, for a row',
        (tester) async {
      await tester.pumpWidget(host(show: false, axis: Axis.horizontal));
      await tester.pumpWidget(host(show: true, axis: Axis.horizontal));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final size = tester.getSize(find.byType(Reveal));
      expect(size.width, greaterThan(0));
      expect(size.width, lessThan(200));
      expect(size.height, 100, reason: 'only along the one it was told');
    });

    testWidgets('grows from where it will be: the top, not the middle',
        (tester) async {
      await tester.pumpWidget(host(show: false));
      await tester.pumpWidget(host(show: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(tester.getTopLeft(find.byKey(const Key('thing'))).dy,
          tester.getTopLeft(find.byType(Reveal)).dy);
    });

    testWidgets('only fades when it has no axis, and takes the room it has',
        (tester) async {
      await tester.pumpWidget(host(show: false, axis: null));
      await tester.pumpWidget(host(show: true, axis: null));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.getSize(find.byType(Reveal)), const Size(200, 100));
      expect(opacityOf(tester), inExclusiveRange(0, 1));
    });
  });

  group('going', () {
    testWidgets('shrinks away and fades, then is gone from the tree',
        (tester) async {
      await tester.pumpWidget(host(show: true));
      await tester.pumpWidget(host(show: false));

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('thing')), findsOneWidget,
          reason: 'still on its way out');
      expect(tester.getSize(find.byType(Reveal)).height, inExclusiveRange(0, 100));

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('thing')), findsNothing,
          reason: 'let go of, not parked at no size');
      expect(tester.getSize(find.byType(Reveal)), Size.zero);
    });

    testWidgets('keeps showing what it showed, not what it has become',
        (tester) async {
      await tester.pumpWidget(host(show: true, content: const Text('three things')));
      // Emptied: the same slot, told to go, with what it is now.
      await tester.pumpWidget(host(show: false, content: const Text('nothing')));
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.text('three things'), findsOneWidget);
      expect(find.text('nothing'), findsNothing);
    });

    testWidgets('and lets that go when it is gone, so it comes back as what it '
        'is then', (tester) async {
      await tester.pumpWidget(host(show: true, content: const Text('before')));
      await tester.pumpWidget(host(show: false, content: const Text('after')));
      await tester.pumpAndSettle();

      await tester.pumpWidget(host(show: true, content: const Text('later')));
      await tester.pumpAndSettle();

      expect(find.text('later'), findsOneWidget);
      expect(find.text('before'), findsNothing);
    });

    testWidgets('cannot be pressed on its way out', (tester) async {
      var pressed = 0;
      Widget button(bool show) => host(
            show: show,
            content: SizedBox(
              width: 200,
              height: 100,
              child: TextButton(
                onPressed: () => pressed++,
                child: const Text('press'),
              ),
            ),
          );
      await tester.pumpWidget(button(true));
      await tester.pumpWidget(button(false));
      await tester.pump(const Duration(milliseconds: 40));

      await tester.tap(find.text('press'), warnIfMissed: false);
      expect(pressed, 0);
    });

    testWidgets('and is not read out either', (tester) async {
      Widget labelled(bool show) => host(
            show: show,
            content: SizedBox(
              width: 200,
              height: 100,
              child: Semantics(label: 'on the way out', child: const SizedBox.expand()),
            ),
          );
      await tester.pumpWidget(labelled(true));
      expect(find.semantics.byLabel('on the way out'), findsOne);

      await tester.pumpWidget(labelled(false));
      await tester.pump(const Duration(milliseconds: 40));

      expect(find.semantics.byLabel('on the way out'), findsNothing);
    });
  });

  group('changing its mind', () {
    testWidgets('wanted again on the way out, it turns round from where it is',
        (tester) async {
      await tester.pumpWidget(host(show: true));
      await tester.pumpWidget(host(show: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final shrunk = tester.getSize(find.byType(Reveal)).height;
      expect(shrunk, lessThan(100));

      await tester.pumpWidget(host(show: true));
      await tester.pump(const Duration(milliseconds: 20));
      // Not back to nothing and up from there: on from where it was.
      expect(tester.getSize(find.byType(Reveal)).height, greaterThan(shrunk - 1));

      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(Reveal)).height, 100);
    });
  });

  group('held for a journey', () {
    // A card held while its copy flies: it is still there, and still in the
    // tree, but it is not something to press or to tab to. Only a card on its
    // way out is also taken out of what is read aloud.
    testWidgets('cannot be pressed while held, and can once it is not',
        (tester) async {
      var presses = 0;
      Widget button({required bool held}) => host(
            show: true,
            hidden: held,
            content: SizedBox(
              width: 200,
              height: 100,
              child: TextButton(
                onPressed: () => presses++,
                child: const Text('press'),
              ),
            ),
          );

      await tester.pumpWidget(button(held: true));
      await tester.tap(find.text('press'), warnIfMissed: false);
      await tester.pump();
      expect(presses, 0);

      await tester.pumpWidget(button(held: false));
      await tester.tap(find.text('press'));
      await tester.pump();
      expect(presses, 1, reason: 'the same button, once it is let go');
    });

    testWidgets('cannot be given the focus while held', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      Widget focusable({required bool held}) => host(
            show: true,
            hidden: held,
            content: SizedBox(
              width: 200,
              height: 100,
              child: Focus(focusNode: node, child: const SizedBox.expand()),
            ),
          );

      await tester.pumpWidget(focusable(held: true));
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isFalse);

      await tester.pumpWidget(focusable(held: false));
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);
    });

    testWidgets('is still there to be read, once, as the card it is',
        (tester) async {
      Widget labelled({required bool held}) => host(
            show: true,
            hidden: held,
            content: SizedBox(
              width: 200,
              height: 100,
              child: Semantics(
                label: 'the card',
                child: const SizedBox.expand(),
              ),
            ),
          );

      await tester.pumpWidget(labelled(held: true));
      expect(find.semantics.byLabel('the card'), findsOne);

      await tester.pumpWidget(labelled(held: false));
      expect(find.semantics.byLabel('the card'), findsOne);
    });
  });

  group('when told not to move things about', () {
    testWidgets('it is there at once', (tester) async {
      await tester.pumpWidget(host(show: false, disableAnimations: true));
      await tester.pumpWidget(host(show: true, disableAnimations: true));

      expect(tester.getSize(find.byType(Reveal)).height, 100);
      expect(opacityOf(tester), 1);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('and gone at once', (tester) async {
      await tester.pumpWidget(host(show: true, disableAnimations: true));
      await tester.pumpWidget(host(show: false, disableAnimations: true));
      await tester.pump();

      expect(find.byKey(const Key('thing')), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
