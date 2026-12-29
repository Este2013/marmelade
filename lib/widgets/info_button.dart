import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../l10n/tr.dart';

/// A small button beside a title, for what does not fit in the line under it.
///
/// Opens a dialog with the explanation, and a moving picture of it when there
/// is one worth drawing.
class InfoButton extends StatelessWidget {
  const InfoButton({super.key, required this.title, required this.text, this.scene});

  final String title;
  final String text;
  final InfoScene? scene;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('About "{0}"', [title]),
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 32, height: 32),
    iconSize: 18,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    icon: const Icon(Icons.info_outline),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (scene case final scene?) ...[
                Container(
                  height: 120,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InfoAnimation(scene),
                ),
                const SizedBox(height: 16),
              ],
              Text(text),
            ],
          ),
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Got it'))),
        ],
      ),
    ),
  );
}

/// A setting's title with an [InfoButton] behind it.
class InfoTitle extends StatelessWidget {
  const InfoTitle(this.title, {super.key, required this.text, this.scene, this.style});

  final String title;
  final String text;
  final InfoScene? scene;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: Text(title, style: style)),
      const SizedBox(width: 2),
      InfoButton(title: title, text: text, scene: scene),
    ],
  );
}

/// What an explanation can be shown with.
enum InfoScene {
  /// Things going from one device to another.
  transfer,

  /// Colours turning.
  palette,

  /// Coarse pixels turning fine, and back.
  sharpness,

  /// A drive unplugged, its songs fading until it is back.
  driveAway,

  /// Songs leaving one album for another.
  emptyAlbum,

  /// Bars put in order.
  sorting,

  /// A new version arriving on a device.
  update,
}

class InfoAnimation extends StatefulWidget {
  const InfoAnimation(this.scene, {super.key});

  final InfoScene scene;

  @override
  State<InfoAnimation> createState() => _InfoAnimationState();
}

class _InfoAnimationState extends State<InfoAnimation> with SingleTickerProviderStateMixin {
  late final _time = AnimationController(vsync: this, duration: const Duration(seconds: 4));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Still, for somebody who asked their device for less movement.
    if (MediaQuery.disableAnimationsOf(context)) {
      _time.value = 0.35;
    } else if (!_time.isAnimating) {
      _time.repeat();
    }
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _time,
        builder: (context, _) => Center(
          child: SizedBox(
            width: 240,
            height: 120,
            child: Stack(children: _build(Theme.of(context).colorScheme, _time.value)),
          ),
        ),
      ),
    ),
  );

  /// There and back within one round, resting at both ends.
  static double _thereAndBack(double t) {
    final there = ((t - 0.1) / 0.3).clamp(0.0, 1.0);
    final back = ((t - 0.6) / 0.3).clamp(0.0, 1.0);
    return Curves.easeInOut.transform(there) - Curves.easeInOut.transform(back);
  }

  static Widget _at(double x, double y, IconData icon, double size, Color color, {double opacity = 1}) => Positioned(
    left: x - size / 2,
    top: y - size / 2,
    child: Opacity(
      opacity: opacity.clamp(0.0, 1.0),
      child: Icon(icon, size: size, color: color),
    ),
  );

  List<Widget> _build(ColorScheme scheme, double t) => switch (widget.scene) {
    InfoScene.transfer => [
      _at(36, 60, Icons.computer, 52, scheme.onSurfaceVariant),
      _at(204, 60, Icons.phone_android, 48, scheme.onSurfaceVariant),
      for (final (i, icon) in const [Icons.label_outline, Icons.star_outline, Icons.playlist_play].indexed)
        if ((t + i / 3) % 1 case final at)
          _at(74 + 98 * at, 60 - 26 * math.sin(at * math.pi), icon, 24, scheme.primary, opacity: math.sin(at * math.pi) * 1.6),
    ],
    InfoScene.palette => [
      for (var i = 0; i < 5; i++)
        Positioned(
          left: 22.0 + i * 41,
          top: 42 + 6 * math.sin(t * 2 * math.pi + i),
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: HSLColor.fromAHSL(1, (t * 360 + i * 34) % 360, 0.62, 0.58).toColor(),
            ),
          ),
        ),
    ],
    InfoScene.sharpness => [
      Positioned(
        left: 76,
        top: 16,
        child: CustomPaint(
          size: const Size.square(88),
          painter: _PixelPainter(scheme, 1 - _thereAndBack(t)),
        ),
      ),
    ],
    InfoScene.driveAway => [
      _at(48 - 40 * _thereAndBack(t), 60, Icons.usb, 40, scheme.primary, opacity: 1 - _thereAndBack(t)),
      for (var i = 0; i < 3; i++)
        _at(120.0 + i * 40, 60, Icons.music_note, 34, scheme.onSurface, opacity: 1 - 0.75 * _thereAndBack(t)),
    ],
    InfoScene.emptyAlbum => [
      _at(52, 60, Icons.album_outlined, 60, scheme.onSurfaceVariant, opacity: 1 - 0.6 * Curves.easeIn.transform(t)),
      _at(188, 60, Icons.album, 60, scheme.primary),
      for (var i = 0; i < 3; i++)
        if (((t - i * 0.15) / 0.5).clamp(0.0, 1.0) case final at)
          _at(52 + 136 * at, 60 - 34 * math.sin(at * math.pi), Icons.music_note, 22, scheme.tertiary, opacity: at >= 1 ? 0 : 1),
    ],
    InfoScene.update => [
      _at(120, 66, Icons.smartphone, 88, scheme.onSurfaceVariant),
      _at(120, 20 + 46 * Curves.easeInOut.transform((t / 0.6).clamp(0.0, 1.0)), Icons.arrow_downward, 30, scheme.primary, opacity: t < 0.65 ? math.min(1, t * 6) : 0),
      _at(120, 64, Icons.check_circle, 34, scheme.primary, opacity: math.min((t - 0.65) * 10, (1 - t) * 10)),
    ],
    InfoScene.sorting => [
      for (final (i, height) in const [58.0, 26.0, 78.0, 42.0, 16.0, 68.0].indexed)
        if (const [3, 1, 5, 2, 0, 4][i] case final target)
          Positioned(
            left: 34 + 30 * (i + (target - i) * _thereAndBack(t)),
            bottom: 20,
            child: Container(
              width: 20,
              height: height,
              decoration: BoxDecoration(
                color: Color.lerp(scheme.secondary, scheme.primary, _thereAndBack(t)),
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
    ],
  };
}

/// A small cover drawn in squares, [coarse] from none to very.
class _PixelPainter extends CustomPainter {
  const _PixelPainter(this.scheme, this.coarse);

  final ColorScheme scheme;
  final double coarse;

  @override
  void paint(Canvas canvas, Size size) {
    final cells = (44 - 36 * coarse).round();
    final side = size.width / cells;
    final paint = Paint()..isAntiAlias = false;
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)));
    for (var x = 0; x < cells; x++) {
      for (var y = 0; y < cells; y++) {
        final dx = (x + 0.5) / cells - 0.5, dy = (y + 0.5) / cells - 0.5;
        final far = math.sqrt(dx * dx + dy * dy);
        paint.color = far < 0.1
            ? scheme.surface
            : far < 0.34
                ? scheme.primary
                : Color.lerp(scheme.primaryContainer, scheme.tertiaryContainer, dx + 0.5)!;
        canvas.drawRect(Rect.fromLTWH(x * side, y * side, side + 0.5, side + 0.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PixelPainter old) => old.coarse != coarse || old.scheme != scheme;
}
