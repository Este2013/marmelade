import 'package:flutter/material.dart';

import '../../widgets/reveal.dart';

/// One card that an editor offers, in whichever of its two forms suits what it
/// holds.
///
/// A card with something in it is a card in full -- its title, what it lists,
/// the button that adds another. One with nothing in it is not worth a card's
/// worth of page to say so: it is a small card that only offers to add the first.
/// Each form is given ready-made, and the shelf decides which is shown.
class ShelfCard {
  const ShelfCard({
    required this.id,
    required this.defined,
    required this.full,
    required this.compact,
    this.applies = true,
  });

  /// What tells this card from the others as the shelf is rebuilt, so that one
  /// card changing form is one card changing form and not two cards swapping.
  final String id;

  /// Whether this thing has a card at all: a fictional character has somebody
  /// who plays them, and a person does not.
  final bool applies;

  /// Whether there is something in it, which is what makes it a card in full.
  final bool defined;

  final Widget full;
  final Widget compact;

  bool get isFull => applies && defined;
  bool get isCompact => applies && !defined;
}

/// The cards an editor offers, those that have something in them in full, one
/// under another, and those that have not as a row of small ones beneath.
///
/// A card changes form as what it holds does, and the change is a journey: the
/// small card is lifted off its place and flies to where the card in full goes,
/// growing as it does, with its contents changing over on the way -- and a card
/// emptied makes the trip back. The row and the stack are in the order the cards
/// were given, whichever are showing, so nothing is ever reordered: only shown and
/// not shown, and slid along to close the gap.
///
/// What flies is a copy, with nothing to press and nothing to read out, over the
/// cards that are really there; they are held invisible for the length of the
/// journey and appear as it lands, so nothing is ever seen twice. Everything is
/// size, opacity and position, and no transform around anything that can be
/// reached: see [Reveal]. Told not to move things about, it does none of it.
class CardShelf extends StatefulWidget {
  const CardShelf({super.key, required this.cards, this.onSettled});

  final List<ShelfCard> cards;

  /// Called with a card's id once it has changed form and is where it is going,
  /// ready to be used: when its journey lands, or at once when it makes none.
  ///
  /// The moment to put the cursor in a card that was just opened -- not before,
  /// since a card on its way is held out of reach of the keyboard (see [Reveal]).
  final void Function(String id)? onSettled;

  /// How tall a small card is: here, and in any row that sits with them.
  static const compactHeight = 72.0;

  /// The gap between small cards, across and down.
  static const gap = 12.0;

  /// The gap under the shelf, the same as under a card in full.
  static const _bottom = 16.0;

  /// How long the small cards take to close up.
  static const _slide = Duration(milliseconds: 280);

  /// How long a card takes to get from one place to the other: a little longer
  /// than the room it is going to takes to open, so that it arrives to a place
  /// that is ready.
  static const _journey = Duration(milliseconds: 420);

  /// At most this many small cards across: three where there is room for three,
  /// two where there is not -- a card that is mostly a title and a button needs a
  /// width to keep both in.
  static int _most(double width) => width >= 640 ? 3 : 2;

  /// How many small cards are in each row, for [count] of them: as few rows as
  /// fit, with the cards shared out as evenly as they go and the odd ones in the
  /// rows above. Four where three fit are two and two, not three and one.
  static List<int> _rows(double width, int count) {
    if (count <= 0) return const [];
    final most = _most(width);
    final rows = (count + most - 1) ~/ most;
    final each = count ~/ rows;
    final over = count % rows;
    return [for (var row = 0; row < rows; row++) each + (row < over ? 1 : 0)];
  }

  /// Where the small card at [index] of [count] goes, in a shelf [width] wide:
  /// the cards in a row share all of it between them.
  static Rect _cell(double width, int count, int index) {
    final rows = _rows(width, count);
    var row = 0;
    var first = 0;
    while (row < rows.length - 1 && index >= first + rows[row]) {
      first += rows[row];
      row++;
    }
    final across = rows[row];
    final cellWidth = (width - (across - 1) * gap) / across;
    return Rect.fromLTWH(
      (index - first) * (cellWidth + gap),
      row * (compactHeight + gap),
      cellWidth,
      compactHeight,
    );
  }

  @override
  State<CardShelf> createState() => _CardShelfState();
}

class _CardShelfState extends State<CardShelf> with TickerProviderStateMixin {
  /// A box round each card in full, so that how tall it is can be read: how tall
  /// a card is, is what says where everything beneath it goes.
  final _boxes = <String, GlobalKey>{};

  /// How tall each card in full was when last measured, gap and all.
  final _heights = <String, double>{};

  /// How wide the shelf was when it was last laid out.
  var _width = 0.0;

  /// The journeys that are under way, by the card that is making one.
  final _flights = <String, _Flight>{};

  bool get _still => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didUpdateWidget(CardShelf old) {
    super.didUpdateWidget(old);

    for (final now in widget.cards) {
      ShelfCard? was;
      for (final card in old.cards) {
        if (card.id == now.id) was = card;
      }
      // Changing form: it was a card, and is still one, and is the other kind.
      // A card that comes or goes altogether has nowhere to come from or go to.
      if (was == null || !was.applies || !now.applies) continue;
      if (was.defined == now.defined) continue;
      if (_still) {
        // No journey: it is in its new form as soon as this frame is out.
        _settleAfterFrame(now.id);
      } else {
        _depart(old.cards, was, now);
      }
    }
  }

  /// Says [id] has settled, once the frame being built is laid out.
  void _settleAfterFrame(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSettled?.call(id);
    });
  }

  @override
  void dispose() {
    for (final flight in _flights.values) {
      flight.dispose();
    }
    super.dispose();
  }

  /// Sets a card off from where it was, to where the new layout will put it.
  ///
  /// Where it is going is not known until the new layout has been measured, which
  /// is the next frame; until then it stands where it was, as what it was, so
  /// that nothing is missing for a frame.
  void _depart(List<ShelfCard> before, ShelfCard was, ShelfCard now) {
    final from = _placeOf(before, was);
    // Never measured -- nothing was laid out to fly from.
    if (from == null) {
      _flights.remove(now.id)?.dispose();
      _settleAfterFrame(now.id);
      return;
    }

    _flights.remove(now.id)?.dispose();
    final flight = _Flight(
      vsync: this,
      from: from,
      fromFull: was.isFull,
      fromWidget: was.isFull ? was.full : was.compact,
      toWidget: now.isFull ? now.full : now.compact,
    );
    _flights[now.id] = flight;
    flight.controller
      ..addListener(() {
        if (mounted) setState(() {});
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _land(now.id, flight);
      });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Gone, or turned round and replaced by another journey, in the frame.
      if (!mounted || _flights[now.id] != flight) return;
      _measure();
      final to = _placeOf(widget.cards, now);
      if (to == null) {
        _land(now.id, flight);
        return;
      }
      flight.to = to;
      flight.controller.forward();
    });
  }

  /// The journey is over: the real card is shown, where the copy was.
  void _land(String id, _Flight flight) {
    if (_flights[id] != flight) return;
    _flights.remove(id);
    // Not inside its own status callback.
    Future.microtask(flight.dispose);
    if (!mounted) return;
    setState(() {});
    // Held out of reach until now; reachable from the frame this one builds.
    _settleAfterFrame(id);
  }

  /// Reads how tall each card in full is, from where it is.
  void _measure() {
    for (final card in widget.cards) {
      final box = _boxes[card.id]?.currentContext?.findRenderObject();
      if (box is RenderBox && box.hasSize) _heights[card.id] = box.size.height;
    }
  }

  /// Where [card] is in the shelf's own terms, given [cards] as the shelf is
  /// showing them and the heights measured: the card in full that it is, below
  /// those in full above it, without the gap beneath; or the small one, in its
  /// place in the row under all of those in full.
  ///
  /// Null when something it depends on has not been measured.
  Rect? _placeOf(List<ShelfCard> cards, ShelfCard card) {
    if (_width <= 0) return null;

    var top = 0.0;
    for (final other in cards) {
      if (!other.isFull) continue;
      final height = _heights[other.id];
      if (height == null) return null;
      if (card.isFull && other.id == card.id) {
        return Rect.fromLTWH(0, top, _width, height - CardShelf._bottom);
      }
      top += height;
    }
    if (card.isFull) return null;

    var index = 0;
    for (final other in cards) {
      if (other.id == card.id) break;
      if (other.isCompact) index++;
    }
    final count = cards.where((other) => other.isCompact).length;
    return CardShelf._cell(_width, count, index).translate(0, top);
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.cards;
    final compact = [
      for (final card in cards)
        if (card.isCompact) card,
    ];
    // Told not to move things about: the small cards are where they go, at once.
    final slide = _still ? Duration.zero : CardShelf._slide;

    // After the frame, when it is laid out: how tall each card is, for the next
    // time one has to say where another goes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final card in cards)
              Reveal(
                key: ValueKey('full-${card.id}'),
                show: card.isFull,
                hidden: _flights.containsKey(card.id),
                child: SizedBox(
                  key: _boxes.putIfAbsent(card.id, GlobalKey.new),
                  // The width of the shelf, whatever the card is made of:
                  // growing in hands its child loose constraints, and a card that
                  // is only as wide as its contents is not one of a stack.
                  width: double.infinity,
                  child: card.full,
                ),
              ),
            LayoutBuilder(
              builder: (context, box) {
                _width = box.maxWidth;
                final rows = CardShelf._rows(
                  box.maxWidth,
                  compact.length,
                ).length;
                final height = rows == 0
                    ? 0.0
                    : rows * CardShelf.compactHeight +
                          (rows - 1) * CardShelf.gap +
                          CardShelf._bottom;

                // Where each card goes: after the small ones in front of it, in a
                // row shared out among those in it. That is a place for a card
                // that is not showing too -- the one it will have if it comes
                // back, counted in, and the one it had when it left, since the
                // others have moved up and over to fill exactly that.
                var before = 0;
                final slots = <Widget>[];
                for (final card in cards) {
                  final cell = CardShelf._cell(
                    box.maxWidth,
                    compact.length + (card.isCompact ? 0 : 1),
                    before,
                  );
                  slots.add(
                    AnimatedPositioned(
                      key: ValueKey('compact-${card.id}'),
                      duration: slide,
                      curve: Curves.easeOutCubic,
                      left: cell.left,
                      top: cell.top,
                      width: cell.width,
                      height: CardShelf.compactHeight,
                      // Faded, not resized: it has a place of its own, and only
                      // comes and goes in it.
                      child: Reveal(
                        show: card.isCompact,
                        axis: null,
                        hidden: _flights.containsKey(card.id),
                        child: card.compact,
                      ),
                    ),
                  );
                  if (card.isCompact) before++;
                }

                final row = SizedBox(
                  width: box.maxWidth,
                  height: height,
                  child: Stack(children: slots),
                );
                // Not an AnimatedSize of no time at all: one that is told to
                // change size in none finishes inside its own layout and asks to
                // be laid out again, which Flutter does not allow.
                if (_still) return row;
                return AnimatedSize(
                  duration: slide,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: row,
                );
              },
            ),
          ],
        ),
        for (final entry in _flights.entries)
          _ghost(context, entry.key, entry.value),
      ],
    );
  }

  /// The copy that is making a journey: a card's shape, going from the place it
  /// was to the place it is to be, with what it was fading out and what it is to
  /// be fading in as it goes.
  Widget _ghost(BuildContext context, String id, _Flight flight) {
    // Until it is known where it lands it is still where it was.
    final to = flight.to ?? flight.from;
    final t = flight.position.value;
    final rect = Rect.lerp(flight.from, to, t)!;
    final theme = Theme.of(context);
    final shape = BorderRadius.circular(12);

    Widget content(
      Widget child,
      Rect place,
      double opacity, {
      required bool full,
    }) {
      // Each at the size it is really made at, and let out of its place by the
      // clip, never squeezed into it: the width it is in, and for a small card
      // its own height, and for a card in full whatever its contents come to -- the
      // gap beneath is part of that.
      return Opacity(
        opacity: opacity,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: place.width,
          maxWidth: place.width,
          minHeight: full ? 0 : CardShelf.compactHeight,
          maxHeight: full ? double.infinity : CardShelf.compactHeight,
          child: child,
        ),
      );
    }

    return Positioned.fromRect(
      key: ValueKey('flight-$id'),
      rect: rect,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color:
                  CardTheme.of(context).color ??
                  theme.colorScheme.surfaceContainerLow,
              borderRadius: shape,
            ),
            child: ClipRRect(
              borderRadius: shape,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  content(
                    flight.fromWidget,
                    flight.from,
                    (1 - t * 2).clamp(0.0, 1.0),
                    full: flight.fromFull,
                  ),
                  content(
                    flight.toWidget,
                    to,
                    ((t - 0.5) * 2).clamp(0.0, 1.0),
                    full: !flight.fromFull,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One card's journey: where it left, where it lands, what it was and what it is
/// to be, and the clock it runs on.
class _Flight {
  _Flight({
    required TickerProvider vsync,
    required this.from,
    required this.fromFull,
    required this.fromWidget,
    required this.toWidget,
  }) : controller = AnimationController(
         vsync: vsync,
         duration: CardShelf._journey,
       ) {
    position = CurvedAnimation(
      parent: controller,
      curve: Curves.easeInOutCubic,
    );
  }

  final Rect from;

  /// Whether it set out as a card in full, and so lands as a small one; or the
  /// other way round.
  final bool fromFull;

  /// Where it lands: not known until the layout it is landing in has been
  /// measured.
  Rect? to;

  final Widget fromWidget;
  final Widget toWidget;
  final AnimationController controller;
  late final CurvedAnimation position;

  void dispose() {
    position.dispose();
    controller.dispose();
  }
}

/// A small card: a mark, what it is for, and the one thing to do about it.
///
/// What a card with nothing in it looks like, and what the structural choices
/// -- split an artist, merge another into it -- look like beside it. A fixed
/// height, so that a row of them is a row, and a title that gives way to two
/// lines before it gives way to the button.
class CompactCard extends StatelessWidget {
  const CompactCard({
    super.key,
    required this.icon,
    required this.title,
    required this.action,
    this.onTap,
  });

  final IconData icon;
  final String title;

  /// The one button: a plus that adds the first of something, or the word for what
  /// the card does.
  final Widget action;

  /// When set, a click anywhere on the card does this -- the same as [action],
  /// for a card that is only the one thing to do, so the whole of it is the
  /// target and not a button in its corner. Null for a card whose button does
  /// something too big to set off by a stray click (Split, Merge), and while it
  /// cannot be done.
  ///
  /// Not a second button to a screen reader: the card's own button is the one
  /// read out, and this is only a larger place to point at it.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Icon(icon, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(width: 8),
          action,
        ],
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(onTap: onTap, excludeFromSemantics: true, child: content),
    );
  }
}
