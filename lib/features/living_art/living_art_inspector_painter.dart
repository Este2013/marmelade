import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'living_art_geometry.dart';
import 'living_art_models.dart';

/// Draws the source image plus, on request, the segmentation's own opinion
/// of itself: [showRegionOverlay] tints every region by its `z` level with a
/// dark outline between neighbours, and [isolationMask] (built outside this
/// painter, since it depends on the lab's own selection state rather than
/// on the picture) dims everything that mask does not cover, so picking one
/// region or a `z` range reads as "this, and only this" rather than another
/// tint layered on top of the others.
class LivingArtInspectorPainter extends CustomPainter {
  LivingArtInspectorPainter({
    required this.analysis,
    required this.showRegionOverlay,
    required this.isolationMask,
  });

  final LivingArtAnalysis analysis;
  final bool showRegionOverlay;

  /// Opaque wherever a pixel's region is part of the current selection,
  /// transparent elsewhere. Null means no selection is active at all --
  /// nothing is dimmed.
  final ui.Image? isolationMask;

  @override
  void paint(Canvas canvas, Size size) {
    final imageSize = Size(analysis.full.width.toDouble(), analysis.full.height.toDouble());
    final fit = coverFit(imageSize, size);
    final imageRect = Offset.zero & imageSize;
    final workingRect = Offset.zero & analysis.workingSize;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    canvas.drawImageRect(analysis.full, imageRect, fit, Paint()..filterQuality = FilterQuality.medium);

    if (showRegionOverlay) {
      canvas.drawImageRect(analysis.regionOverlay, workingRect, fit, Paint());
    }

    final mask = isolationMask;
    if (mask != null) {
      final margin = math.max(fit.width, fit.height) * 0.05;
      canvas.saveLayer(fit.inflate(margin), Paint());
      canvas.drawRect(fit, Paint()..color = const Color(0xBF000000));
      // dstOut: keeps the dark layer just drawn wherever the mask is
      // transparent, and removes it (revealing the image beneath) wherever
      // the mask is opaque -- the selection reads as "lit", not "tinted".
      canvas.drawImageRect(mask, workingRect, fit, Paint()..blendMode = BlendMode.dstOut);
      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LivingArtInspectorPainter oldDelegate) =>
      oldDelegate.analysis != analysis ||
      oldDelegate.showRegionOverlay != showRegionOverlay ||
      oldDelegate.isolationMask != isolationMask;
}
