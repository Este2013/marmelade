import 'package:flutter/material.dart';

/// Shows [child] while [show] is true, growing in when it becomes true and
/// shrinking away when it stops, instead of appearing and vanishing.
///
/// For a card that comes and goes with what is in it. The first build is as it
/// is: a card that is there when the page opens is simply there, and only a
/// *change* is animated.
///
/// Size and opacity, and nothing else. A transform would move the accessibility
/// geometry of everything inside it on every frame, which on this app's Windows
/// engine is the thing that crashes it (see the notes on the semantics bridge);
/// a size and an opacity animate a render object's own property and leave the
/// subtree alone. And what is gone is *gone*: once it has shrunk away the child
/// is dropped from the tree, not parked at no size.
///
/// On its way out it keeps showing what it showed last, not what it has become
/// -- a card whose list was just emptied would otherwise lose the list a moment
/// before it lost the card, and the last thing taken off would vanish twice.
class Reveal extends StatefulWidget {
  const Reveal({
    super.key,
    required this.show,
    required this.child,
    this.axis = Axis.vertical,
    this.duration = const Duration(milliseconds: 280),
    this.hidden = false,
  });

  final bool show;
  final Widget child;

  /// Held invisible while it is shown, taking its room as ever: for the moment
  /// something else is standing in for it -- a copy flying to where it is going --
  /// and it must not be seen twice, pressed or tabbed to. Still in the tree and
  /// still read out once; only not painted, not pressed, and not focused.
  final bool hidden;

  /// Which way it grows, or null to fade without changing size: for something
  /// that has a place of its own already, and only comes and goes in it.
  final Axis? axis;

  final Duration duration;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: widget.show ? 1 : 0,
  )..addStatusListener(_onStatus);

  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  /// What was shown when it started to leave, for as long as it is leaving.
  Widget? _leaving;

  void _onStatus(AnimationStatus status) {
    // Gone: let go of what it was showing, so the next time it comes it comes
    // as what it is then.
    if (status == AnimationStatus.dismissed && mounted && _leaving != null) {
      setState(() => _leaving = null);
    }
  }

  @override
  void didUpdateWidget(Reveal old) {
    super.didUpdateWidget(old);
    if (widget.show == old.show) return;

    // Told not to move things about: it is there or it is not.
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.show) {
      _leaving = null;
      still ? _controller.value = 1 : _controller.forward();
    } else {
      _leaving = old.child;
      still ? _controller.value = 0 : _controller.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.show && _controller.isDismissed) return const SizedBox.shrink();

    // Nothing to press and nothing to tab to while it is on its way out, or held
    // for a journey: the copy of it that is flying is what is there to use. Only
    // what is on its way out is also taken out of what is read aloud -- a held
    // card is still there, and still read once, as the card it is.
    final away = !widget.show || widget.hidden;
    Widget shown = ExcludeSemantics(
      excluding: !widget.show,
      child: ExcludeFocus(
        excluding: away,
        child: IgnorePointer(
          ignoring: away,
          child: widget.show ? widget.child : (_leaving ?? widget.child),
        ),
      ),
    );

    final axis = widget.axis;
    if (axis != null) {
      shown = SizeTransition(
        axis: axis,
        sizeFactor: _curve,
        // From the top, or from the left: it grows where it will be, rather than
        // out of its middle.
        axisAlignment: -1,
        child: shown,
      );
    }
    return Opacity(
      // Always the same widget, so that holding it and letting it go changes a
      // number and not the shape of the tree.
      opacity: widget.hidden ? 0 : 1,
      alwaysIncludeSemantics: true,
      child: FadeTransition(opacity: _curve, child: shown),
    );
  }
}
