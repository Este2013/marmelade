import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Two things side by side, as tall as each other: the first as wide as it
/// is, the second the rest of the width -- and both as tall as the taller.
///
/// For two cards in a row that should end level, like an artist's picture and
/// their name. A [Row] cannot say that by itself: stretching its children needs
/// a height to stretch to, and the usual way of finding one, [IntrinsicHeight],
/// asks every widget inside for a height it would be at a width it is not yet
/// at -- which some cannot answer ([LayoutBuilder] for one, and the name card
/// has one). This lays each out as it is, sees which is taller, and lays both
/// out again at that height. Nothing is asked of anything that it cannot do.
///
/// Left to right only: the app is not laid out right to left anywhere.
class SideBySide extends MultiChildRenderObjectWidget {
  SideBySide({
    super.key,
    required Widget leading,
    required Widget trailing,
    this.gap = 0,
  }) : super(children: [leading, trailing]);

  /// The space between the two.
  final double gap;

  @override
  RenderSideBySide createRenderObject(BuildContext context) =>
      RenderSideBySide(gap: gap);

  @override
  void updateRenderObject(BuildContext context, RenderSideBySide renderObject) {
    renderObject.gap = gap;
  }
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

/// What lays out a [SideBySide].
class RenderSideBySide extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderSideBySide({required double gap}) {
    _gap = gap;
  }

  double get gap => _gap;
  late double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  /// The two sizes it comes to within [constraints], laying the two out with
  /// [layout] -- for real, or only asking, for a dry run.
  ({Size leading, Size trailing, Size whole}) _sizes(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints constraints) layout,
  ) {
    final leading = firstChild!;
    final trailing = childAfter(leading)!;
    final width = constraints.maxWidth;
    assert(width.isFinite, 'SideBySide needs a width to share out.');

    // Each as it would be: the first as narrow as it likes, the second the rest.
    final first = layout(leading, BoxConstraints(maxWidth: width));
    final rest = math.max(0.0, width - first.width - gap);
    final second = layout(trailing, BoxConstraints.tightFor(width: rest));

    final height = constraints.constrainHeight(
      math.max(first.height, second.height),
    );
    // And again, both at least the height of the taller.
    //
    // At least, not exactly: a child given an exact size is laid out again on
    // its own when something in it changes, without this being asked -- it is
    // its own relayout boundary -- so it would grow inside a height that was
    // decided before, and spill out of it. Left open below, a change in either
    // comes up to here, and both are measured again.
    final leadingSize = layout(
      leading,
      BoxConstraints(
        minWidth: first.width,
        maxWidth: first.width,
        minHeight: height,
      ),
    );
    final trailingSize = layout(
      trailing,
      BoxConstraints(minWidth: rest, maxWidth: rest, minHeight: height),
    );
    final whole = constraints.constrainHeight(
      math.max(leadingSize.height, trailingSize.height),
    );
    return (
      leading: leadingSize,
      trailing: trailingSize,
      whole: constraints.constrain(Size(width, whole)),
    );
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _sizes(constraints, (child, c) => child.getDryLayout(c)).whole;

  @override
  void performLayout() {
    final sizes = _sizes(constraints, (child, c) {
      child.layout(c, parentUsesSize: true);
      return child.size;
    });
    final leading = firstChild!;
    final trailing = childAfter(leading)!;
    (leading.parentData! as _Slot).offset = Offset.zero;
    (trailing.parentData! as _Slot).offset = Offset(
      sizes.leading.width + gap,
      0,
    );
    size = sizes.whole;
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
