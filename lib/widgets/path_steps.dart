import 'package:flutter/material.dart';

import '../domain/models/copyright_parts.dart';
import 'time_text.dart' show pluralize;

/// The pieces of a franchise's Path view: a heading per trail, then its steps
/// along a rail -- one stop, a fork of stops side by side, or a side branch
/// drawn off the rail.
///
/// A climb is drawn summit first, so its start is at the bottom; a descent
/// from the top down. Either way the rail carries a chevron the way the
/// trail is travelled, which is the way it plays.

/// Where things sit across a step.
abstract final class PathMetrics {
  /// The rail's column, and the rail in the middle of it.
  static const gutter = 40.0;
  static const railX = 20.0;

  /// A stop's heading: its marker sits in the middle of it.
  static const headHeight = 40.0;

  /// A side branch or an alternative of a narrow fork: its own lane, its
  /// marker in it, its songs past it.
  static const laneX = gutter + 14.0;
  static const laneIndent = 32.0;

  /// A fork shows its stops side by side when each gets this much.
  static const minForkStop = 300.0;
  static const forkGap = 12.0;

  /// Inside a stop of a wide fork: its marker, then its songs.
  static const forkMarkerX = 12.0;
  static const forkIndent = 28.0;
}

/// Heads one trail: its name and which way it goes.
class PathTrailHeading extends StatelessWidget {
  const PathTrailHeading({super.key, required this.trail, required this.isFirst});

  final PathTrail trail;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = trail.name ?? (trail.goesUp ? 'The climb' : 'The descent');
    final caption = [
      if (trail.kind != null && trail.kind != 'part') partKindLabel(trail.kind!),
      trail.goesUp ? 'Climbs' : 'Goes down',
      pluralize(trail.stopCount, 'stop'),
      pluralize(trail.trackCount, 'track'),
    ].join(' · ');
    return Padding(
      padding: EdgeInsets.only(top: isFirst ? 8 : 32, bottom: 10),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Icon(
              trail.goesUp ? Icons.landscape_outlined : Icons.south,
              size: 20,
              color: scheme.primary,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              caption,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 12),
            Expanded(child: Divider(color: scheme.outlineVariant.withValues(alpha: 0.5))),
          ],
        ),
      ),
    );
  }
}

/// One step of a trail, on its stretch of rail.
class PathStepView extends StatelessWidget {
  const PathStepView({
    super.key,
    required this.step,
    required this.goesUp,
    required this.isTop,
    required this.isBottom,
    required this.tile,
    required this.isCurrent,
    required this.onPlay,
  });

  final PathStep step;
  final bool goesUp;

  /// The first and last steps drawn: the rail stops at their markers.
  final bool isTop;
  final bool isBottom;

  /// A song's row, by its index in the page's tracks; compact where the
  /// stops share the width.
  final Widget Function(int index, {bool compact}) tile;

  /// Whether the song at an index is the one playing.
  final bool Function(int index) isCurrent;

  /// Plays from the song at an index.
  final void Function(int index) onPlay;

  bool _holdsCurrent(PathNode node) => node.cells.any(isCurrent);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = _RailColors(
      rail: scheme.primary.withValues(alpha: 0.45),
      branch: scheme.tertiary.withValues(alpha: 0.7),
      marker: scheme.primary,
      branchMarker: scheme.tertiary,
      fill: scheme.surface,
    );
    if (step.isFork) {
      return LayoutBuilder(builder: (context, box) {
        final n = step.nodes.length;
        final room = box.maxWidth - PathMetrics.gutter;
        final each = (room - (n - 1) * PathMetrics.forkGap) / n;
        if (each >= PathMetrics.minForkStop) return _wideFork(colors, each);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, node) in step.nodes.indexed)
              _lane(
                colors,
                node,
                fork: true,
                first: i == 0,
                last: i == n - 1,
                // The rail runs on past the alternatives; only the step's
                // own ends cap it.
                capTop: isTop && i == 0,
                capBottom: isBottom && i == n - 1,
              ),
          ],
        );
      });
    }
    final node = step.nodes.single;
    if (node.isBranch) {
      return _lane(colors, node, fork: false, first: true, last: true, capTop: isTop, capBottom: isBottom);
    }
    return CustomPaint(
      key: ValueKey('path-stop-${node.partId}'),
      painter: _StopPainter(
        colors: colors,
        capTop: isTop,
        capBottom: isBottom,
        current: _holdsCurrent(node),
        chevron: _chevron,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: PathMetrics.gutter),
        child: _StopBody(node: node, tile: tile, onPlay: onPlay),
      ),
    );
  }

  /// Which way the chevron below a step points, or none under the last.
  _Chevron get _chevron => isBottom ? _Chevron.none : (goesUp ? _Chevron.up : _Chevron.down);

  Widget _lane(
    _RailColors colors,
    PathNode node, {
    required bool fork,
    required bool first,
    required bool last,
    required bool capTop,
    required bool capBottom,
  }) {
    return CustomPaint(
      key: ValueKey('path-stop-${node.partId}'),
      painter: _LanePainter(
        colors: colors,
        capTop: capTop,
        capBottom: capBottom,
        current: _holdsCurrent(node),
        branch: !fork,
        // A side branch leaves from the stop before it in travel: above in a
        // descent, below in a climb.
        fromBelow: goesUp,
        first: first,
        last: last,
        chevron: last ? _chevron : _Chevron.none,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: PathMetrics.gutter + PathMetrics.laneIndent),
        child: _StopBody(node: node, tile: tile, onPlay: onPlay, fork: fork),
      ),
    );
  }

  Widget _wideFork(_RailColors colors, double each) {
    final n = step.nodes.length;
    return CustomPaint(
      key: ValueKey('path-fork-${step.nodes.first.partId}'),
      painter: _ForkPainter(
        colors: colors,
        capTop: isTop,
        capBottom: isBottom,
        markers: [
          for (var i = 0; i < n; i++)
            PathMetrics.gutter + i * (each + PathMetrics.forkGap) + PathMetrics.forkMarkerX,
        ],
        current: [for (final node in step.nodes) _holdsCurrent(node)],
        chevron: _chevron,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: PathMetrics.gutter),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, node) in step.nodes.indexed) ...[
              if (i > 0) const SizedBox(width: PathMetrics.forkGap),
              Expanded(
                child: Padding(
                  key: ValueKey('path-stop-${node.partId}'),
                  padding: const EdgeInsets.only(left: PathMetrics.forkIndent),
                  child: _StopBody(
                    node: node,
                    tile: (index, {compact = false}) => tile(index, compact: true),
                    onPlay: onPlay,
                    fork: true,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A stop's name, then its songs.
class _StopBody extends StatelessWidget {
  const _StopBody({
    required this.node,
    required this.tile,
    required this.onPlay,
    this.fork = false,
  });

  final PathNode node;
  final Widget Function(int index, {bool compact}) tile;
  final void Function(int index) onPlay;
  final bool fork;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final caption = [
      if (node.kind != 'part') partKindLabel(node.kind),
      if (node.isBranch) 'off ${node.branchOfName ?? 'the path'}',
      if (fork) 'or',
      pluralize(node.cells.length, 'track'),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: PathMetrics.headHeight,
          child: Semantics(
            header: true,
            child: Tooltip(
              message: 'Play from ${node.name}',
              waitDuration: const Duration(milliseconds: 600),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: node.cells.isEmpty ? null : () => onPlay(node.cells.first),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        for (final index in node.cells) tile(index),
        const SizedBox(height: 14),
      ],
    );
  }
}

enum _Chevron { none, up, down }

class _RailColors {
  const _RailColors({
    required this.rail,
    required this.branch,
    required this.marker,
    required this.branchMarker,
    required this.fill,
  });

  final Color rail;
  final Color branch;
  final Color marker;
  final Color branchMarker;
  final Color fill;

  @override
  bool operator ==(Object other) =>
      other is _RailColors &&
      other.rail == rail &&
      other.branch == branch &&
      other.marker == marker &&
      other.branchMarker == branchMarker &&
      other.fill == fill;

  @override
  int get hashCode => Object.hash(rail, branch, marker, branchMarker, fill);
}

/// What every stretch of rail draws: the rail, capped at the trail's ends,
/// and the chevron the way it is travelled.
abstract class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.colors,
    required this.capTop,
    required this.capBottom,
    required this.chevron,
  });

  final _RailColors colors;
  final bool capTop;
  final bool capBottom;
  final _Chevron chevron;

  static const markerY = PathMetrics.headHeight / 2;

  Paint stroke(Color color, [double width = 2.5]) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round;

  void paintRail(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(PathMetrics.railX, capTop ? markerY : 0),
      Offset(PathMetrics.railX, capBottom ? markerY : size.height),
      stroke(colors.rail),
    );
    if (chevron == _Chevron.none) return;
    final y = size.height - 7;
    final dy = chevron == _Chevron.down ? 3.0 : -3.0;
    final path = Path()
      ..moveTo(PathMetrics.railX - 4.5, y - dy)
      ..lineTo(PathMetrics.railX, y + dy)
      ..lineTo(PathMetrics.railX + 4.5, y - dy);
    canvas.drawPath(path, stroke(colors.marker, 2));
  }

  void paintMarker(Canvas canvas, Offset at, {required bool current, bool branch = false}) {
    final color = branch ? colors.branchMarker : colors.marker;
    if (current) {
      canvas.drawCircle(at, 10, Paint()..color = color.withValues(alpha: 0.25));
      canvas.drawCircle(at, 6.5, Paint()..color = color);
      return;
    }
    canvas.drawCircle(at, 6, Paint()..color = colors.fill);
    canvas.drawCircle(at, 6, stroke(color, 2.5));
  }
}

/// A stop on the rail itself.
class _StopPainter extends _RailPainter {
  _StopPainter({
    required super.colors,
    required super.capTop,
    required super.capBottom,
    required super.chevron,
    required this.current,
  });

  final bool current;

  @override
  void paint(Canvas canvas, Size size) {
    paintRail(canvas, size);
    paintMarker(canvas, const Offset(PathMetrics.railX, _RailPainter.markerY), current: current);
  }

  @override
  bool shouldRepaint(_StopPainter old) =>
      old.colors != colors ||
      old.capTop != capTop ||
      old.capBottom != capBottom ||
      old.chevron != chevron ||
      old.current != current;
}

/// A stop in a lane beside the rail: a side branch, curving off it from the
/// stop it leaves, or one of a fork's alternatives, stacked when the window
/// is too narrow to set them side by side.
class _LanePainter extends _RailPainter {
  _LanePainter({
    required super.colors,
    required super.capTop,
    required super.capBottom,
    required super.chevron,
    required this.current,
    required this.branch,
    required this.fromBelow,
    required this.first,
    required this.last,
  });

  final bool current;
  final bool branch;
  final bool fromBelow;
  final bool first;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    paintRail(canvas, size);
    const marker = Offset(PathMetrics.laneX, _RailPainter.markerY);
    if (branch) {
      final from = fromBelow ? size.height : 0.0;
      final path = Path()
        ..moveTo(PathMetrics.railX, from)
        ..quadraticBezierTo(PathMetrics.laneX, from, marker.dx, marker.dy + (fromBelow ? 8 : -8));
      final paint = stroke(colors.branch, 2);
      canvas.drawPath(_dashed(path), paint);
    } else {
      final paint = stroke(colors.rail);
      canvas.drawLine(const Offset(PathMetrics.railX, _RailPainter.markerY), marker, paint);
      if (!first) canvas.drawLine(const Offset(PathMetrics.laneX, 0), marker, paint);
      if (!last) canvas.drawLine(marker, Offset(PathMetrics.laneX, size.height), paint);
    }
    paintMarker(canvas, marker, current: current, branch: branch);
  }

  /// [path] as dashes: a side path, not the way on.
  static Path _dashed(Path path) {
    final out = Path();
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 9) {
        out.addPath(metric.extractPath(d, (d + 5).clamp(0, metric.length)), Offset.zero);
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(_LanePainter old) =>
      old.colors != colors ||
      old.capTop != capTop ||
      old.capBottom != capBottom ||
      old.chevron != chevron ||
      old.current != current ||
      old.branch != branch ||
      old.fromBelow != fromBelow ||
      old.first != first ||
      old.last != last;
}

/// A fork with its stops side by side: the rail splits into one line per
/// stop at their markers, and they meet again under them.
class _ForkPainter extends _RailPainter {
  _ForkPainter({
    required super.colors,
    required super.capTop,
    required super.capBottom,
    required super.chevron,
    required this.markers,
    required this.current,
  });

  /// Each stop's marker across the step.
  final List<double> markers;
  final List<bool> current;

  @override
  void paint(Canvas canvas, Size size) {
    paintRail(canvas, size);
    final paint = stroke(colors.rail);
    const y = _RailPainter.markerY;
    final meet = size.height - 16;
    // The rail splits above the stops' names, so no line runs through one,
    // and drops to each marker.
    const split = 3.0;
    canvas.drawLine(const Offset(PathMetrics.railX, split), Offset(markers.last, split), paint);
    for (final x in markers) {
      canvas.drawLine(Offset(x, split), Offset(x, y), paint);
    }
    if (!capBottom) {
      for (final x in markers) {
        canvas.drawLine(Offset(x, y), Offset(x, meet), paint);
      }
      canvas.drawLine(Offset(PathMetrics.railX, meet), Offset(markers.last, meet), paint);
    }
    for (final (i, x) in markers.indexed) {
      paintMarker(canvas, Offset(x, y), current: current[i]);
    }
  }

  @override
  bool shouldRepaint(_ForkPainter old) =>
      old.colors != colors ||
      old.capTop != capTop ||
      old.capBottom != capBottom ||
      old.chevron != chevron ||
      old.markers.length != markers.length ||
      [for (var i = 0; i < markers.length; i++) old.markers[i] != markers[i] || old.current[i] != current[i]]
          .any((changed) => changed);
}
