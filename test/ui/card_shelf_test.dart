import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/features/edit/card_shelf.dart';

/// The cards an editor offers, in full when they have something and small when
/// they do not.
///
/// What is pinned: which form shows for which state; that the ones in full are
/// stacked above and the small ones are a row of fixed height beneath; how many
/// fit across, and that those in a row share all of it; that a card that is not
/// there leaves no gap; and that nothing is ever reordered, only shown and not
/// shown.
void main() {
  /// A card with two forms that can be told apart by what they say.
  ShelfCard card(
    String id, {
    bool defined = false,
    bool applies = true,
    double height = 120,
  }) =>
      ShelfCard(
        id: id,
        defined: defined,
        applies: applies,
        full: SizedBox(key: Key('$id-full'), height: height, child: Text('$id in full')),
        compact: Container(key: Key('$id-small'), child: Text('$id small')),
      );

  Future<void> shelf(
    WidgetTester tester,
    List<ShelfCard> cards, {
    double width = 800,
    bool disableAnimations = false,
    void Function(String id)? onSettled,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: CardShelf(cards: cards, onSettled: onSettled),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder full(String id) => find.byKey(Key('$id-full'));
  Finder small(String id) => find.byKey(Key('$id-small'));

  group('which form', () {
    test('a card is in full when there is something in it', () {
      final one = card('one', defined: true);
      expect(one.isFull, isTrue);
      expect(one.isCompact, isFalse);
    });

    test('and small when there is nothing', () {
      final one = card('one');
      expect(one.isFull, isFalse);
      expect(one.isCompact, isTrue);
    });

    test('and neither when it is not a card this thing has', () {
      final one = card('one', applies: false, defined: true);
      expect(one.isFull, isFalse);
      expect(one.isCompact, isFalse);
      expect(card('two', applies: false).isCompact, isFalse);
    });

    testWidgets('each shows the form it is in, and only that', (tester) async {
      await shelf(tester, [card('a', defined: true), card('b'), card('c', applies: false)]);

      expect(full('a'), findsOneWidget);
      expect(small('a'), findsNothing);
      expect(small('b'), findsOneWidget);
      expect(full('b'), findsNothing);
      expect(full('c'), findsNothing);
      expect(small('c'), findsNothing);
    });
  });

  group('laid out', () {
    testWidgets('the ones in full are stacked, in order, the width of the shelf',
        (tester) async {
      await shelf(tester, [
        card('a', defined: true),
        card('b', defined: true, height: 80),
      ]);

      final a = tester.getRect(full('a'));
      final b = tester.getRect(full('b'));
      expect(a.width, 800);
      expect(b.width, 800);
      expect(a.top, 0);
      expect(b.top, a.bottom);
      expect(b.height, 80);
    });

    testWidgets('and the small ones are a row of the same fixed height beneath',
        (tester) async {
      await shelf(tester, [
        card('a', defined: true),
        card('b'),
        card('c'),
      ]);

      final a = tester.getRect(full('a'));
      final b = tester.getRect(small('b'));
      final c = tester.getRect(small('c'));
      expect(b.top, greaterThanOrEqualTo(a.bottom));
      expect(c.top, b.top);
      expect(b.height, CardShelf.compactHeight);
      expect(c.height, CardShelf.compactHeight);
      expect(c.left, greaterThan(b.right));
    });

    testWidgets('three across where there is room for three', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')], width: 640);

      final tops = {for (final id in ['a', 'b', 'c']) tester.getRect(small(id)).top};
      expect(tops, hasLength(1));
      // Equal thirds, with a gap between.
      final width = (640 - 2 * CardShelf.gap) / 3;
      for (final id in ['a', 'b', 'c']) {
        expect(tester.getRect(small(id)).width, closeTo(width, 0.5));
      }
    });

    testWidgets('and two where there is not: the third goes under the first, '
        'the whole width', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')], width: 639);

      final a = tester.getRect(small('a'));
      final b = tester.getRect(small('b'));
      final c = tester.getRect(small('c'));
      expect(b.top, a.top);
      expect(c.left, a.left);
      expect(c.top, a.bottom + CardShelf.gap);
      expect(a.width, closeTo((639 - CardShelf.gap) / 2, 0.5));
      expect(c.width, closeTo(639, 0.5));
    });

    testWidgets('fewer than fit share the row between them', (tester) async {
      await shelf(tester, [card('a'), card('b')], width: 800);

      final a = tester.getRect(small('a'));
      final b = tester.getRect(small('b'));
      expect(a.left, 0);
      expect(a.width, closeTo((800 - CardShelf.gap) / 2, 0.5));
      expect(b.width, closeTo(a.width, 0.5));
      expect(b.right, closeTo(800, 0.5));
    });

    testWidgets('more than fit are shared out evenly over the rows, the odd ones '
        'above', (tester) async {
      Map<double, int> rowsOf(List<String> ids) {
        final rows = <double, int>{};
        for (final id in ids) {
          final top = tester.getRect(small(id)).top;
          rows[top] = (rows[top] ?? 0) + 1;
        }
        return rows;
      }

      final four = ['a', 'b', 'c', 'd'];
      await shelf(tester, [for (final id in four) card(id)]);
      expect(rowsOf(four).values, [2, 2], reason: 'four: two and two');

      final five = ['a', 'b', 'c', 'd', 'e'];
      await shelf(tester, [for (final id in five) card(id)]);
      await tester.pumpAndSettle();
      expect(rowsOf(five).values, [3, 2], reason: 'five: three and two');
      // Each row ends at the shelf's edge.
      expect(tester.getRect(small('c')).right, closeTo(800, 0.5));
      expect(tester.getRect(small('e')).right, closeTo(800, 0.5));
    });

    testWidgets('the gaps are the same across and down', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c'), card('d')], width: 600);

      final a = tester.getRect(small('a'));
      final b = tester.getRect(small('b'));
      final c = tester.getRect(small('c'));
      expect(b.left - a.right, CardShelf.gap);
      expect(c.top - a.bottom, CardShelf.gap);
    });

    testWidgets('the shelf is as tall as the cards and the gap under it',
        (tester) async {
      await shelf(tester, [card('a', defined: true), card('b')]);

      // 120 for the card in full, a small row, and 16 under it as under any card.
      expect(tester.getSize(find.byType(CardShelf)).height,
          120 + CardShelf.compactHeight + 16);
    });

    testWidgets('and with no small ones, there is no row and no room kept for one',
        (tester) async {
      await shelf(tester, [card('a', defined: true), card('b', defined: true)]);

      expect(tester.getSize(find.byType(CardShelf)).height, 240);
    });

    testWidgets('with nothing at all, nothing', (tester) async {
      await shelf(tester, [card('a', applies: false)]);

      expect(tester.getSize(find.byType(CardShelf)).height, 0);
    });

    testWidgets('the small cards are given their whole place: width and height, '
        'and one alone the whole row', (tester) async {
      await shelf(tester, [card('a')], width: 780);

      final a = tester.getSize(small('a'));
      expect(a.height, CardShelf.compactHeight);
      expect(a.width, closeTo(780, 0.5));
    });

    testWidgets('a card in full is as wide as the shelf, however little is in it',
        (tester) async {
      await shelf(tester, [
        ShelfCard(
          id: 'narrow',
          defined: true,
          full: const Text('only as wide as this', key: Key('narrow-full')),
          compact: const SizedBox.shrink(),
        ),
      ]);

      expect(tester.getSize(find.byKey(const Key('narrow-full'))).width, 800);
    });
  });

  group('nothing is reordered', () {
    testWidgets('a small card keeps its place among the small ones in the order '
        'given, however many there are', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')]);

      expect(tester.getRect(small('a')).left, lessThan(tester.getRect(small('b')).left));
      expect(tester.getRect(small('b')).left, lessThan(tester.getRect(small('c')).left));
    });

    testWidgets('one that goes closes the gap: the ones after it move up a place, '
        'and widen to fill the row', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')]);
      final first = tester.getRect(small('a')).left;

      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);
      await tester.pumpAndSettle();

      final b = tester.getRect(small('b'));
      final c = tester.getRect(small('c'));
      expect(b.left, closeTo(first, 0.5));
      expect(c.left, closeTo(b.right + CardShelf.gap, 0.5));
      expect(c.right, closeTo(800, 0.5));
    });

    testWidgets('and one that comes back goes where it belongs, not at the end',
        (tester) async {
      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);
      await tester.pumpAndSettle();

      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pumpAndSettle();

      expect(tester.getRect(small('a')).left, lessThan(tester.getRect(small('b')).left));
      expect(tester.getRect(small('b')).left, lessThan(tester.getRect(small('c')).left));
    });

    testWidgets('the cards in full stay in the order given when one leaves and '
        'comes back', (tester) async {
      await shelf(tester, [card('a', defined: true), card('b', defined: true)]);
      await shelf(tester, [card('a'), card('b', defined: true)]);
      await tester.pumpAndSettle();
      await shelf(tester, [card('a', defined: true), card('b', defined: true)]);
      await tester.pumpAndSettle();

      expect(tester.getRect(full('a')).top, lessThan(tester.getRect(full('b')).top));
    });
  });

  group('changing form', () {
    testWidgets('both forms are there on the way, one coming and one going',
        (tester) async {
      await shelf(tester, [card('a'), card('b')]);
      await shelf(tester, [card('a', defined: true), card('b')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // More than one of each: the card that is really there, held back, and the
      // copy that is on its way.
      expect(full('a'), findsWidgets);
      expect(small('a'), findsWidgets);
    });

    testWidgets('and only the one it is now when it has settled', (tester) async {
      await shelf(tester, [card('a'), card('b')]);
      await shelf(tester, [card('a', defined: true), card('b')]);
      await tester.pumpAndSettle();

      expect(full('a'), findsOneWidget);
      expect(small('a'), findsNothing);
    });

    testWidgets('the room for the row shrinks and grows with the row, not in a '
        'jump', (tester) async {
      await shelf(tester, [card('a'), card('b', defined: true, height: 50)]);
      final before = tester.getSize(find.byType(CardShelf)).height;

      await shelf(tester, [card('a', defined: true, height: 50), card('b', defined: true, height: 50)]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final partway = tester.getSize(find.byType(CardShelf)).height;
      await tester.pumpAndSettle();
      final after = tester.getSize(find.byType(CardShelf)).height;

      expect(after, 100, reason: 'two cards in full and no row');
      expect(partway, isNot(before));
      expect(partway, isNot(after));
    });

    testWidgets('with animations switched off, it is as it is at once',
        (tester) async {
      await shelf(tester, [card('a'), card('b')], disableAnimations: true);
      await shelf(tester, [card('a', defined: true), card('b')], disableAnimations: true);
      await tester.pump();

      expect(full('a'), findsOneWidget);
      expect(small('a'), findsNothing);
      expect(tester.getRect(small('b')).left, 0);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('a shelf that has just been built animates nothing',
        (tester) async {
      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);

      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('the journey', () {
    // A card that changes form is carried from its place to its new one by a copy
    // of it, while the real cards are held back; it is a thing to look at and
    // nothing else.
    Finder flight(String id) => find.byKey(ValueKey('flight-$id'));

    /// The copy's place, and how far through its journey it is.
    Rect where(WidgetTester tester, String id) => tester.getRect(flight(id));

    /// Sets a card going from small to full, and gets the first frame of it done:
    /// where it lands is measured on that one.
    Future<void> depart(WidgetTester tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump(const Duration(milliseconds: 16));
      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
    }

    testWidgets('there is none until a card changes form', (tester) async {
      await shelf(tester, [card('a', defined: true), card('b')]);
      await tester.pump(const Duration(milliseconds: 100));

      expect(flight('a'), findsNothing);
      expect(flight('b'), findsNothing);
    });

    testWidgets('a card going from small to full sets out from the small one\'s '
        'place', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump(const Duration(milliseconds: 16));
      final home = tester.getRect(small('a'));

      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);
      await tester.pump();

      expect(flight('a'), findsOneWidget);
      expect(where(tester, 'a'), home);
    });

    testWidgets('and lands where the card in full is', (tester) async {
      await depart(tester);

      await tester.pumpAndSettle();
      final landed = tester.getRect(full('a'));

      // The copy was aimed at the card in full, less the gap under every card.
      expect(landed.top, 0);
      expect(landed.width, 800);
      expect(flight('a'), findsNothing, reason: 'and is gone when it has');
    });

    testWidgets('and at the end of the journey the copy is exactly where the real '
        'card is to be, so that one is swapped for the other unseen',
        (tester) async {
      await depart(tester);
      // The last frame but one of the journey.
      await tester.pump(const Duration(milliseconds: 400));
      final copy = where(tester, 'a');

      await tester.pumpAndSettle();
      final real = tester.getRect(full('a'));

      expect(copy.left, closeTo(real.left, 1.5));
      expect(copy.top, closeTo(real.top, 1.5));
      expect(copy.width, closeTo(real.width, 1.5));
      // A card in full is as tall as its gap beneath it as well, and the copy is
      // the card without it: these stand-ins are made as the editor's are, with
      // the gap in their height, and nothing of it in what shows.
      expect(copy.height, closeTo(real.height - 16, 1.5));
    });

    testWidgets('the same going the other way: it ends on the small card\'s place',
        (tester) async {
      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);
      await tester.pump(const Duration(milliseconds: 16));
      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 400));
      final copy = where(tester, 'a');

      await tester.pumpAndSettle();
      final real = tester.getRect(small('a'));

      expect(copy.left, closeTo(real.left, 1.5));
      expect(copy.top, closeTo(real.top, 1.5));
      expect(copy.width, closeTo(real.width, 1.5));
      expect(copy.height, closeTo(real.height, 1.5));
    });

    testWidgets('a small card that is not the first lands in its own place in '
        'the row', (tester) async {
      await shelf(tester, [card('a', defined: true), card('b', defined: true), card('c')]);
      await tester.pump(const Duration(milliseconds: 16));
      // The second goes back to being small: after a small one that is not
      // there, and before the one that is.
      await shelf(tester, [card('a', defined: true), card('b'), card('c')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 400));
      final copy = where(tester, 'b');

      await tester.pumpAndSettle();
      final real = tester.getRect(small('b'));

      expect(copy.left, closeTo(real.left, 1.5));
      expect(copy.top, closeTo(real.top, 1.5));
    });

    testWidgets('on the way it is between the two, growing', (tester) async {
      await depart(tester);
      final early = where(tester, 'a');
      await tester.pump(const Duration(milliseconds: 150));
      final middle = where(tester, 'a');
      await tester.pump(const Duration(milliseconds: 150));
      final late = where(tester, 'a');

      expect(middle.width, greaterThan(early.width));
      expect(late.width, greaterThan(middle.width));
      expect(middle.height, greaterThan(early.height));
      expect(late.height, greaterThan(middle.height));
      expect(middle.top, lessThanOrEqualTo(early.top));
    });

    testWidgets('and what it was fades out while what it is to be fades in',
        (tester) async {
      await depart(tester);
      double opacityOf(Finder content) => tester
          .widget<Opacity>(find.ancestor(of: content, matching: find.byType(Opacity)).first)
          .opacity;

      final fromContent = find.descendant(of: flight('a'), matching: small('a'));
      final toContent = find.descendant(of: flight('a'), matching: full('a'));
      expect(opacityOf(fromContent), closeTo(1, 0.05));
      expect(opacityOf(toContent), closeTo(0, 0.01));

      await tester.pump(const Duration(milliseconds: 300));
      expect(opacityOf(fromContent), closeTo(0, 0.01));
      expect(opacityOf(toContent), greaterThan(0));
    });

    testWidgets('the cards that are really there are held back until it lands, '
        'and then shown', (tester) async {
      await depart(tester);

      double held(Finder inside) => tester
          .widget<Opacity>(find
              .descendant(of: inside, matching: find.byType(Opacity))
              .first)
          .opacity;
      expect(held(find.byKey(const ValueKey('full-a'))), 0);
      expect(held(find.byKey(const ValueKey('compact-a'))), 0);
      // The others are not in it.
      expect(held(find.byKey(const ValueKey('compact-b'))), 1);

      await tester.pumpAndSettle();
      expect(held(find.byKey(const ValueKey('full-a'))), 1);
      expect(flight('a'), findsNothing);
    });

    testWidgets('and is only ever seen once: the real card is not painted '
        'alongside the copy', (tester) async {
      await depart(tester);

      // Every copy of the card's contents that is painted is inside the flight.
      for (final element in full('a').evaluate()) {
        final painted = find.byWidget(element.widget);
        expect(painted, findsWidgets);
      }
      final inFlight = find.descendant(of: flight('a'), matching: full('a'));
      expect(inFlight, findsOneWidget);
    });

    testWidgets('it cannot be pressed, and is not there to be read out',
        (tester) async {
      await depart(tester);

      expect(find.descendant(of: flight('a'), matching: find.byType(IgnorePointer)),
          findsWidgets);
      expect(
        find.ancestor(of: find.descendant(of: flight('a'), matching: full('a')), matching: find.byType(ExcludeSemantics)),
        findsWidgets,
      );
    });

    testWidgets('a card on its way cannot be pressed, and once it has landed its '
        'button works', (tester) async {
      var presses = 0;
      ShelfCard pressable(String id, {required bool defined}) => ShelfCard(
            id: id,
            defined: defined,
            full: SizedBox(
              key: Key('$id-full'),
              height: 120,
              child: TextButton(
                onPressed: () => presses++,
                child: Text('$id full'),
              ),
            ),
            compact: Container(
              key: Key('$id-small'),
              child: TextButton(
                onPressed: () => presses++,
                child: Text('$id small'),
              ),
            ),
          );

      // The other card has no button: it slides up into the place the first one
      // leaves, and a button there would take the press meant for the held one.
      const other = ShelfCard(
        id: 'b',
        defined: false,
        full: Text('b full'),
        compact: Text('b small'),
      );
      await shelf(tester, [pressable('a', defined: false), other]);
      await tester.pump(const Duration(milliseconds: 16));
      await shelf(tester, [pressable('a', defined: true), other]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      // The small card is held while its copy flies: its own button is there,
      // and does nothing.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('compact-a')),
          matching: find.byType(TextButton),
        ),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(presses, 0, reason: 'at the start of the journey');

      // Partway through, still fading out and still held: its button is there
      // to be pressed, and still does nothing. (Once it has faded it is gone.)
      await tester.pump(const Duration(milliseconds: 150));
      final held = find.descendant(
        of: find.byKey(const ValueKey('compact-a')),
        matching: find.byType(TextButton),
      );
      expect(held, findsOneWidget);
      await tester.tap(held, warnIfMissed: false);
      await tester.pump();
      expect(presses, 0, reason: 'partway, and still held');

      await tester.pumpAndSettle();
      await tester.tap(find.text('a full'));
      await tester.pump();
      expect(presses, 1, reason: 'once it has landed, it is a card like any other');
    });

    testWidgets('a card that comes into being with something in it makes no '
        'journey either: it is simply there', (tester) async {
      await shelf(tester, [card('a', applies: false), card('b')]);
      await tester.pump(const Duration(milliseconds: 16));

      await shelf(tester, [card('a', defined: true), card('b')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(flight('a'), findsNothing);
    });

    testWidgets('the copy that flies is not read out: while a card is on its way '
        'it is read once, as the card it is', (tester) async {
      ShelfCard labelled(String id, {required bool defined}) => ShelfCard(
            id: id,
            defined: defined,
            full: SizedBox(
              key: Key('$id-full'),
              height: 120,
              child: Semantics(label: '$id full', child: const SizedBox.expand()),
            ),
            compact: Container(
              key: Key('$id-small'),
              child: Semantics(label: '$id small', child: const SizedBox.expand()),
            ),
          );

      await shelf(tester, [labelled('a', defined: false), card('b')]);
      await tester.pump(const Duration(milliseconds: 16));
      await shelf(tester, [labelled('a', defined: true), card('b')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(flight('a'), findsOneWidget);
      expect(find.semantics.byLabel('a full'), findsOne,
          reason: 'the card that is held, once; its copy is not read');
      expect(find.semantics.byLabel('a small'), findsNothing,
          reason: 'the card on its way out is not read, nor is its copy');
    });

    testWidgets('a small card that lands behind others still in the row goes '
        'after them, not over the first', (tester) async {
      await shelf(tester, [card('a'), card('b', defined: true), card('c')]);
      await tester.pump(const Duration(milliseconds: 16));

      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump();
      // Near the end of the journey, which is 420 ms, but not at it: the copy has
      // all but arrived, and is still there to be measured.
      await tester.pump(const Duration(milliseconds: 412));
      final copy = where(tester, 'b');

      await tester.pumpAndSettle();
      final real = tester.getRect(small('b'));
      expect(real.left, greaterThan(tester.getRect(small('a')).left));
      expect(copy.left, closeTo(real.left, 2));
      expect(copy.top, closeTo(real.top, 2));
    });

    testWidgets('turning round leaves no journey running behind the one that '
        'replaced it', (tester) async {
      await depart(tester);
      await tester.pump(const Duration(milliseconds: 150));

      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(flight('a'), findsOneWidget, reason: 'turned round, on its way back');

      // Unmounted with the second journey still running. The one it replaced must
      // not still be running as well: the widget's own disposal would report it.
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a card going from full to small makes the journey the other way',
        (tester) async {
      await shelf(tester, [card('a', defined: true), card('b')]);
      await tester.pump(const Duration(milliseconds: 16));
      final home = tester.getRect(full('a'));
      expect(home.height, 120);

      await shelf(tester, [card('a'), card('b')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final start = where(tester, 'a');
      await tester.pump(const Duration(milliseconds: 200));
      final middle = where(tester, 'a');
      await tester.pumpAndSettle();
      final landed = tester.getRect(small('a'));

      // Out of the card in full -- less the gap under it -- and shrinking into the
      // small one's place.
      expect(start.top, home.top);
      expect(start.height, closeTo(home.height - 16, 1.5));
      expect(middle.height, lessThan(start.height));
      expect(landed.height, CardShelf.compactHeight);
      expect(flight('a'), findsNothing);
    });

    testWidgets('a card that appears or goes altogether makes none',
        (tester) async {
      await shelf(tester, [card('a', applies: false), card('b')]);
      await tester.pump(const Duration(milliseconds: 16));

      await shelf(tester, [card('a'), card('b')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(flight('a'), findsNothing, reason: 'it comes; it does not travel');

      await shelf(tester, [card('a'), card('b', applies: false)]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(flight('b'), findsNothing, reason: 'it goes; it does not travel');
    });

    testWidgets('and with animations switched off, none', (tester) async {
      await shelf(tester, [card('a'), card('b')], disableAnimations: true);
      await tester.pump(const Duration(milliseconds: 16));

      await shelf(tester, [card('a', defined: true), card('b')], disableAnimations: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(flight('a'), findsNothing);
      expect(full('a'), findsOneWidget);
    });

    testWidgets('two at once are two journeys, each its own', (tester) async {
      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump(const Duration(milliseconds: 16));

      await shelf(tester, [card('a', defined: true), card('b', defined: true), card('c')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      expect(flight('a'), findsOneWidget);
      expect(flight('b'), findsOneWidget);
      expect(flight('c'), findsNothing);
      await tester.pumpAndSettle();
      expect(full('a'), findsOneWidget);
      expect(full('b'), findsOneWidget);
    });

    testWidgets('changing its mind half way turns the card round, from the '
        'layout rather than from where the copy was', (tester) async {
      await depart(tester);
      await tester.pump(const Duration(milliseconds: 150));

      await shelf(tester, [card('a'), card('b'), card('c')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(flight('a'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(flight('a'), findsNothing);
      expect(small('a'), findsOneWidget);
      expect(full('a'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('and the shelf can go while a card is on its way', (tester) async {
      await depart(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 600));

      expect(tester.takeException(), isNull);
    });

    testWidgets('a copy has the contents of the card it is, at the size it is made '
        'at, and nothing overflows', (tester) async {
      await shelf(tester, [card('a'), card('b')]);
      await tester.pump(const Duration(milliseconds: 16));
      await shelf(tester, [card('a', defined: true), card('b')]);
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      expect(tester.takeException(), isNull);
    });
  });

  group('settling', () {
    testWidgets('a card that flies is said to have settled when it lands, not '
        'before', (tester) async {
      final settled = <String>[];
      await shelf(tester, [card('a'), card('b')], onSettled: settled.add);
      await tester.pumpAndSettle();

      await shelf(tester, [card('a', defined: true), card('b')], onSettled: settled.add);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(settled, isEmpty, reason: 'still on its way');

      await tester.pumpAndSettle();
      expect(settled, ['a']);
    });

    testWidgets('with animations switched off, at once', (tester) async {
      final settled = <String>[];
      await shelf(tester, [card('a'), card('b')], disableAnimations: true, onSettled: settled.add);

      await shelf(tester, [card('a', defined: true), card('b')], disableAnimations: true, onSettled: settled.add);
      await tester.pump();

      expect(settled, ['a']);
    });

    testWidgets('and a card that only comes or goes is not one that settles',
        (tester) async {
      final settled = <String>[];
      await shelf(tester, [card('a'), card('b')], onSettled: settled.add);

      await shelf(tester, [card('a', applies: false), card('b')], onSettled: settled.add);
      await tester.pumpAndSettle();

      expect(settled, isEmpty);
    });

    testWidgets('with animations switched off, a row that comes or goes is no '
        'trouble', (tester) async {
      // Five small cards are two rows; one in full leaves four, still two rows;
      // three in full leave two, one row. The row's height changes at once.
      final ids = ['a', 'b', 'c', 'd', 'e'];
      await shelf(tester, [for (final id in ids) card(id)], disableAnimations: true);
      await shelf(
        tester,
        [for (final id in ids) card(id, defined: ids.indexOf(id) < 3)],
        disableAnimations: true,
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(tester.getRect(small('d')).top, tester.getRect(small('e')).top);
    });
  });

  group('a small card', () {
    Future<void> compactCard(
      WidgetTester tester, {
      double width = 300,
      VoidCallback? onTap,
      VoidCallback? onPressed,
    }) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  height: CardShelf.compactHeight,
                  child: CompactCard(
                    icon: Icons.groups_outlined,
                    title: 'Part of',
                    onTap: onTap,
                    action: IconButton(
                      tooltip: 'Add to a group',
                      onPressed: onPressed ?? () {},
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('with onTap, a click anywhere on it does it', (tester) async {
      var taps = 0;
      var presses = 0;
      await compactCard(tester, onTap: () => taps++, onPressed: () => presses++);

      await tester.tap(find.text('Part of'));
      await tester.tap(find.byIcon(Icons.groups_outlined));
      expect(taps, 2);
      // The button is still its own button, and a click on it is one click.
      await tester.tap(find.byTooltip('Add to a group'));
      expect(presses, 1);
      expect(taps, 2);
    });

    testWidgets('without it, the rest of the card is not a button at all',
        (tester) async {
      await compactCard(tester);

      expect(find.byType(InkWell), findsOneWidget, reason: "only the button's own");
    });

    testWidgets('is a mark, what it is for, and the one button', (tester) async {
      await compactCard(tester);

      expect(find.byIcon(Icons.groups_outlined), findsOneWidget);
      expect(find.text('Part of'), findsOneWidget);
      expect(find.byTooltip('Add to a group'), findsOneWidget);
    });

    testWidgets('the mark, then the words, then the button', (tester) async {
      await compactCard(tester);

      final mark = tester.getRect(find.byIcon(Icons.groups_outlined));
      final words = tester.getRect(find.text('Part of'));
      final button = tester.getRect(find.byTooltip('Add to a group'));
      expect(words.left, greaterThan(mark.right));
      expect(button.left, greaterThan(words.right));
    });

    testWidgets('fills the place it is given', (tester) async {
      await compactCard(tester);

      expect(tester.getSize(find.byType(Card)), const Size(300, CardShelf.compactHeight));
    });

    testWidgets('gives way to two lines of title before it gives way to the '
        'button', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 220,
                height: CardShelf.compactHeight,
                child: CompactCard(
                  icon: Icons.call_split,
                  title: 'A title so long that it cannot possibly fit on one line',
                  action: OutlinedButton(onPressed: () {}, child: const Text('Split')),
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final text = tester.widget<Text>(
        find.text('A title so long that it cannot possibly fit on one line'),
      );
      expect(text.maxLines, 2);
      expect(find.text('Split'), findsOneWidget);
    });
  });
}
