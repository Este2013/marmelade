import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'living_art_models.dart';

/// Every knob the detectors take, bundled as a record rather than a class --
/// records compare by value, which is exactly what a `FutureProvider.family`
/// key needs to know "the same picture with the same settings already has an
/// answer" without writing `==`/`hashCode` by hand.
typedef LivingArtSettings = ({
  int workingDim,
  double blobContrastThreshold,
  double blobMinBrightness,
  double particleMaxRadius,
  double highlightMaxRadius,
  int maxBlobs,
  double rayThreshold,
  // Region segmentation, for the object inspector.
  double regionColorThreshold,
  double minRegionAreaFraction,
  int maxRegions,
  double mergeColorThreshold,
});

const defaultLivingArtSettings = (
  workingDim: 320,
  blobContrastThreshold: 0.16,
  blobMinBrightness: 0.5,
  particleMaxRadius: 0.012,
  highlightMaxRadius: 0.05,
  maxBlobs: 40,
  rayThreshold: 0.3,
  regionColorThreshold: 36.0,
  minRegionAreaFraction: 0.0015,
  maxRegions: 120,
  // Deliberately more lenient than regionColorThreshold: growing already
  // only ever put two colours this far apart into different regions in the
  // first place, so anything within reach of this is "basically the same
  // colour, drifted a bit further" -- a gradient's own next step -- not "a
  // real edge". A small region whose every neighbour is further than this
  // is left alone instead of merged away regardless of size: that is what
  // keeps a logo or a line of title text from being swallowed into the
  // picture behind it just for being small.
  mergeColorThreshold: 64.0,
);

/// Decodes [file] and runs every detector over it.
///
/// The number-crunching in between the `dart:ui` calls (blur, flood fill,
/// blob/ray/mask detection) runs right here rather than on a worker isolate.
/// It was tried: `Isolate.run` never completes inside a `testWidgets` body on
/// this toolchain -- confirmed down to a bare `Isolate.run(() => 1 + 1)`
/// hanging forever, nothing specific to this code -- which would have meant
/// either leaving every detector untested or branching this function's own
/// behaviour between test and release, neither of which is worth paying for
/// a one-time hitch at 320px. If that hitch turns out to actually bother
/// anyone using the lab, revisit it then -- just not through `Isolate.run`.
Future<LivingArtAnalysis> analyzeImage(
  File file, {
  LivingArtSettings settings = defaultLivingArtSettings,
}) async {
  final bytes = await file.readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final full = frame.image;

  final working = _fitWithin(full.width, full.height, settings.workingDim);
  final w = working.$1;
  final h = working.$2;
  final workingImage = await _drawScaled(full, w, h);
  final workingBytes = await workingImage.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  final pixels = workingBytes!.buffer.asUint8List();

  final crunched = _crunch(pixels, w, h, settings);

  final blurredFill = await _drawBlurredFill(workingImage, w, h);
  final foregroundMask = await _maskToImage(crunched.foregroundAlpha, w, h);
  final textMask = await _maskToImage(crunched.textAlpha, w, h);
  final regionOverlay = await _rgbaToImage(
    _buildRegionOverlayRgba(crunched.regions, crunched.regionIdAt, w, h),
    w,
    h,
  );
  workingImage.dispose();

  return LivingArtAnalysis(
    full: full,
    blurredFill: blurredFill,
    foregroundMask: foregroundMask,
    textMask: textMask,
    blobs: crunched.blobs,
    rays: crunched.rays,
    workingSize: ui.Size(w.toDouble(), h.toDouble()),
    regions: crunched.regions,
    regionIdAt: crunched.regionIdAt,
    maxZ: crunched.maxZ,
    regionOverlay: regionOverlay,
  );
}

/// Builds the isolation mask for the object inspector: opaque wherever a
/// pixel's region matches the given filter, transparent everywhere else.
/// Exactly one of [regionId] or the `zMin`/`zMax` pair should be given;
/// giving neither returns a fully transparent mask (nothing isolated).
///
/// A separate function rather than part of [LivingArtAnalysis] itself: the
/// selection this depends on belongs to the lab screen's own UI state, not
/// to the picture's analysis, and the lab screen re-derives this through
/// its own provider whenever that selection changes rather than once
/// up front.
Future<ui.Image> buildIsolationMask(
  LivingArtAnalysis analysis, {
  int? regionId,
  int? zMin,
  int? zMax,
}) {
  final w = analysis.workingSize.width.round();
  final h = analysis.workingSize.height.round();
  final zById = <int, int>{for (final region in analysis.regions) region.id: region.z};
  final alpha = Uint8List(w * h);
  for (var i = 0; i < w * h; i++) {
    final id = analysis.regionIdAt[i];
    final matches = regionId != null
        ? id == regionId
        : (zMin != null && zMax != null && (zById[id] ?? 0) >= zMin && (zById[id] ?? 0) <= zMax);
    if (matches) alpha[i] = 255;
  }
  return _maskToImage(alpha, w, h);
}

/// What the worker isolate hands back -- everything that is not itself a
/// `dart:ui` object, which cannot cross an isolate boundary.
class _Crunched {
  const _Crunched({
    required this.blobs,
    required this.rays,
    required this.foregroundAlpha,
    required this.textAlpha,
    required this.regions,
    required this.regionIdAt,
    required this.maxZ,
  });

  final List<LivingArtBlob> blobs;
  final List<LivingArtRay> rays;
  final Uint8List foregroundAlpha;
  final Uint8List textAlpha;
  final List<LivingArtRegion> regions;
  final Uint32List regionIdAt;
  final int maxZ;
}

_Crunched _crunch(Uint8List pixels, int w, int h, LivingArtSettings settings) {
  final luminance = _computeLuminance(pixels, w, h);
  final localAvg = _boxBlur(luminance, w, h, radius: math.max(2, w ~/ 40));

  final blobs = _detectBlobs(pixels, luminance, localAvg, w, h, settings);
  final rays = _detectRays(luminance, localAvg, w, h, blobs, settings);
  final foregroundAlpha = _detectForeground(pixels, w, h);
  final textAlpha = _detectText(luminance, w, h);
  final segmentation = _segmentIntoRegions(pixels, w, h, settings);

  return _Crunched(
    blobs: blobs,
    rays: rays,
    foregroundAlpha: foregroundAlpha,
    textAlpha: textAlpha,
    regions: segmentation.regions,
    regionIdAt: segmentation.labels,
    maxZ: segmentation.maxZ,
  );
}

// ---------------------------------------------------------------------------
// dart:ui plumbing: decode, rescale, mask-to-image, the blurred fill plate.
// ---------------------------------------------------------------------------

/// The working resolution: longer side capped at [maxDim], short side kept
/// proportional and at least 1px.
(int, int) _fitWithin(int width, int height, int maxDim) {
  if (width <= 0 || height <= 0) return (1, 1);
  if (width <= maxDim && height <= maxDim) return (width, height);
  final scale = maxDim / math.max(width, height);
  return (
    math.max(1, (width * scale).round()),
    math.max(1, (height * scale).round()),
  );
}

Future<ui.Image> _drawScaled(ui.Image src, int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  canvas.drawImageRect(
    src,
    ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    paint,
  );
  return recorder.endRecording().toImage(w, h);
}

/// A cheap stand-in for what a vacated particle spot should show: no real
/// inpainting, just the same image minified far enough that Skia's own
/// downscale filter averages each small patch into its surroundings, then
/// stretched back up so the blur matches the canvas it will be drawn on.
/// Good enough for "continue the nearby gradient or flat colour" over the
/// small area a sparkle actually covers; nowhere near good enough for
/// anything the size of an object, which is exactly why the parallax layer
/// below never needs this at all -- it slides a masked copy of the *same*
/// image rather than cutting one out of it.
Future<ui.Image> _drawBlurredFill(ui.Image working, int w, int h) async {
  final tiny = math.max(4, w ~/ 16);
  final tinyH = math.max(4, (h * tiny / w).round());
  final down = await _drawScaled(working, tiny, tinyH);
  final backUp = await _drawScaled(down, w, h);
  down.dispose();
  return backUp;
}

/// Wraps an 8-bit alpha buffer as a plain white image carrying it as alpha,
/// so the painter can tint it any colour with a `BlendMode.dstIn` paint, or
/// use it directly as the mask in a `saveLayer`.
Future<ui.Image> _maskToImage(Uint8List alpha, int w, int h) {
  final rgba = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    rgba[i * 4] = 255;
    rgba[i * 4 + 1] = 255;
    rgba[i * 4 + 2] = 255;
    rgba[i * 4 + 3] = alpha[i];
  }
  return _rgbaToImage(rgba, w, h);
}

Future<ui.Image> _rgbaToImage(Uint8List rgba, int w, int h) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, completer.complete);
  return completer.future;
}

/// A handful of visually distinct colours, cycled by `z % length` rather
/// than computed from an HSL rotation -- this file stays plain `dart:ui`,
/// with no dependency on Flutter's own colour/theme machinery, and a fixed
/// categorical palette reads as distinct regions more reliably than an
/// evenly-spaced hue rotation does once two adjacent z levels land on
/// similar hues by chance.
const _zPalette = [
  (0xE6, 0x3B, 0x3B),
  (0x3B, 0x82, 0xE6),
  (0x3B, 0xC9, 0x6B),
  (0xE6, 0xC7, 0x3B),
  (0xB0, 0x3B, 0xE6),
  (0xE6, 0x8A, 0x3B),
  (0x3B, 0xE6, 0xE0),
  (0xE6, 0x3B, 0xA6),
];

/// Tints every pixel by its region's `z` level and darkens the boundary
/// between two differently-labelled neighbours, so the segmentation itself
/// -- not yet which region is selected -- is something to look at directly.
Uint8List _buildRegionOverlayRgba(
  List<LivingArtRegion> regions,
  Uint32List regionIdAt,
  int w,
  int h,
) {
  final zById = <int, int>{for (final region in regions) region.id: region.z};
  final rgba = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final id = regionIdAt[i];
      final isBoundary = (x + 1 < w && regionIdAt[i + 1] != id) || (y + 1 < h && regionIdAt[i + w] != id);
      if (isBoundary) {
        rgba[i * 4] = 10;
        rgba[i * 4 + 1] = 10;
        rgba[i * 4 + 2] = 10;
        rgba[i * 4 + 3] = 235;
      } else {
        final (r, g, b) = _zPalette[(zById[id] ?? 0) % _zPalette.length];
        rgba[i * 4] = r;
        rgba[i * 4 + 1] = g;
        rgba[i * 4 + 2] = b;
        rgba[i * 4 + 3] = 110;
      }
    }
  }
  return rgba;
}

// ---------------------------------------------------------------------------
// Pure number-crunching -- everything below runs on the worker isolate.
// ---------------------------------------------------------------------------

Float32List _computeLuminance(Uint8List rgba, int w, int h) {
  final out = Float32List(w * h);
  for (var i = 0; i < w * h; i++) {
    final r = rgba[i * 4];
    final g = rgba[i * 4 + 1];
    final b = rgba[i * 4 + 2];
    final a = rgba[i * 4 + 3];
    out[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255 * (a / 255);
  }
  return out;
}

/// Separable box blur -- two 1D passes rather than one 2D convolution, since
/// the cost of a radius-r box in one dimension is O(n) with a sliding sum
/// either way, and doing it twice is still far cheaper than O(n * r^2).
Float32List _boxBlur(Float32List src, int w, int h, {required int radius}) {
  final horizontal = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var sum = 0.0;
    var count = 0;
    for (var x = -radius; x <= radius; x++) {
      if (x >= 0 && x < w) {
        sum += src[row + x];
        count++;
      }
    }
    horizontal[row] = sum / count;
    for (var x = 1; x < w; x++) {
      final enters = x + radius;
      final leaves = x - radius - 1;
      if (enters < w) {
        sum += src[row + enters];
        count++;
      }
      if (leaves >= 0) {
        sum -= src[row + leaves];
        count--;
      }
      horizontal[row + x] = sum / count;
    }
  }

  final out = Float32List(w * h);
  for (var x = 0; x < w; x++) {
    var sum = 0.0;
    var count = 0;
    for (var y = -radius; y <= radius; y++) {
      if (y >= 0 && y < h) {
        sum += horizontal[y * w + x];
        count++;
      }
    }
    out[x] = sum / count;
    for (var y = 1; y < h; y++) {
      final enters = y + radius;
      final leaves = y - radius - 1;
      if (enters < h) {
        sum += horizontal[enters * w + x];
        count++;
      }
      if (leaves >= 0) {
        sum -= horizontal[leaves * w + x];
        count--;
      }
      out[y * w + x] = sum / count;
    }
  }
  return out;
}

/// Bright, small, and standing out from its own neighbourhood -- a particle,
/// a highlight, or (above [LivingArtSettings.highlightMaxRadius]) just a
/// well-lit patch of the picture, which is discarded rather than mislabeled.
List<LivingArtBlob> _detectBlobs(
  Uint8List rgba,
  Float32List luminance,
  Float32List localAvg,
  int w,
  int h,
  LivingArtSettings settings,
) {
  final visited = Uint8List(w * h);
  final candidates = <LivingArtBlob>[];
  final minDim = math.min(w, h).toDouble();
  final maxPixels = (w * h * 0.02).round();

  for (var start = 0; start < w * h; start++) {
    if (visited[start] != 0) continue;
    final bright = luminance[start] - localAvg[start] > settings.blobContrastThreshold &&
        luminance[start] > settings.blobMinBrightness;
    if (!bright) {
      visited[start] = 1;
      continue;
    }

    // Flood fill this component, iteratively -- a recursive version would
    // blow the stack on anything larger than a few hundred pixels.
    final stack = <int>[start];
    visited[start] = 1;
    var count = 0;
    var sumX = 0.0, sumY = 0.0, sumR = 0.0, sumG = 0.0, sumB = 0.0;
    var peak = 0.0;

    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      final x = i % w;
      final y = i ~/ w;
      count++;
      sumX += x;
      sumY += y;
      sumR += rgba[i * 4];
      sumG += rgba[i * 4 + 1];
      sumB += rgba[i * 4 + 2];
      if (luminance[i] > peak) peak = luminance[i];

      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
        final ni = ny * w + nx;
        if (visited[ni] != 0) continue;
        final nBright = luminance[ni] - localAvg[ni] > settings.blobContrastThreshold &&
            luminance[ni] > settings.blobMinBrightness;
        visited[ni] = 1;
        if (nBright) stack.add(ni);
      }
      if (count > maxPixels) break; // Already too big to be a blob; bail out.
    }

    if (count < 2 || count > maxPixels) continue;
    final radius = math.sqrt(count / math.pi) / minDim;
    final isHighlight = radius > settings.particleMaxRadius;
    if (radius > settings.highlightMaxRadius) continue;

    candidates.add(
      LivingArtBlob(
        center: ui.Offset(sumX / count / w, sumY / count / h),
        radius: radius,
        brightness: peak,
        color: ui.Color.fromARGB(
          255,
          (sumR / count).round(),
          (sumG / count).round(),
          (sumB / count).round(),
        ),
        isHighlight: isHighlight,
        seed: candidates.length,
      ),
    );
  }

  candidates.sort((a, b) => b.brightness.compareTo(a.brightness));
  return candidates.take(settings.maxBlobs).toList(growable: false);
}

/// Marches outward from the strongest highlight along a ring of angles,
/// keeping the ones where brightness stays elevated over the local
/// background for a meaningful distance. The weakest detector of the set on
/// purpose: nothing here distinguishes a drawn sunburst from a smooth
/// gradient that merely happens to brighten outward, which is why rays are
/// never folded into another layer's toggle.
List<LivingArtRay> _detectRays(
  Float32List luminance,
  Float32List localAvg,
  int w,
  int h,
  List<LivingArtBlob> blobs,
  LivingArtSettings settings,
) {
  if (blobs.isEmpty) return const [];
  final minDim = math.min(w, h).toDouble();
  final origins = blobs.take(2);
  final rays = <LivingArtRay>[];

  double sampleLuma(double x, double y) {
    final xi = x.round().clamp(0, w - 1);
    final yi = y.round().clamp(0, h - 1);
    return luminance[yi * w + xi];
  }

  double sampleAvg(double x, double y) {
    final xi = x.round().clamp(0, w - 1);
    final yi = y.round().clamp(0, h - 1);
    return localAvg[yi * w + xi];
  }

  for (final origin in origins) {
    final ox = origin.center.dx * w;
    final oy = origin.center.dy * h;
    final maxLen = minDim * 0.4;
    const steps = 18;
    const angleCount = 24;

    final scored = <(double angle, double score, double length)>[];
    for (var a = 0; a < angleCount; a++) {
      final angle = a / angleCount * 2 * math.pi;
      final dx = math.cos(angle);
      final dy = math.sin(angle);
      var score = 0.0;
      var length = 0.0;
      var misses = 0;
      for (var s = 1; s <= steps; s++) {
        final dist = s / steps * maxLen;
        final px = ox + dx * dist;
        final py = oy + dy * dist;
        if (px < 0 || px >= w || py < 0 || py >= h) break;
        final excess = sampleLuma(px, py) - sampleAvg(px, py);
        if (excess > 0.05) {
          score += excess;
          length = dist;
          misses = 0;
        } else if (++misses > 3) {
          break;
        }
      }
      if (length > 0) scored.add((angle, score / steps, length));
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final kept = <(double, double, double)>[];
    for (final candidate in scored) {
      if (candidate.$2 < settings.rayThreshold * 0.3) break;
      final tooClose = kept.any(
        (k) => (k.$1 - candidate.$1).abs() < 0.3 || (k.$1 - candidate.$1).abs() > 2 * math.pi - 0.3,
      );
      if (!tooClose) kept.add(candidate);
      if (kept.length >= 8) break;
    }

    for (final (angle, score, length) in kept) {
      rays.add(
        LivingArtRay(
          origin: ui.Offset(origin.center.dx, origin.center.dy),
          angle: angle,
          length: length / minDim,
          intensity: score.clamp(0.0, 1.0),
          seed: rays.length,
        ),
      );
    }
  }
  return rays;
}

/// A poor man's magic wand: average colour over a coarse grid, flood fill
/// from every border cell through cells of a similar colour, and call
/// whatever that reaches "background". Nothing here looks at *shape*, so a
/// uniform foreground touching the frame's edge reads as background too --
/// the honest failure mode of assuming the background is what the border
/// looks like, rather than running an actual segmentation model.
Uint8List _detectForeground(Uint8List rgba, int w, int h) {
  const cell = 8;
  final gw = math.max(1, w ~/ cell);
  final gh = math.max(1, h ~/ cell);
  final gr = Float32List(gw * gh);
  final gg = Float32List(gw * gh);
  final gb = Float32List(gw * gh);

  for (var gy = 0; gy < gh; gy++) {
    for (var gx = 0; gx < gw; gx++) {
      var sr = 0.0, sg = 0.0, sb = 0.0, n = 0;
      for (var y = gy * cell; y < math.min(h, (gy + 1) * cell); y++) {
        for (var x = gx * cell; x < math.min(w, (gx + 1) * cell); x++) {
          final i = (y * w + x) * 4;
          sr += rgba[i];
          sg += rgba[i + 1];
          sb += rgba[i + 2];
          n++;
        }
      }
      final gi = gy * gw + gx;
      gr[gi] = n == 0 ? 0 : sr / n;
      gg[gi] = n == 0 ? 0 : sg / n;
      gb[gi] = n == 0 ? 0 : sb / n;
    }
  }

  final isBackground = Uint8List(gw * gh);
  final visited = Uint8List(gw * gh);
  const threshold = 26.0;
  final stack = <int>[];
  for (var gx = 0; gx < gw; gx++) {
    stack..add(gx)..add((gh - 1) * gw + gx);
  }
  for (var gy = 0; gy < gh; gy++) {
    stack..add(gy * gw)..add(gy * gw + gw - 1);
  }

  while (stack.isNotEmpty) {
    final i = stack.removeLast();
    if (visited[i] != 0) continue;
    visited[i] = 1;
    isBackground[i] = 1;
    final x = i % gw, y = i ~/ gw;
    for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
      final nx = x + dx, ny = y + dy;
      if (nx < 0 || nx >= gw || ny < 0 || ny >= gh) continue;
      final ni = ny * gw + nx;
      if (visited[ni] != 0) continue;
      final dist = (gr[ni] - gr[i]).abs() + (gg[ni] - gg[i]).abs() + (gb[ni] - gb[i]).abs();
      if (dist < threshold * 3) stack.add(ni);
    }
  }

  // Upscale to working resolution, foreground = opaque.
  final alpha = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final gx = (x / cell).floor().clamp(0, gw - 1);
      final gy = (y / cell).floor().clamp(0, gh - 1);
      alpha[y * w + x] = isBackground[gy * gw + gx] == 1 ? 0 : 255;
    }
  }
  return _softenMask(alpha, w, h, radius: cell ~/ 2);
}

/// Flags tiles with a lot of fine, high-contrast detail -- the texture a run
/// of small glyphs makes -- so every other layer can leave them alone. Also
/// flags busy non-text texture (hair, woven fabric) for the same reason a
/// smoke detector also goes off for burnt toast: the cost of a false
/// positive here is "this patch does not shimmer", not a wrong answer shown
/// on screen.
Uint8List _detectText(Float32List luminance, int w, int h) {
  const tile = 12;
  const edgeThreshold = 0.09;
  final alpha = Uint8List(w * h);

  for (var ty = 0; ty < h; ty += tile) {
    for (var tx = 0; tx < w; tx += tile) {
      final x1 = math.min(w, tx + tile);
      final y1 = math.min(h, ty + tile);
      var edges = 0.0;
      var n = 0;
      for (var y = ty; y < y1; y++) {
        for (var x = tx; x < x1 - 1; x++) {
          edges += (luminance[y * w + x + 1] - luminance[y * w + x]).abs();
          n++;
        }
      }
      for (var y = ty; y < y1 - 1; y++) {
        for (var x = tx; x < x1; x++) {
          edges += (luminance[(y + 1) * w + x] - luminance[y * w + x]).abs();
          n++;
        }
      }
      final density = n == 0 ? 0.0 : edges / n;
      if (density > edgeThreshold) {
        for (var y = ty; y < y1; y++) {
          for (var x = tx; x < x1; x++) {
            alpha[y * w + x] = 255;
          }
        }
      }
    }
  }
  return _softenMask(alpha, w, h, radius: tile ~/ 3);
}

// ---------------------------------------------------------------------------
// Region segmentation: real connected objects with a relative Z, rather than
// the brightness-only blob detector above.
// ---------------------------------------------------------------------------

class _Segmentation {
  const _Segmentation({required this.regions, required this.labels, required this.maxZ});
  final List<LivingArtRegion> regions;
  final Uint32List labels;
  final int maxZ;
}

/// Splits the image into colour-connected regions, merges the small ones
/// into whichever *similarly-coloured* neighbour they share the most border
/// with, and gives each survivor a relative depth: `z = 0` for anything
/// touching the image's own edge, `z = parent + 1` for anything nested
/// inside another region.
///
/// This is colour-connected-components, not a real segmentation model: a
/// smooth gradient can drift one region across a colour range wider than
/// the threshold by accumulating it one small step at a time (the running
/// mean it is compared against moves with it), and a cast shadow crossing
/// two different objects can fuse them into one if it flattens their
/// colours together. [LivingArtSettings.regionColorThreshold] is the knob
/// for both failure directions -- lower it to stop a gradient or a shadow
/// from bridging two things that should be separate, raise it if one real
/// object is coming out shattered into too many small ones.
///
/// Growing runs against a lightly smoothed copy of the pixels, not the raw
/// ones: a gradient sky or ordinary photo noise crosses even a generous
/// threshold every few pixels otherwise, producing hundreds of meaningless
/// slivers along what is visually one smooth surface -- which was also most
/// of where a slow analysis pass was going, since the merge step below
/// scales with how many regions it starts with. The smoothing is only ever
/// for *finding* region boundaries; every region's own reported colour
/// still comes from the original, sharp pixels.
_Segmentation _segmentIntoRegions(Uint8List rgba, int w, int h, LivingArtSettings settings) {
  final smoothed = _smoothForSegmentation(rgba, w, h);
  final grown = _growRegions(smoothed, w, h, settings.regionColorThreshold);
  final adjacency = _computeAdjacency(grown.labels, grown.count, w, h);
  final initial = _initialRegionStats(rgba, grown.labels, w, h, grown.count);

  final minArea = math.max(4, (w * h * settings.minRegionAreaFraction).round());
  final uf = _UnionFind(grown.count);
  _mergeSmall(
    uf,
    adjacency,
    initial.area,
    initial.meanColor,
    minArea: minArea,
    maxSurvivors: null,
    colorThreshold: settings.mergeColorThreshold,
  );

  final survivorCount = _countSurvivors(uf, grown.count);
  if (survivorCount > settings.maxRegions) {
    // The area-based pass alone was not enough to get under the count the
    // inspector stays usable at -- keep merging the smallest survivor,
    // regardless of its own size *or* colour now, until it is. This is the
    // one place a genuinely distinct small region (real text, a real small
    // object) can still get folded away -- a last resort so the hard cap is
    // never broken, not the normal path.
    _mergeSmall(
      uf,
      adjacency,
      initial.area,
      initial.meanColor,
      minArea: null,
      maxSurvivors: settings.maxRegions,
      colorThreshold: settings.mergeColorThreshold,
    );
  }

  final finalLabels = Uint32List(w * h);
  final rootToCompact = <int, int>{};
  for (var i = 0; i < w * h; i++) {
    final root = uf.find(grown.labels[i]);
    final compact = rootToCompact.putIfAbsent(root, () => rootToCompact.length);
    finalLabels[i] = compact;
  }

  final regions = _collectRegionStats(rgba, finalLabels, w, h, rootToCompact.length);
  final finalAdjacency = _computeAdjacency(finalLabels, rootToCompact.length, w, h);
  final z = _assignZLevels(regions, finalAdjacency);

  final withZ = [
    for (var i = 0; i < regions.length; i++)
      LivingArtRegion(
        id: regions[i].id,
        z: z[i],
        color: regions[i].color,
        area: regions[i].area,
        bounds: regions[i].bounds,
        centroid: regions[i].centroid,
        touchesBorder: regions[i].touchesBorder,
      ),
  ];

  return _Segmentation(
    regions: withZ,
    labels: finalLabels,
    maxZ: z.isEmpty ? 0 : z.reduce(math.max),
  );
}

class _GrowthResult {
  const _GrowthResult(this.labels, this.count);
  final Int32List labels;
  final int count;
}

/// Greedy region growing: flood fill, accepting a neighbour whenever its
/// colour is close enough to the region's *running mean so far*, not to the
/// seed pixel -- which is what lets a region absorb gradual variation
/// (shading across a curved surface) rather than fragmenting the moment any
/// one pixel drifts past a fixed distance from where the region started.
_GrowthResult _growRegions(Uint8List rgba, int w, int h, double threshold) {
  final labels = Int32List(w * h)..fillRange(0, w * h, -1);
  var nextId = 0;
  final stack = <int>[];

  for (var start = 0; start < w * h; start++) {
    if (labels[start] != -1) continue;
    final id = nextId++;
    labels[start] = id;
    stack.add(start);
    var sumR = rgba[start * 4].toDouble();
    var sumG = rgba[start * 4 + 1].toDouble();
    var sumB = rgba[start * 4 + 2].toDouble();
    var count = 1;

    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      final x = i % w, y = i ~/ w;
      final meanR = sumR / count, meanG = sumG / count, meanB = sumB / count;

      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
        final ni = ny * w + nx;
        if (labels[ni] != -1) continue;
        final nr = rgba[ni * 4].toDouble();
        final ng = rgba[ni * 4 + 1].toDouble();
        final nb = rgba[ni * 4 + 2].toDouble();
        final dist = (nr - meanR).abs() + (ng - meanG).abs() + (nb - meanB).abs();
        if (dist <= threshold) {
          labels[ni] = id;
          stack.add(ni);
          sumR += nr;
          sumG += ng;
          sumB += nb;
          count++;
        }
      }
    }
  }
  return _GrowthResult(labels, nextId);
}

class _UnionFind {
  _UnionFind(int n) : parent = List.generate(n, (i) => i);
  final List<int> parent;

  int find(int x) {
    while (parent[x] != x) {
      parent[x] = parent[parent[x]];
      x = parent[x];
    }
    return x;
  }

  void union(int a, int b) {
    final ra = find(a), rb = find(b);
    if (ra != rb) parent[ra] = rb;
  }
}

/// Weighted adjacency between region ids: `adjacency[a][b]` is how many
/// pixel-pairs sit across the boundary between `a` and `b`, which is what
/// "share the most border with" below actually means -- a sliver of
/// neighbour along a long, winding edge should outweigh a different
/// neighbour met only at a single corner.
Map<int, Map<int, int>> _computeAdjacency(List<int> labels, int count, int w, int h) {
  final adjacency = <int, Map<int, int>>{};
  void addEdge(int a, int b) {
    if (a == b) return;
    final fromA = adjacency.putIfAbsent(a, () => {});
    fromA[b] = (fromA[b] ?? 0) + 1;
    final fromB = adjacency.putIfAbsent(b, () => {});
    fromB[a] = (fromB[a] ?? 0) + 1;
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final id = labels[y * w + x];
      if (x + 1 < w) {
        final right = labels[y * w + x + 1];
        if (right != id) addEdge(id, right);
      }
      if (y + 1 < h) {
        final below = labels[(y + 1) * w + x];
        if (below != id) addEdge(id, below);
      }
    }
  }
  return adjacency;
}

/// Each original (pre-merge) region's area and mean colour, computed once
/// from the real, unsmoothed pixels -- growing ran against a smoothed copy
/// to decide *boundaries*, but a region's own reported colour, and the
/// colour distance merging compares neighbours by, should still answer to
/// what the picture actually looks like there.
({List<int> area, List<(double, double, double)> meanColor}) _initialRegionStats(
  Uint8List rgba,
  Int32List labels,
  int w,
  int h,
  int count,
) {
  final area = List.filled(count, 0);
  final sumR = List.filled(count, 0.0);
  final sumG = List.filled(count, 0.0);
  final sumB = List.filled(count, 0.0);
  for (var i = 0; i < w * h; i++) {
    final id = labels[i];
    area[id]++;
    sumR[id] += rgba[i * 4];
    sumG[id] += rgba[i * 4 + 1];
    sumB[id] += rgba[i * 4 + 2];
  }
  final meanColor = [
    for (var id = 0; id < count; id++)
      (sumR[id] / area[id], sumG[id] / area[id], sumB[id] / area[id]),
  ];
  return (area: area, meanColor: meanColor);
}

/// A light 3-channel *median* filter used only to decide where growing's
/// region boundaries fall -- see [_segmentIntoRegions]'s own note on why
/// smoothing the input at all. Alpha passes through unchanged; nothing
/// downstream of segmentation reads it.
///
/// Deliberately a median, not a mean/box blur: a box blur softens *every*
/// edge it crosses, including a perfectly sharp, genuinely-two-different-
/// things edge, by inventing a blended colour partway between the two that
/// belongs to neither -- which then shows up as its own thin phantom region
/// running along the boundary, since that invented colour is too different
/// from *both* real neighbours to qualify for the colour-aware merge below.
/// A median does not invent new colours: for a 3x3 window straddling a hard
/// edge, the median is still one of the two real colours actually present
/// (whichever has the majority of the 9 samples), so the edge stays sharp.
/// It only pulls a value *towards* its neighbours when they already
/// resemble it -- exactly a gradient's own steps -- which is the only
/// softening actually wanted here.
Uint8List _smoothForSegmentation(Uint8List rgba, int w, int h) {
  const radius = 1;
  final out = Uint8List(w * h * 4);
  final window = List.filled((radius * 2 + 1) * (radius * 2 + 1), 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      for (var channel = 0; channel < 3; channel++) {
        var n = 0;
        for (var dy = -radius; dy <= radius; dy++) {
          final ny = (y + dy).clamp(0, h - 1);
          for (var dx = -radius; dx <= radius; dx++) {
            final nx = (x + dx).clamp(0, w - 1);
            window[n++] = rgba[(ny * w + nx) * 4 + channel];
          }
        }
        window.sort();
        out[i * 4 + channel] = window[window.length ~/ 2];
      }
      out[i * 4 + 3] = rgba[i * 4 + 3];
    }
  }
  return out;
}

int _countSurvivors(_UnionFind uf, int count) {
  final roots = <int>{};
  for (var i = 0; i < count; i++) {
    roots.add(uf.find(i));
  }
  return roots.length;
}

/// Repeatedly merges small regions into a *similarly-coloured* neighbour,
/// in sweeps: each pass re-derives every current survivor's total area and
/// area-weighted mean colour fresh from [uf] (region-space, not a pixel
/// rescan -- see the note on why that matters), decides every region that
/// needs to merge this pass, and unions each into whichever eligible
/// neighbour it shares the most border with before looping. A handful of
/// sweeps resolves what a one-merge-at-a-time version would have needed
/// hundreds of individual steps for on a heavily over-segmented image (a
/// gradient sky, say) -- which is where a slow analysis pass was actually
/// going.
///
/// "Eligible" is the other half of the fix this replaced a cruder version
/// of: a candidate neighbour only counts if its colour is within
/// [colorThreshold] of the region trying to merge. A region every neighbour
/// of which is *further* than that -- real text on a photo, a small but
/// genuinely distinct object -- is left alone instead of merged away
/// regardless of how small it is, in [minArea] mode. [maxSurvivors] mode is
/// the one exception: once literally nothing else can be merged under the
/// colour gate, it falls back to "biggest shared border, any colour" so the
/// inspector's own hard region-count cap is never broken -- a last resort,
/// not the normal path, and the one way a real small object can still end
/// up swallowed.
///
/// Exactly one of [minArea]/[maxSurvivors] is given, matching the two
/// separate reasons this gets called (see [_segmentIntoRegions]).
const _colorProtectionFloorArea = 3;

void _mergeSmall(
  _UnionFind uf,
  Map<int, Map<int, int>> adjacency,
  List<int> area,
  List<(double, double, double)> meanColor, {
  required int? minArea,
  required int? maxSurvivors,
  required double colorThreshold,
}) {
  final total = area.length;

  while (true) {
    final rootArea = <int, int>{};
    final rootColorSum = <int, (double, double, double)>{};
    // Which original ids currently belong to each root, built once per
    // sweep -- so looking up a root's own current members, below, is a map
    // lookup rather than another full scan over every original region for
    // every root that needs one this sweep.
    final membersByRoot = <int, List<int>>{};
    for (var i = 0; i < total; i++) {
      final root = uf.find(i);
      rootArea[root] = (rootArea[root] ?? 0) + area[i];
      final (r, g, b) = meanColor[i];
      final prev = rootColorSum[root] ?? (0.0, 0.0, 0.0);
      rootColorSum[root] = (
        prev.$1 + r * area[i],
        prev.$2 + g * area[i],
        prev.$3 + b * area[i],
      );
      (membersByRoot[root] ??= <int>[]).add(i);
    }
    (double, double, double) meanOfRoot(int root) {
      final (sr, sg, sb) = rootColorSum[root]!;
      final a = rootArea[root]!;
      return (sr / a, sg / a, sb / a);
    }

    if (maxSurvivors != null && rootArea.length <= maxSurvivors) return;

    final needsMerge = <int>[];
    if (minArea != null) {
      for (final entry in rootArea.entries) {
        if (entry.value < minArea) needsMerge.add(entry.key);
      }
      if (needsMerge.isEmpty) return;
    } else {
      // maxSurvivors mode: one at a time, smallest first -- taking many at
      // once here risks overshooting the cap in a single sweep.
      needsMerge.add(rootArea.entries.reduce((a, b) => a.value <= b.value ? a : b).key);
    }

    var mergedAny = false;
    for (final root in needsMerge) {
      if (uf.find(root) != root) continue; // Already absorbed earlier this sweep.

      final byTargetRoot = <int, int>{};
      for (final i in membersByRoot[root] ?? const <int>[]) {
        final neighbours = adjacency[i];
        if (neighbours == null) continue;
        for (final entry in neighbours.entries) {
          final targetRoot = uf.find(entry.key);
          if (targetRoot == root) continue;
          byTargetRoot[targetRoot] = (byTargetRoot[targetRoot] ?? 0) + entry.value;
        }
      }
      if (byTargetRoot.isEmpty) continue; // An isolated island; nothing to do.

      final rootMean = meanOfRoot(root);
      int? eligibleTarget;
      var eligibleWeight = -1;
      int? anyTarget;
      var anyWeight = -1;
      for (final entry in byTargetRoot.entries) {
        if (entry.value > anyWeight) {
          anyWeight = entry.value;
          anyTarget = entry.key;
        }
        final (tr, tg, tb) = meanOfRoot(entry.key);
        final distance = (tr - rootMean.$1).abs() + (tg - rootMean.$2).abs() + (tb - rootMean.$3).abs();
        if (distance <= colorThreshold && entry.value > eligibleWeight) {
          eligibleWeight = entry.value;
          eligibleTarget = entry.key;
        }
      }

      // Below the colour-protection floor, merge regardless of colour: a
      // region this tiny is far more likely to be an anti-aliasing seam
      // left by the segmentation-only smoothing pass (a couple of pixels
      // of blended colour where a hard edge meets another hard edge) than
      // a real small object -- real text or a real small decoration is
      // comfortably bigger than this in practice. Without this floor, a
      // seam like that can end up looking "too different" from *both* of
      // its real neighbours (its colour is a blend of them) and survive as
      // its own phantom region between two things that should be directly
      // adjacent.
      final tooTinyToProtect = rootArea[root]! <= _colorProtectionFloorArea;
      final target = eligibleTarget ?? ((maxSurvivors != null || tooTinyToProtect) ? anyTarget : null);
      if (target == null) continue; // Protected: every neighbour looks too different.

      uf.union(root, target);
      mergedAny = true;
    }

    // Nothing merged this sweep -- either every remaining small region is
    // colour-protected (minArea mode) or isolated with nothing to join
    // (either mode). Looping again would just repeat the same answer.
    if (!mergedAny) return;
  }
}

class _RawRegionStats {
  _RawRegionStats(this.id);
  final int id;
  int area = 0;
  double sumR = 0, sumG = 0, sumB = 0;
  double sumX = 0, sumY = 0;
  int minX = 1 << 30, minY = 1 << 30, maxX = -1, maxY = -1;
  bool touchesBorder = false;

  LivingArtRegion toRegion() => LivingArtRegion(
        id: id,
        z: 0,
        color: ui.Color.fromARGB(255, (sumR / area).round(), (sumG / area).round(), (sumB / area).round()),
        area: area,
        bounds: ui.Rect.fromLTRB(minX.toDouble(), minY.toDouble(), (maxX + 1).toDouble(), (maxY + 1).toDouble()),
        centroid: ui.Offset(sumX / area, sumY / area),
        touchesBorder: touchesBorder,
      );
}

List<LivingArtRegion> _collectRegionStats(Uint8List rgba, Uint32List labels, int w, int h, int count) {
  final stats = List.generate(count, (i) => _RawRegionStats(i));
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final s = stats[labels[i]];
      s.area++;
      s.sumR += rgba[i * 4];
      s.sumG += rgba[i * 4 + 1];
      s.sumB += rgba[i * 4 + 2];
      s.sumX += x;
      s.sumY += y;
      if (x < s.minX) s.minX = x;
      if (y < s.minY) s.minY = y;
      if (x > s.maxX) s.maxX = x;
      if (y > s.maxY) s.maxY = y;
      if (x == 0 || y == 0 || x == w - 1 || y == h - 1) s.touchesBorder = true;
    }
  }
  return [for (final s in stats) s.toRegion()];
}

/// Breadth-first layering from every border-touching region at once: `z`
/// is the shortest path, in region-adjacency hops, back to the outermost
/// layer. See [LivingArtRegion.z] for what this does and does not claim.
List<int> _assignZLevels(List<LivingArtRegion> regions, Map<int, Map<int, int>> adjacency) {
  final z = List.filled(regions.length, -1);
  final queue = <int>[];
  for (final region in regions) {
    if (region.touchesBorder) {
      z[region.id] = 0;
      queue.add(region.id);
    }
  }
  // Nothing touched the border (a tight crop with no background visible,
  // say) -- fall back to the single largest region as the root rather than
  // leaving every z unassigned.
  if (queue.isEmpty && regions.isNotEmpty) {
    final root = regions.reduce((a, b) => a.area >= b.area ? a : b);
    z[root.id] = 0;
    queue.add(root.id);
  }

  var head = 0;
  while (head < queue.length) {
    final current = queue[head++];
    final neighbours = adjacency[current];
    if (neighbours == null) continue;
    for (final neighbour in neighbours.keys) {
      if (z[neighbour] != -1) continue;
      z[neighbour] = z[current] + 1;
      queue.add(neighbour);
    }
  }

  // Anything still unreached (disconnected from every border region through
  // the adjacency graph -- shouldn't happen for a single connected image,
  // but a pathological segmentation could manage it) reads as the outermost
  // layer rather than carrying a sentinel into the UI.
  for (var i = 0; i < z.length; i++) {
    if (z[i] == -1) z[i] = 0;
  }
  return z;
}

/// A cheap max-then-blur: grows a binary mask by [radius] so its edge gives
/// a little margin, then blurs it so whatever reads it gets a soft edge
/// instead of a hard tile boundary.
Uint8List _softenMask(Uint8List alpha, int w, int h, {required int radius}) {
  if (radius < 1) return alpha;
  final grown = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var maxV = 0;
      for (var dy = -radius; dy <= radius; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= h) continue;
        for (var dx = -radius; dx <= radius; dx++) {
          final nx = x + dx;
          if (nx < 0 || nx >= w) continue;
          final v = alpha[ny * w + nx];
          if (v > maxV) maxV = v;
        }
      }
      grown[y * w + x] = maxV;
    }
  }
  final floats = Float32List(w * h);
  for (var i = 0; i < w * h; i++) {
    floats[i] = grown[i] / 255;
  }
  final blurred = _boxBlur(floats, w, h, radius: math.max(1, radius ~/ 2));
  final out = Uint8List(w * h);
  for (var i = 0; i < w * h; i++) {
    out[i] = (blurred[i] * 255).clamp(0, 255).round();
  }
  return out;
}
