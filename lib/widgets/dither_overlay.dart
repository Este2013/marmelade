import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A faint grain that breaks up colour banding in a heavily blurred image.
///
/// [ArtworkBackdrop] decodes its source at a tiny size before blurring it to
/// a smear, which is cheap but leaves the blur very little real colour
/// variation to work with -- a mostly one-colour cover can come out as
/// visible stepped bands instead of a smooth gradient, because the blur is
/// still rounding to 8 bits per channel and a flat source rounds the same
/// way everywhere. A little per-pixel noise, blended in at low strength,
/// randomises where each band's rounding actually lands, which reads as
/// smooth again without visibly changing the colour -- the same trick as
/// film grain over a gradient, or dithering before quantising an image.
class DitherOverlay extends StatelessWidget {
  const DitherOverlay({super.key, this.strength = 1});

  /// How strongly the noise shows through, from 0 (off) to 1 (full).
  ///
  /// A plain constructor parameter rather than reading a provider directly:
  /// this widget has no opinion on where the value comes from, so a caller
  /// with nothing to tune can just omit it and get the original strength.
  final double strength;

  /// One tile of noise, generated once and shared by every instance: it
  /// tiles seamlessly at any size, and nobody can tell a shared tile from a
  /// freshly generated one when it is this fine-grained.
  static Future<ui.Image>? _tile;

  static Future<ui.Image> _loadTile() => _tile ??= _generate();

  static Future<ui.Image> _generate() {
    const size = 64;
    // Centred on mid-grey with a narrow spread: a small nudge darker or
    // lighter rather than visible static.
    final random = Random(7);
    final bytes = Uint8List(size * size * 4);
    for (var i = 0; i < size * size; i++) {
      final value = 128 + random.nextInt(29) - 14;
      final offset = i * 4;
      bytes[offset] = value;
      bytes[offset + 1] = value;
      bytes[offset + 2] = value;
      bytes[offset + 3] = 255;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      bytes,
      size,
      size,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ui.Image>(
      future: _loadTile(),
      builder: (context, snapshot) {
        final image = snapshot.data;
        // Absent until the tile decodes, rather than an empty box held for
        // it: this paints nothing meaningful on its own, so there is no
        // layout to reserve.
        if (image == null || strength <= 0) return const SizedBox.shrink();
        return Positioned.fill(
          child: CustomPaint(painter: _NoisePainter(image, strength.clamp(0, 1))),
        );
      },
    );
  }
}

/// Lays the tile side by side over what is there.
///
/// Tile by tile, because the obvious way, a repeating [ui.ImageShader], costs
/// gigabytes here. Measured on Windows, in a window of 3470 by 2181 pixels: an
/// album page took 2.9 GB of graphics memory with it, which climbed while the
/// page moved in and was not given back after it was left. Drawn like this, the
/// grain takes no more than drawing nothing. A blend mode or an opacity around
/// it made no difference either way, and neither shows.
class _NoisePainter extends CustomPainter {
  const _NoisePainter(this.image, this.strength);

  final ui.Image image;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final side = image.width.toDouble();
    final tile = Rect.fromLTWH(0, 0, side, side);
    final places = [
      for (var y = 0.0; y < size.height; y += side)
        for (var x = 0.0; x < size.width; x += side) RSTransform(1, 0, x, y),
    ];
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawAtlas(
      image,
      places,
      List.filled(places.length, tile),
      null,
      null,
      null,
      Paint()..color = Color.fromRGBO(0, 0, 0, strength),
    );
    canvas.restore();
  }

  // The tile never changes after it first decodes.
  @override
  bool shouldRepaint(covariant _NoisePainter oldDelegate) => strength != oldDelegate.strength;
}
