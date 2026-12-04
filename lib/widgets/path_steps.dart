import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/models/copyright_parts.dart';
import 'artwork.dart';
import 'selection.dart' show MenuAction, showItemMenu;
import 'time_text.dart' show pluralize;

/// A franchise's Path as a board of places: each trail a column of tiles
/// along a rail, a picture of the place behind each name. The songs are not
/// on the board; a tile opens its stop, which lists them (see
/// [PathStopHeader]).
///
/// A climb is drawn summit first, so its start is at the bottom; a descent
/// from the top down. Either way the rail carries a chevron the way the
/// trail is travelled, which is the way it plays. Trails sit side by side
/// when the window has room for them; when it has not, a strip of tabs pages
/// through them, as many at a time as fit.

/// Where things sit.
abstract final class PathMetrics {
  /// The rail's column, and the rail in the middle of it.
  static const gutter = 40.0;
  static const railX = 20.0;

  /// A stop's tile, and the gap under each step.
  static const tileHeight = 76.0;
  static const stepGap = 12.0;

  /// A side branch or an alternative of a narrow fork: its own lane, its
  /// marker in it, its tile past it.
  static const laneX = gutter + 14.0;
  static const laneIndent = 32.0;

  /// A fork sets its tiles side by side when each gets this much.
  static const minForkTile = 180.0;
  static const forkGap = 12.0;

  /// A wide fork: the rail splits above its tiles, in [forkTop], into each
  /// tile's top, and joins again under them, in [forkBottom].
  static const forkTop = 18.0;
  static const forkBottom = 24.0;

  /// A trail's column: never narrower than this (the board scrolls across
  /// instead), never wider than that.
  static const minColumn = 320.0;
  static const maxColumn = 760.0;
  static const columnGap = 28.0;
}

/// What a board remembers while one of its stops is open, so going back
/// finds it as it was left.
class PathBoardMemory {
  /// The tab chosen.
  int selected = 0;
}

/// The whole Path: its trails side by side, or paged under tabs, and the
/// songs on no stop as one more tile at the foot.
class PathBoard extends StatefulWidget {
  const PathBoard({
    super.key,
    required this.layout,
    required this.pictureOf,
    required this.isCurrent,
    required this.onOpen,
    required this.onPlay,
    this.menuFor,
    this.memory,
  });

  final PathLayout layout;

  /// What a stop's tile shows behind its name: the place's own picture, or
  /// its songs' cover.
  final String? Function(PathNode node) pictureOf;

  /// Whether the song at an index of [PathLayout.tracks] is the one playing.
  final bool Function(int index) isCurrent;

  /// Opens a stop: its songs instead of the board.
  final void Function(PathNode node) onOpen;

  /// Plays from the song at an index of [PathLayout.tracks].
  final void Function(int index) onPlay;

  /// A tile's right-click menu.
  final List<MenuAction> Function(PathNode node)? menuFor;
  final PathBoardMemory? memory;

  @override
  State<PathBoard> createState() => _PathBoardState();
}

class _PathBoardState extends State<PathBoard> {
  late final PathBoardMemory _memory = widget.memory ?? PathBoardMemory();
  final _tabs = ScrollController();

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  bool _holdsCurrent(PathNode node) => node.cells.any(widget.isCurrent);

  void _select(int index) => setState(() => _memory.selected = index);

  Widget _tile(PathNode node, {bool fork = false}) => PathStopTile(
        key: ValueKey('path-tile-${node.partId}'),
        node: node,
        picture: widget.pictureOf(node),
        fork: fork,
        isCurrent: _holdsCurrent(node),
        onOpen: () => widget.onOpen(node),
        onPlay: node.cells.isEmpty ? null : () => widget.onPlay(node.cells.first),
        menu: widget.menuFor == null ? null : () => widget.menuFor!(node),
      );

  @override
  Widget build(BuildContext context) {
    final trails = widget.layout.trails;
    final rest = widget.layout.rest;
    return LayoutBuilder(builder: (context, box) {
      const gap = PathMetrics.columnGap;
      final width = box.maxWidth;
      final n = trails.length;
      final fit = math.max(1, ((width + gap) / (PathMetrics.minColumn + gap)).floor());
      final paged = n > fit;
      final shown = math.min(n, fit);
      final column = paged
          ? (width - (shown - 1) * gap) / shown
          : math.min(PathMetrics.maxColumn, (width - (n - 1) * gap) / n);
      final selected = _memory.selected = _memory.selected.clamp(0, math.max(0, n - 1));
      // The page holding the chosen trail: from it on, or the last page.
      final first = paged ? math.min(selected, n - shown) : 0;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (paged)
            _TabStrip(
              trails: trails,
              selected: selected,
              controller: _tabs,
              onSelect: _select,
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = first; i < first + shown; i++) ...[
                if (i > first) const SizedBox(width: gap),
                SizedBox(
                  key: ValueKey('path-trail-$i'),
                  width: column,
                  child: _TrailColumn(trail: trails[i], tile: _tile, holdsCurrent: _holdsCurrent),
                ),
              ],
            ],
          ),
          if (rest != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                width: math.min(width, shown * (column + gap) - gap),
                child: _tile(rest),
              ),
            ),
        ],
      );
    });
  }
}

/// The trails by name, for choosing which to show when they do not all fit.
/// Scrolls itself to keep the chosen one in sight.
class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.trails,
    required this.selected,
    required this.controller,
    required this.onSelect,
  });

  final List<PathTrail> trails;
  final int selected;
  final ScrollController controller;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5))),
        ),
        child: SingleChildScrollView(
          key: const Key('path-tabs'),
          controller: controller,
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, trail) in trails.indexed)
                _Tab(
                  key: ValueKey('path-tab-$i'),
                  trail: trail,
                  selected: i == selected,
                  onTap: () => onSelect(i),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatefulWidget {
  const _Tab({super.key, required this.trail, required this.selected, required this.onTap});

  final PathTrail trail;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  @override
  void didUpdateWidget(_Tab old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) {
      // The chosen tab, in sight in its own strip.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = widget.selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      selected: widget.selected,
      button: true,
      child: InkWell(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 16, 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: widget.selected ? scheme.primary : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_trailIcon(widget.trail), size: 18, color: color),
              const SizedBox(width: 8),
              Text(
                _trailTitle(widget.trail),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: color,
                  fontWeight: widget.selected ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _trailTitle(PathTrail trail) =>
    trail.name ?? (trail.goesUp ? 'The climb' : 'The descent');

IconData _trailIcon(PathTrail trail) =>
    trail.goesUp ? Icons.landscape_outlined : Icons.south;

/// One trail: its heading, then its steps down the column.
class _TrailColumn extends StatelessWidget {
  const _TrailColumn({required this.trail, required this.tile, required this.holdsCurrent});

  final PathTrail trail;
  final Widget Function(PathNode node, {bool fork}) tile;
  final bool Function(PathNode node) holdsCurrent;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PathTrailHeading(trail: trail),
        for (final (i, step) in trail.steps.indexed)
          PathStepView(
            step: step,
            goesUp: trail.goesUp,
            isTop: i == 0,
            isBottom: i == trail.steps.length - 1,
            tile: tile,
            holdsCurrent: holdsCurrent,
          ),
      ],
    );
  }
}

/// Heads one trail: its name, and which way it goes.
class PathTrailHeading extends StatelessWidget {
  const PathTrailHeading({super.key, required this.trail});

  final PathTrail trail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final caption = [
      if (trail.kind != null && trail.kind != 'part') partKindLabel(trail.kind!),
      trail.goesUp ? 'Climbs' : 'Goes down',
      pluralize(trail.stopCount, 'stop'),
      pluralize(trail.trackCount, 'track'),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            SizedBox(
              width: PathMetrics.gutter,
              child: Icon(_trailIcon(trail), size: 20, color: scheme.primary),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _trailTitle(trail),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One step of a trail, on its stretch of rail: a stop, a fork of stops, or
/// a side branch.
class PathStepView extends StatelessWidget {
  const PathStepView({
    super.key,
    required this.step,
    required this.goesUp,
    required this.isTop,
    required this.isBottom,
    required this.tile,
    required this.holdsCurrent,
  });

  final PathStep step;
  final bool goesUp;

  /// The first and last steps drawn: the rail stops at their markers.
  final bool isTop;
  final bool isBottom;

  /// A stop's tile; [fork] for one of a fork's alternatives.
  final Widget Function(PathNode node, {bool fork}) tile;

  /// Whether a stop holds the song playing: its marker is filled.
  final bool Function(PathNode node) holdsCurrent;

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
        if (each >= PathMetrics.minForkTile) {
          return _wideFork(colors, each);
        }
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
        markerY: PathMetrics.tileHeight / 2,
        capTop: isTop,
        capBottom: isBottom,
        current: holdsCurrent(node),
        chevron: _chevron,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: PathMetrics.gutter, bottom: PathMetrics.stepGap),
        child: tile(node),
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
        markerY: PathMetrics.tileHeight / 2,
        capTop: capTop,
        capBottom: capBottom,
        current: holdsCurrent(node),
        branch: !fork,
        // A side branch leaves from the stop before it in travel: above in a
        // descent, below in a climb.
        fromBelow: goesUp,
        first: first,
        last: last,
        chevron: last ? _chevron : _Chevron.none,
      ),
      child: Padding(
        padding: const EdgeInsets.only(
          left: PathMetrics.gutter + PathMetrics.laneIndent,
          bottom: PathMetrics.stepGap,
        ),
        child: tile(node, fork: fork),
      ),
    );
  }

  Widget _wideFork(_RailColors colors, double each) {
    final n = step.nodes.length;
    return CustomPaint(
      key: ValueKey('path-fork-${step.nodes.first.partId}'),
      painter: _ForkPainter(
        colors: colors,
        markerY: PathMetrics.forkTop / 2,
        capTop: isTop,
        capBottom: isBottom,
        centres: [
          for (var i = 0; i < n; i++)
            PathMetrics.gutter + i * (each + PathMetrics.forkGap) + each / 2,
        ],
        current: [for (final node in step.nodes) holdsCurrent(node)],
        chevron: _chevron,
      ),
      child: Padding(
        padding: const EdgeInsets.only(
          left: PathMetrics.gutter,
          top: PathMetrics.forkTop,
          bottom: PathMetrics.forkBottom,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, node) in step.nodes.indexed) ...[
              if (i > 0) const SizedBox(width: PathMetrics.forkGap),
              Expanded(
                child: KeyedSubtree(
                  key: ValueKey('path-stop-${node.partId}'),
                  child: tile(node, fork: true),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What a stop's tile and its page say under its name.
String pathStopCaption(PathNode node, {bool fork = false}) => [
      if (node.kind != 'part') partKindLabel(node.kind),
      if (node.isBranch) 'off ${node.branchOfName ?? 'the path'}',
      if (fork) 'or',
      pluralize(node.cells.length, 'track'),
    ].join(' · ');

/// A stop as a tile: the place behind its name, darker to the left where the
/// name is. Clicking it opens the stop; its play button plays from there on.
class PathStopTile extends StatefulWidget {
  const PathStopTile({
    super.key,
    required this.node,
    required this.picture,
    required this.onOpen,
    this.onPlay,
    this.fork = false,
    this.isCurrent = false,
    this.menu,
  });

  final PathNode node;

  /// A stored picture: the place's own, or its songs' cover.
  final String? picture;
  final VoidCallback onOpen;
  final VoidCallback? onPlay;

  /// One of a fork's alternatives.
  final bool fork;

  /// Holds the song playing.
  final bool isCurrent;
  final List<MenuAction> Function()? menu;

  @override
  State<PathStopTile> createState() => _PathStopTileState();
}

class _PathStopTileState extends State<PathStopTile> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final node = widget.node;
    final caption = pathStopCaption(node, fork: widget.fork);
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 6)];
    final radius = BorderRadius.circular(10);

    return Semantics(
      button: true,
      label: '${node.name}, $caption',
      hint: 'Opens its songs',
      excludeSemantics: false,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onSecondaryTapUp: widget.menu == null
              ? null
              : (details) => showItemMenu(context, details.globalPosition, widget.menu!()),
          child: SizedBox(
            height: PathMetrics.tileHeight,
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    storedPath: widget.picture,
                    borderRadius: 0,
                    fallbackSeed: node.name,
                    fallbackIcon: Icons.landscape_outlined,
                  ),
                  // Dark where the name is, the place showing through on the
                  // right; lighter still under the pointer.
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: _hovering ? 0.75 : 1,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xE6000000), Color(0x99000000), Color(0x33000000)],
                          stops: [0, 0.5, 1],
                        ),
                      ),
                    ),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: widget.onOpen,
                      child: LayoutBuilder(builder: (context, box) {
                        final roomy = box.maxWidth >= 220;
                        return Padding(
                          padding: const EdgeInsets.only(left: 16, right: 10),
                          child: Row(
                            children: [
                              if (widget.isCurrent) ...[
                                Icon(Icons.graphic_eq, size: 18, color: scheme.primaryFixedDim),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      node.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium?.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        shadows: shadow,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      caption,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: Colors.white70,
                                        shadows: shadow,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (roomy && widget.onPlay != null)
                                IconButton(
                                  tooltip: 'Play from ${node.name}',
                                  onPressed: widget.onPlay,
                                  color: Colors.white,
                                  style: IconButton.styleFrom(
                                    backgroundColor: const Color(0x33FFFFFF),
                                  ),
                                  icon: const Icon(Icons.play_arrow_rounded),
                                ),
                            ],
                          ),
                        );
                      }),
                    ),
                  ),
                  if (widget.isCurrent)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(color: scheme.primary, width: 2),
                        ),
                      ),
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

/// An open stop's head: the way back to the board, the place large, and
/// playing from it. Its songs follow it in the list.
class PathStopHeader extends StatelessWidget {
  const PathStopHeader({
    super.key,
    required this.node,
    required this.picture,
    required this.onBack,
    this.trail,
    this.onPlay,
  });

  final PathNode node;
  final String? picture;
  final VoidCallback onBack;

  /// The trail it is on; null for the songs on no stop.
  final PathTrail? trail;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 8)];
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('path-back'),
                tooltip: 'Back to the Path',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Icon(
                trail == null ? Icons.route_outlined : _trailIcon(trail!),
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  trail == null ? 'The Path' : _trailTitle(trail!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 150,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    storedPath: picture,
                    borderRadius: 0,
                    fallbackSeed: node.name,
                    fallbackIcon: Icons.landscape_outlined,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomLeft,
                        end: Alignment.topRight,
                        colors: [Color(0xD9000000), Color(0x40000000)],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pathStopCaption(node),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: Colors.white70,
                                  shadows: shadow,
                                ),
                              ),
                              Semantics(
                                header: true,
                                child: Text(
                                  node.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.headlineSmall?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    shadows: shadow,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (onPlay != null) ...[
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: onPlay,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Play from here'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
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
    required this.markerY,
    required this.capTop,
    required this.capBottom,
    required this.chevron,
  });

  final _RailColors colors;

  /// How far down the step its marker sits: level with the tile's middle.
  final double markerY;
  final bool capTop;
  final bool capBottom;
  final _Chevron chevron;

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
    final y = size.height - 6;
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

  bool railChanged(_RailPainter old) =>
      old.colors != colors ||
      old.markerY != markerY ||
      old.capTop != capTop ||
      old.capBottom != capBottom ||
      old.chevron != chevron;
}

/// A stop on the rail itself.
class _StopPainter extends _RailPainter {
  _StopPainter({
    required super.colors,
    required super.markerY,
    required super.capTop,
    required super.capBottom,
    required super.chevron,
    required this.current,
  });

  final bool current;

  @override
  void paint(Canvas canvas, Size size) {
    paintRail(canvas, size);
    paintMarker(canvas, Offset(PathMetrics.railX, markerY), current: current);
  }

  @override
  bool shouldRepaint(_StopPainter old) => railChanged(old) || old.current != current;
}

/// A stop in a lane beside the rail: a side branch, curving off it from the
/// stop it leaves, or one of a fork's alternatives, stacked when the column
/// is too narrow to set them side by side.
class _LanePainter extends _RailPainter {
  _LanePainter({
    required super.colors,
    required super.markerY,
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
    final marker = Offset(PathMetrics.laneX, markerY);
    if (branch) {
      final from = fromBelow ? size.height : 0.0;
      final path = Path()
        ..moveTo(PathMetrics.railX, from)
        ..quadraticBezierTo(PathMetrics.laneX, from, marker.dx, marker.dy + (fromBelow ? 8 : -8));
      canvas.drawPath(_dashed(path), stroke(colors.branch, 2));
    } else {
      final paint = stroke(colors.rail);
      canvas.drawLine(Offset(PathMetrics.railX, markerY), marker, paint);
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
      railChanged(old) ||
      old.current != current ||
      old.branch != branch ||
      old.fromBelow != fromBelow ||
      old.first != first ||
      old.last != last;
}

/// A fork with its tiles side by side: the rail tees off above them, a
/// marker over each tile's middle, and they join again under them before the
/// rail goes on.
class _ForkPainter extends _RailPainter {
  _ForkPainter({
    required super.colors,
    required super.markerY,
    required super.capTop,
    required super.capBottom,
    required super.chevron,
    required this.centres,
    required this.current,
  });

  /// The middle of each stop's tile, across the step.
  final List<double> centres;
  final List<bool> current;

  @override
  void paint(Canvas canvas, Size size) {
    // The rail itself stops at the split and comes back at the join: the
    // alternatives are the way on in between.
    final paint = stroke(colors.rail);
    final split = markerY;
    final join = size.height - 14;
    if (!capTop) canvas.drawLine(const Offset(PathMetrics.railX, 0), Offset(PathMetrics.railX, split), paint);
    canvas.drawLine(Offset(PathMetrics.railX, split), Offset(centres.last, split), paint);
    for (final x in centres) {
      canvas.drawLine(Offset(x, split), Offset(x, PathMetrics.forkTop), paint);
    }
    if (!capBottom) {
      final bottom = size.height - PathMetrics.forkBottom;
      for (final x in centres) {
        canvas.drawLine(Offset(x, bottom), Offset(x, join), paint);
      }
      canvas.drawLine(Offset(PathMetrics.railX, join), Offset(centres.last, join), paint);
      canvas.drawLine(Offset(PathMetrics.railX, join), Offset(PathMetrics.railX, size.height), paint);
      if (chevron != _Chevron.none) {
        final y = size.height - 6;
        final dy = chevron == _Chevron.down ? 3.0 : -3.0;
        canvas.drawPath(
          Path()
            ..moveTo(PathMetrics.railX - 4.5, y - dy)
            ..lineTo(PathMetrics.railX, y + dy)
            ..lineTo(PathMetrics.railX + 4.5, y - dy),
          stroke(colors.marker, 2),
        );
      }
    }
    for (final (i, x) in centres.indexed) {
      paintMarker(canvas, Offset(x, split), current: current[i]);
    }
  }

  @override
  bool shouldRepaint(_ForkPainter old) =>
      railChanged(old) ||
      old.centres.length != centres.length ||
      [for (var i = 0; i < centres.length; i++) old.centres[i] != centres[i] || old.current[i] != current[i]]
          .any((changed) => changed);
}
