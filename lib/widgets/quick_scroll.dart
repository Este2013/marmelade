import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../core/os/platform_support.dart';
import '../domain/list_sections.dart';

/// A long list with a strip down its side to drag along, naming the sections
/// of whatever order the list is in.
///
/// The strip comes up while the list moves and goes again after, and only
/// where the list is moved with a finger: a mouse has the scroll bar.
class QuickScroll extends StatefulWidget {
  const QuickScroll({
    super.key,
    required this.sections,
    required this.itemCount,
    required this.builder,
    this.columns = 1,
    this.padding = EdgeInsets.zero,
    this.spacing = 0,
  });

  final List<ListSection> sections;
  final int itemCount;

  /// Builds the list, which has to use the controller it is given. Its rows
  /// must all be as tall as each other: that is how a section is found without
  /// laying out everything before it.
  final Widget Function(BuildContext context, ScrollController controller) builder;

  final int columns;

  /// The list's own padding and the space between its rows.
  final EdgeInsets padding;
  final double spacing;

  @override
  State<QuickScroll> createState() => _QuickScrollState();
}

typedef _Strip = ({bool shown, int current, double? finger});

class _QuickScrollState extends State<QuickScroll> {
  final _controller = ScrollController();
  final _strip = ValueNotifier<_Strip>((shown: false, current: 0, finger: null));
  Timer? _hide;

  static const _labelHeight = 16.0;

  @override
  void dispose() {
    _hide?.cancel();
    _controller.dispose();
    _strip.dispose();
    super.dispose();
  }

  int get _rows => (widget.itemCount / widget.columns).ceil();

  /// From the top of one row to the top of the next.
  double _pitch(ScrollPosition position) =>
      (position.maxScrollExtent + position.viewportDimension - widget.padding.vertical + widget.spacing) / math.max(1, _rows);

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) return false;
    if (notification is! ScrollUpdateNotification) return false;
    // Worth it only where there is a way to go.
    final metrics = notification.metrics;
    if (metrics.maxScrollExtent < metrics.viewportDimension * 2) return false;
    if (_strip.value.finger != null) return false;

    final row = (_controller.offset - widget.padding.top) / _pitch(_controller.position);
    // Half a row in, so that the section just jumped to is the one named.
    final item = ((row + 0.5).floor() * widget.columns).clamp(0, widget.itemCount - 1);
    final next = widget.sections.indexWhere((section) => section.start > item);
    _strip.value = (
      shown: true,
      current: (next < 0 ? widget.sections.length : next) - 1,
      finger: null,
    );
    _hideSoon();
    return false;
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 1500), () {
      _strip.value = (shown: false, current: _strip.value.current, finger: null);
    });
  }

  void _dragTo(double y, double height) {
    _hide?.cancel();
    final count = widget.sections.length;
    final index = (y / height * count).floor().clamp(0, count - 1);
    final changed = index != _strip.value.current || _strip.value.finger == null;
    _strip.value = (shown: true, current: index, finger: y.clamp(0, height));
    if (!changed) return;
    HapticFeedback.selectionClick();
    final position = _controller.position;
    final row = widget.sections[index].start ~/ widget.columns;
    _controller.jumpTo(
      (row == 0 ? 0.0 : widget.padding.top + row * _pitch(position))
          .clamp(0.0, position.maxScrollExtent),
    );
  }

  void _letGo() {
    _strip.value = (shown: true, current: _strip.value.current, finger: null);
    _hideSoon();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.builder(context, _controller);
    if (!isTouch || widget.sections.length < 3) return list;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        children: [
          Positioned.fill(child: list),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) => ValueListenableBuilder(
                valueListenable: _strip,
                builder: (context, strip, _) => _buildStrip(context, strip, constraints.maxHeight),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStrip(BuildContext context, _Strip strip, double available) {
    final sections = widget.sections;
    final room = available - 24;
    if (room < _labelHeight * 3) return const SizedBox.shrink();
    final fits = math.min(sections.length, room ~/ _labelHeight);
    final height = math.min(room, sections.length * 24.0);
    final top = (available - height) / 2;
    // Every section can be reached; only as many are named as there is room
    // for, the first and the last always.
    final named = [
      for (var i = 0; i < fits; i++) (i * (sections.length - 1) / (fits - 1)).round(),
    ];
    // Of those named, the one closest to where the list is.
    final lit = named.reduce(
      (a, b) => (b - strip.current).abs() < (a - strip.current).abs() ? b : a,
    );
    final scheme = Theme.of(context).colorScheme;

    return IgnorePointer(
      ignoring: !strip.shown,
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: strip.shown ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: Stack(
            children: [
              if (strip.finger case final finger?)
                Positioned(
                  right: 60,
                  top: (top + finger - 28).clamp(0.0, available - 56),
                  child: Container(
                    key: const Key('quick-scroll-bubble'),
                    height: 56,
                    constraints: const BoxConstraints(minWidth: 56),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: const BorderRadius.horizontal(left: Radius.circular(28), right: Radius.circular(10)),
                    ),
                    child: Text(
                      sections[strip.current].name,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(color: scheme.onPrimary),
                    ),
                  ),
                ),
              Positioned(
                key: const ValueKey('strip'),
                right: 2,
                top: top,
                height: height,
                child: GestureDetector(
                  key: const Key('quick-scroll'),
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragDown: (details) => _dragTo(details.localPosition.dy, height),
                  onVerticalDragUpdate: (details) => _dragTo(details.localPosition.dy, height),
                  onVerticalDragEnd: (_) => _letGo(),
                  onVerticalDragCancel: _letGo,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 28),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        for (final index in named)
                          Text(
                            sections[index].label,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.2,
                              fontWeight: index == lit ? FontWeight.w800 : FontWeight.w500,
                              color: index == lit ? scheme.primary : scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
