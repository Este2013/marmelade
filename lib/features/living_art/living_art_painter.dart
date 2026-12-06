import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'living_art_geometry.dart';
import 'living_art_models.dart';

/// Composites one frame of the effect over [analysis]'s source image.
///
/// Everything here reads normalised (0..1) blob/ray coordinates out of
/// [analysis] and maps them through [coverFit] onto whatever `size` it is
/// actually asked to paint at, so the same [LivingArtAnalysis] draws
/// correctly whether the canvas is a thumbnail or the whole lab screen.
class LivingArtPainter extends CustomPainter {
  LivingArtPainter({
    required this.analysis,
    required this.t,
    required this.audio,
    required this.visibleLayers,
    required this.showDebugOverlay,
  });

  final LivingArtAnalysis analysis;

  /// Seconds since the painter's own clock started. Deliberately not wall
  /// time: pausing the lab has to actually freeze the animation, not just
  /// stop repainting it while time keeps moving underneath.
  final double t;

  final LivingArtAudio audio;
  final Set<LivingArtLayer> visibleLayers;
  final bool showDebugOverlay;

  bool _shows(LivingArtLayer layer) => visibleLayers.contains(layer);

  @override
  void paint(Canvas canvas, Size size) {
    final imageSize = Size(
      analysis.full.width.toDouble(),
      analysis.full.height.toDouble(),
    );
    final fit = coverFit(imageSize, size);
    final imageRect = Offset.zero & imageSize;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    if (_shows(LivingArtLayer.parallax)) {
      _paintParallax(canvas, fit, imageRect);
    } else {
      canvas.drawImageRect(
        analysis.full,
        imageRect,
        fit,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    if (_shows(LivingArtLayer.particles) || _shows(LivingArtLayer.highlights)) {
      _paintBlobs(canvas, fit);
    }

    if (_shows(LivingArtLayer.rays)) {
      _paintRays(canvas, fit);
    }

    if (showDebugOverlay) {
      final workingRect = Offset.zero & analysis.workingSize;
      if (_shows(LivingArtLayer.foregroundMask)) {
        _tintMask(canvas, fit, workingRect, analysis.foregroundMask, const Color(0x6633CC33));
      }
      if (_shows(LivingArtLayer.textMask)) {
        _tintMask(canvas, fit, workingRect, analysis.textMask, const Color(0x66FFCC00));
      }
      _paintDebugMarkers(canvas, fit);
    }

    canvas.restore();
  }

  /// Slides a masked, slightly displaced copy of the same image over a
  /// static copy of it -- not true depth parallax (nothing here estimates
  /// depth), but close enough to read as "the foreground is swaying against
  /// the background" at the small amplitude this uses. The displaced copy
  /// is the *same* picture, so there is no hole at the edge of the mask to
  /// fill in the first place.
  void _paintParallax(Canvas canvas, Rect fit, Rect imageRect) {
    final sway = Offset(
      math.sin(t * 0.25) * fit.width * 0.012 * (1 + audio.bass * 0.6),
      math.cos(t * 0.19) * fit.height * 0.009 * (1 + audio.bass * 0.6),
    );
    final workingRect = Offset.zero & analysis.workingSize;
    final paint = Paint()..filterQuality = FilterQuality.medium;

    canvas.drawImageRect(analysis.full, imageRect, fit, paint);

    final margin = math.max(fit.width, fit.height) * 0.05;
    canvas.saveLayer(fit.inflate(margin), Paint());
    canvas.drawImageRect(analysis.full, imageRect, fit.shift(sway), paint);
    canvas.drawImageRect(
      analysis.foregroundMask,
      workingRect,
      fit,
      Paint()..blendMode = BlendMode.dstIn,
    );
    canvas.restore();
  }

  /// Particles drift further and faster than highlights, which mostly just
  /// shimmer in place -- a petal and the shine on a cheek are not the same
  /// kind of motion. A particle's old spot is patched with the blurred fill
  /// plate first; a highlight never moves far enough to need that.
  void _paintBlobs(Canvas canvas, Rect fit) {
    final minWorking = math.min(analysis.workingSize.width, analysis.workingSize.height);
    final uniformScale = fit.width / analysis.workingSize.width;
    final workingRect = Offset.zero & analysis.workingSize;

    for (final blob in analysis.blobs) {
      if (blob.isHighlight && !_shows(LivingArtLayer.highlights)) continue;
      if (!blob.isHighlight && !_shows(LivingArtLayer.particles)) continue;

      final basePos = Offset(
        fit.left + blob.center.dx * fit.width,
        fit.top + blob.center.dy * fit.height,
      );
      final radiusPx = blob.radius * minWorking * uniformScale;

      // Two incommensurate sines rather than one: a single sine wanders in
      // a perfect circle, which reads as mechanical the moment you notice
      // it. The seed-derived phase keeps neighbouring blobs from moving in
      // lockstep with each other.
      final phase = blob.seed * 2.399963; // golden-angle spacing
      final speed = blob.isHighlight ? 1.6 : 0.6;
      final ampBoost = 1 + audio.pulse * 0.8 + audio.bass * 0.4;
      final amp = radiusPx * (blob.isHighlight ? 0.5 : 1.8) * ampBoost;
      final dx = (math.sin(t * speed + phase) * 0.6 +
              math.sin(t * speed * 0.53 + phase * 1.7) * 0.4) *
          amp;
      final dy = (math.cos(t * speed * 0.8 + phase * 1.3) * 0.6 +
              math.sin(t * speed * 0.31 + phase) * 0.4) *
          amp;
      final pos = basePos + Offset(dx, dy);

      if (!blob.isHighlight) {
        final fillRadius = radiusPx * 2.4;
        canvas.save();
        canvas.clipPath(Path()..addOval(Rect.fromCircle(center: basePos, radius: fillRadius)));
        canvas.drawImageRect(
          analysis.blurredFill,
          workingRect,
          fit,
          Paint()..filterQuality = FilterQuality.medium,
        );
        canvas.restore();
      }

      final shimmer = blob.isHighlight
          ? 0.55 + 0.45 * math.sin(t * (3 + audio.treble * 6) + phase)
          : 0.7 + 0.3 * math.sin(t * 2.2 + phase);
      final opacity = (shimmer * (0.6 + audio.pulse * 0.4)).clamp(0.0, 1.0);
      final glowRadius = radiusPx * (blob.isHighlight ? 2.4 : 1.7);

      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            blob.color.withValues(alpha: opacity),
            blob.color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: pos, radius: glowRadius));
      canvas.drawCircle(pos, glowRadius, paint);
    }
  }

  /// Rays never move spatially -- only their intensity, length and a slight
  /// angular wobble animate -- since there is nothing underneath them to
  /// reveal if they actually travelled, and additive brightness does not
  /// need a hole filled in either way.
  void _paintRays(Canvas canvas, Rect fit) {
    final minWorking = math.min(analysis.workingSize.width, analysis.workingSize.height);
    final uniformScale = fit.width / analysis.workingSize.width;

    for (final ray in analysis.rays) {
      final origin = Offset(
        fit.left + ray.origin.dx * fit.width,
        fit.top + ray.origin.dy * fit.height,
      );
      final lengthPx = ray.length * minWorking * uniformScale;
      final phase = ray.seed * 1.90211;
      final flicker = 0.5 + 0.5 * math.sin(t * (2 + ray.seed % 5) + phase);
      final boost = (1 + audio.bass * 1.2 + audio.pulse * 1.6).clamp(0.3, 3.0);
      final wobble = math.sin(t * 0.7 + phase) * 0.06;
      final angle = ray.angle + wobble;
      final reach = lengthPx * (0.7 + 0.3 * boost).clamp(0.4, 2.2);

      final dir = Offset(math.cos(angle), math.sin(angle));
      final end = origin + dir * reach;
      final perp = Offset(-dir.dy, dir.dx) * (reach * 0.12);

      final path = Path()
        ..moveTo(origin.dx - perp.dx, origin.dy - perp.dy)
        ..lineTo(end.dx, end.dy)
        ..lineTo(origin.dx + perp.dx, origin.dy + perp.dy)
        ..close();

      final opacity = (ray.intensity * flicker * boost * 0.5).clamp(0.0, 0.85);
      final paint = Paint()
        ..color = Colors.white.withValues(alpha: opacity)
        ..blendMode = BlendMode.plus;
      canvas.drawPath(path, paint);
    }
  }

  void _tintMask(Canvas canvas, Rect fit, Rect workingRect, ui.Image mask, Color tint) {
    canvas.drawImageRect(
      mask,
      workingRect,
      fit,
      Paint()..colorFilter = ColorFilter.mode(tint, BlendMode.srcIn),
    );
  }

  void _paintDebugMarkers(Canvas canvas, Rect fit) {
    final minWorking = math.min(analysis.workingSize.width, analysis.workingSize.height);
    final uniformScale = fit.width / analysis.workingSize.width;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final blob in analysis.blobs) {
      final show = blob.isHighlight ? _shows(LivingArtLayer.highlights) : _shows(LivingArtLayer.particles);
      if (!show) continue;
      final pos = Offset(
        fit.left + blob.center.dx * fit.width,
        fit.top + blob.center.dy * fit.height,
      );
      final r = blob.radius * minWorking * uniformScale;
      paint.color = blob.isHighlight ? Colors.pinkAccent : Colors.cyanAccent;
      canvas.drawCircle(pos, math.max(3, r), paint);
    }

    if (_shows(LivingArtLayer.rays)) {
      paint.color = Colors.yellowAccent;
      for (final ray in analysis.rays) {
        final origin = Offset(
          fit.left + ray.origin.dx * fit.width,
          fit.top + ray.origin.dy * fit.height,
        );
        final len = ray.length * minWorking * uniformScale;
        final end = origin + Offset(math.cos(ray.angle), math.sin(ray.angle)) * len;
        canvas.drawLine(origin, end, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant LivingArtPainter oldDelegate) =>
      oldDelegate.analysis != analysis ||
      oldDelegate.t != t ||
      oldDelegate.audio != audio ||
      oldDelegate.showDebugOverlay != showDebugOverlay ||
      !_setEquals(oldDelegate.visibleLayers, visibleLayers);

  static bool _setEquals(Set<LivingArtLayer> a, Set<LivingArtLayer> b) =>
      a.length == b.length && a.containsAll(b);
}
