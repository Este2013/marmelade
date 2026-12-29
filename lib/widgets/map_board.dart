import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';

import '../domain/models/copyright_map.dart';
import 'artwork.dart';
import 'selection.dart' show MenuAction, showItemMenu;
import 'time_text.dart' show pluralize;
import 'long_press_menu.dart';
import '../l10n/tr.dart';

/// A franchise's maps: its places drawn as nodes or outlined regions, the ways
/// between them, and each place going into the map inside it -- or, when it
/// has none, into its songs.
///
/// Going in is the zoom: every map is fitted to the space it has, and there is
/// no pan or pinch (a transform over the board is what the Windows
/// accessibility bridge has crashed on).

/// Where the board was left, kept by the page while a place's songs are open.
class MapBoardMemory {
  /// Which top map is shown, when there are several.
  int root = 0;

  /// The places gone into from it, the one whose map is shown last.
  List<int> trail = [];
}

/// Colours a place's border is given when its shape does not say, in turn.
const mapBorderPalette = [
  Color(0xFF5B8DEF),
  Color(0xFF4CAF7D),
  Color(0xFFE0A030),
  Color(0xFFD9576B),
  Color(0xFF9C6ADE),
  Color(0xFF3BB3C4),
  Color(0xFFB5895A),
  Color(0xFF7C8C9E),
];

abstract final class MapMetrics {
  /// The tallest and shortest a map is drawn, whatever its shape.
  static const maxHeight = 640.0;
  static const minHeight = 220.0;

  /// Room around what is drawn, for borders and names under nodes.
  static const margin = 28.0;
  static const labelWidth = 180.0;
}

class MapBoard extends StatefulWidget {
  const MapBoard({
    super.key,
    required this.layout,
    required this.pictureOf,
    required this.isCurrent,
    required this.onOpen,
    required this.onPlay,
    this.menuFor,
    this.memory,
  });

  final MapLayout layout;

  /// The place's own picture, or its songs' cover: what a region filled with
  /// a picture shows.
  final String? Function(MapRegion region) pictureOf;
  final bool Function(int index) isCurrent;

  /// Opens a place's songs (or a part's, or [MapLayout.restId]'s).
  final void Function(int partId) onOpen;
  final void Function(int index) onPlay;
  final List<MenuAction> Function(MapRegion region)? menuFor;
  final MapBoardMemory? memory;

  @override
  State<MapBoard> createState() => _MapBoardState();
}

class _MapBoardState extends State<MapBoard> {
  late MapBoardMemory _memory = widget.memory ?? MapBoardMemory();

  @override
  void didUpdateWidget(MapBoard old) {
    super.didUpdateWidget(old);
    if (widget.memory != null && widget.memory != _memory) _memory = widget.memory!;
  }

  /// The trail, cut where a place on it is no longer drawn or no longer has a
  /// map inside it.
  List<MapLevel> get _trail {
    final out = <MapLevel>[];
    for (final id in _memory.trail) {
      final level = widget.layout.levelOf(id);
      if (level == null) break;
      out.add(level);
    }
    if (out.length != _memory.trail.length) {
      _memory.trail = [for (final l in out) l.partId!];
    }
    return out;
  }

  MapLevel get _root {
    final roots = widget.layout.roots;
    return roots[_memory.root.clamp(0, roots.length - 1)];
  }

  void _enter(MapRegion region) {
    if (region.entersMap) {
      setState(() => _memory.trail = [..._memory.trail, region.partId]);
    } else if (region.cells.isNotEmpty) {
      widget.onOpen(region.partId);
    }
  }

  void _back() {
    if (_memory.trail.isEmpty) return;
    setState(() => _memory.trail = _memory.trail.sublist(0, _memory.trail.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final roots = widget.layout.roots;
    if (roots.isEmpty) return const SizedBox.shrink();
    final trail = _trail;
    final level = trail.isEmpty ? _root : trail.last;
    final rest = widget.layout.cellsOf(MapLayout.restId);
    final levelSongs =
        level.partId == null ? null : widget.layout.cellsOf(level.partId!);

    return Listener(
      onPointerDown: (event) {
        if (event.buttons & kBackMouseButton != 0) _back();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MapBar(
            roots: roots,
            selectedRoot: _memory.root.clamp(0, roots.length - 1),
            trail: trail,
            onRoot: (i) => setState(() {
              _memory.root = i;
              _memory.trail = [];
            }),
            onBack: trail.isEmpty ? null : _back,
            onCrumb: (depth) => setState(
              () => _memory.trail = _memory.trail.sublist(0, depth),
            ),
            songs: levelSongs?.length ?? 0,
            onSongs: levelSongs == null || levelSongs.isEmpty
                ? null
                : () => widget.onOpen(level.partId!),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: _MapCanvas(
              key: ValueKey('map-level-${level.partId}'),
              level: level,
              pictureOf: widget.pictureOf,
              isCurrent: widget.isCurrent,
              onEnter: _enter,
              menuFor: widget.menuFor,
            ),
          ),
          if (trail.isEmpty && rest != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  key: const Key('map-rest'),
                  avatar: const Icon(Icons.wrong_location_outlined, size: 18),
                  label: Text('$notOnMapTitle · ${pluralize(rest.length, 'song')}'),
                  onPressed: () => widget.onOpen(MapLayout.restId),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Above the map: the way back and where one is, or the top maps to choose
/// between; and the songs of the place the map is inside.
class _MapBar extends StatelessWidget {
  const _MapBar({
    required this.roots,
    required this.selectedRoot,
    required this.trail,
    required this.onRoot,
    required this.onBack,
    required this.onCrumb,
    required this.songs,
    required this.onSongs,
  });

  final List<MapLevel> roots;
  final int selectedRoot;
  final List<MapLevel> trail;
  final void Function(int index) onRoot;
  final VoidCallback? onBack;
  final void Function(int depth) onCrumb;
  final int songs;
  final VoidCallback? onSongs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final root = roots[selectedRoot];
    final names = [
      root.partId == null ? tr('Map') : root.name,
      for (final level in trail) level.name,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              key: const Key('map-back'),
              tooltip: tr('Back to {0}', [names[names.length - 2]]),
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
            )
          else
            const SizedBox(width: 8),
          Expanded(
            child: trail.isEmpty && roots.length > 1
                ? Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < roots.length; i++)
                        ChoiceChip(
                          key: ValueKey('map-tab-$i'),
                          label: Text(roots[i].partId == null ? tr('Map') : roots[i].name),
                          selected: i == selectedRoot,
                          onSelected: (_) => onRoot(i),
                        ),
                    ],
                  )
                : Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (var i = 0; i < names.length; i++) ...[
                        if (i > 0)
                          Icon(Icons.chevron_right,
                              size: 18, color: theme.colorScheme.onSurfaceVariant),
                        if (i < names.length - 1)
                          TextButton(
                            key: ValueKey('map-crumb-$i'),
                            onPressed: () => onCrumb(i),
                            child: Text(names[i]),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                            child: Text(names[i],
                                style: theme.textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600)),
                          ),
                      ],
                    ],
                  ),
          ),
          if (onSongs != null)
            TextButton.icon(
              key: const Key('map-songs-here'),
              onPressed: onSongs,
              icon: const Icon(Icons.queue_music, size: 18),
              label: Text(tr('All {0}', [pluralize(songs, 'song')])),
            ),
        ],
      ),
    );
  }
}

/// How a map's units become the canvas's pixels: fitted, centred.
class _Fit {
  _Fit(MapLevel level, Size size) {
    final (l, t, r, b) = level.bounds;
    final w = math.max(r - l, 1e-6);
    final h = math.max(b - t, 1e-6);
    final room = Size(
      math.max(size.width - 2 * MapMetrics.margin, 1),
      math.max(size.height - 2 * MapMetrics.margin, 1),
    );
    scale = math.min(room.width / w, room.height / h);
    origin = Offset(
      (size.width - w * scale) / 2 - l * scale,
      (size.height - h * scale) / 2 - t * scale,
    );
  }

  late final double scale;
  late final Offset origin;

  Offset apply(MapPoint p) => origin + Offset(p.x * scale, p.y * scale);
}

/// The path a shape is drawn along, in canvas pixels.
Path mapShapePath(MapShape shape, Offset Function(MapPoint) at, double scale) {
  if (shape.isNode) {
    return Path()..addOval(Rect.fromCircle(center: at(shape.anchor), radius: shape.size * scale));
  }
  final points = [for (final p in shape.points) at(p)];
  final path = Path();
  if (!shape.smooth) {
    path.addPolygon(points, true);
    return path;
  }
  // A closed Catmull-Rom curve through every point, as cubic Béziers.
  final n = points.length;
  Offset p(int i) => points[(i % n + n) % n];
  path.moveTo(p(0).dx, p(0).dy);
  for (var i = 0; i < n; i++) {
    final c1 = p(i) + (p(i + 1) - p(i - 1)) / 6;
    final c2 = p(i + 1) - (p(i + 2) - p(i)) / 6;
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p(i + 1).dx, p(i + 1).dy);
  }
  path.close();
  return path;
}

class _MapCanvas extends StatelessWidget {
  const _MapCanvas({
    super.key,
    required this.level,
    required this.pictureOf,
    required this.isCurrent,
    required this.onEnter,
    required this.menuFor,
  });

  final MapLevel level;
  final String? Function(MapRegion region) pictureOf;
  final bool Function(int index) isCurrent;
  final void Function(MapRegion region) onEnter;
  final List<MenuAction> Function(MapRegion region)? menuFor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 800.0;
      final (l, t, r, b) = level.bounds;
      final aspect = math.max(r - l, 1e-6) / math.max(b - t, 1e-6);
      final height = (width / aspect).clamp(MapMetrics.minHeight, MapMetrics.maxHeight);
      final fit = _Fit(level, Size(width, height));

      final paths = <int, Path>{
        for (final region in level.regions)
          region.partId: mapShapePath(region.shape, fit.apply, fit.scale),
      };
      final children = <Widget>[];
      for (var i = 0; i < level.regions.length; i++) {
        final region = level.regions[i];
        final path = paths[region.partId]!;
        final rect = path.getBounds().inflate(3);
        if (rect.width <= 0 || rect.height <= 0) continue;
        children.add(Positioned.fromRect(
          rect: rect,
          child: _RegionView(
            key: ValueKey('map-region-${region.partId}'),
            region: region,
            path: path.shift(-rect.topLeft),
            color: region.shape.border == null
                ? mapBorderPalette[i % mapBorderPalette.length]
                : Color(region.shape.border!),
            picture: switch (region.shape.fill) {
              MapFill.none => null,
              MapFill.picture => pictureOf(region),
              MapColorFill() => null,
              _ => region.imagePath,
            },
            playing: region.cells.any(isCurrent),
            onEnter: () => onEnter(region),
            menu: menuFor == null ? null : () => menuFor!(region),
          ),
        ));
      }
      children.add(Positioned.fill(
        child: IgnorePointer(
          child: CustomPaint(
            painter: _LinksPainter(
              level: level,
              paths: paths,
              fit: fit,
              color: Theme.of(context).colorScheme.onSurface,
              labelStyle: Theme.of(context).textTheme.labelSmall!,
              labelBackground: Theme.of(context).colorScheme.surfaceContainerHigh,
            ),
          ),
        ),
      ));
      for (final region in level.regions) {
        children.add(_label(context, region, fit));
      }
      return SizedBox(
        key: const Key('map-canvas'),
        width: width,
        height: height,
        child: Stack(clipBehavior: Clip.none, children: children),
      );
    });
  }

  Widget _label(BuildContext context, MapRegion region, _Fit fit) {
    final theme = Theme.of(context);
    final shape = region.shape;
    final under = shape.isNode && shape.label == null;
    final at = fit.apply(shape.label ?? shape.anchor);
    final top = under ? at.dy + shape.size * fit.scale + 4 : at.dy - 18;
    final onPicture = !under && region.imagePath != null && shape.fill != MapFill.none;
    final shadow = [
      Shadow(
        color: (onPicture ? Colors.black : theme.colorScheme.surface).withValues(alpha: 0.9),
        blurRadius: 4,
      ),
    ];
    final caption = region.entersMap
        ? tr('Map · {0}', [pluralize(region.cells.length, 'song')])
        : pluralize(region.cells.length, 'song');
    return Positioned(
      left: at.dx - MapMetrics.labelWidth / 2,
      top: top,
      width: MapMetrics.labelWidth,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                region.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: onPicture ? Colors.white : theme.colorScheme.onSurface,
                  shadows: shadow,
                ),
              ),
              Text(
                caption,
                textAlign: TextAlign.center,
                maxLines: 1,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: onPicture ? Colors.white70 : theme.colorScheme.onSurfaceVariant,
                  shadows: shadow,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One place: its fill clipped to its shape -- which is also where it can be
/// pointed at and clicked -- and its border over it.
class _RegionView extends StatefulWidget {
  const _RegionView({
    super.key,
    required this.region,
    required this.path,
    required this.color,
    required this.picture,
    required this.playing,
    required this.onEnter,
    required this.menu,
  });

  final MapRegion region;

  /// Its shape, in its own box's pixels.
  final Path path;
  final Color color;
  final String? picture;
  final bool playing;
  final VoidCallback onEnter;
  final List<MenuAction> Function()? menu;

  @override
  State<_RegionView> createState() => _RegionViewState();
}

class _RegionViewState extends State<_RegionView> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final region = widget.region;
    final shape = region.shape;
    final inert = !region.entersMap && region.cells.isEmpty;
    final fillColor = switch (shape.fill) {
      MapColorFill(:final argb) => Color(argb),
      MapFill.none => Colors.transparent,
      _ => Color.alphaBlend(widget.color.withValues(alpha: 0.22), scheme.surfaceContainer),
    };
    final border = widget.playing ? scheme.primary : widget.color;

    return Opacity(
      opacity: inert ? 0.55 : 1,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipPath(
            clipper: _PathClipper(widget.path),
            child: Semantics(
              button: !inert,
              label: '${region.name}, ${pluralize(region.cells.length, 'song')}',
              hint: region.entersMap ? tr('Shows the map inside it') : tr('Opens its songs'),
              child: MouseRegion(
                cursor: inert ? MouseCursor.defer : SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: LongPressMenu(
                  onMenu: widget.menu == null ? null : (at) => showItemMenu(context, at, widget.menu!()),
                  child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: inert ? null : widget.onEnter,
                  onSecondaryTapUp: widget.menu == null
                      ? null
                      : (details) => showItemMenu(context, details.globalPosition, widget.menu!()),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: fillColor),
                      if (widget.picture != null)
                        Artwork(
                          storedPath: widget.picture,
                          borderRadius: 0,
                          fallbackSeed: region.name,
                          fallbackIcon: Icons.landscape_outlined,
                        ),
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 120),
                        opacity: _hover && !inert ? 1 : 0,
                        child: ColoredBox(color: Colors.white.withValues(alpha: 0.12)),
                      ),
                    ],
                  ),
                ),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: CustomPaint(
              painter: _BorderPainter(
                widget.path,
                color: border,
                width: widget.playing || _hover ? 3 : 2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PathClipper extends CustomClipper<Path> {
  const _PathClipper(this.path);
  final Path path;
  @override
  Path getClip(Size size) => path;
  @override
  bool shouldReclip(_PathClipper old) => old.path != path;
}

class _BorderPainter extends CustomPainter {
  _BorderPainter(this.path, {required this.color, required this.width});
  final Path path;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_BorderPainter old) =>
      old.path != path || old.color != color || old.width != width;
}

/// The ways between places: from border to border, dashed for a hidden one,
/// an arrow for one way, the name halfway.
class _LinksPainter extends CustomPainter {
  _LinksPainter({
    required this.level,
    required this.paths,
    required this.fit,
    required this.color,
    required this.labelStyle,
    required this.labelBackground,
  });

  final MapLevel level;
  final Map<int, Path> paths;
  final _Fit fit;
  final Color color;
  final TextStyle labelStyle;
  final Color labelBackground;

  /// Where the line from [inside] towards [outside] leaves [path]; [inside]
  /// itself when it is not in the path (a concave outline's centre can fall
  /// outside it).
  static Offset edge(Path path, Offset inside, Offset outside) {
    if (!path.contains(inside)) return inside;
    var lo = 0.0;
    var hi = 1.0;
    for (var i = 0; i < 18; i++) {
      final mid = (lo + hi) / 2;
      if (path.contains(Offset.lerp(inside, outside, mid)!)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return Offset.lerp(inside, outside, hi)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.75)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (final link in level.links) {
      final from = level.region(link.fromPartId);
      final to = level.region(link.toPartId);
      if (from == null || to == null) continue;
      final a = fit.apply(from.shape.anchor);
      final b = fit.apply(to.shape.anchor);
      final start = edge(paths[from.partId]!, a, b);
      final end = edge(paths[to.partId]!, b, a);
      if ((end - start).distance < 2) continue;
      if (link.dashed) {
        final total = (end - start).distance;
        const dash = 7.0;
        const gap = 5.0;
        for (var d = 0.0; d < total; d += dash + gap) {
          canvas.drawLine(
            Offset.lerp(start, end, d / total)!,
            Offset.lerp(start, end, math.min(d + dash, total) / total)!,
            paint,
          );
        }
      } else {
        canvas.drawLine(start, end, paint);
      }
      if (link.oneWay) {
        final dir = (end - start) / (end - start).distance;
        final normal = Offset(-dir.dy, dir.dx);
        final arrow = Path()
          ..moveTo(end.dx, end.dy)
          ..lineTo((end - dir * 10 + normal * 5).dx, (end - dir * 10 + normal * 5).dy)
          ..lineTo((end - dir * 10 - normal * 5).dx, (end - dir * 10 - normal * 5).dy)
          ..close();
        canvas.drawPath(arrow, Paint()..color = paint.color);
      }
      final label = link.label;
      if (label != null && label.isNotEmpty) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: labelStyle.copyWith(color: color)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 160);
        final mid = Offset.lerp(start, end, 0.5)!;
        final box = Rect.fromCenter(
          center: mid,
          width: painter.width + 10,
          height: painter.height + 4,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(box, const Radius.circular(6)),
          Paint()..color = labelBackground.withValues(alpha: 0.92),
        );
        painter.paint(canvas, box.topLeft + const Offset(5, 2));
      }
    }
  }

  @override
  bool shouldRepaint(_LinksPainter old) =>
      old.level != level || old.fit.scale != fit.scale || old.color != color;
}
