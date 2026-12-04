import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../features/edit/crop_frame.dart' show isSquareEnough;
import '../../features/edit/crop_picture.dart' show cropMaxSide, cropToSquarePng;

/// A square, in a picture's own pixels: the part to keep.
class PictureCrop {
  const PictureCrop({required this.x, required this.y, required this.size});

  final int x;
  final int y;
  final int size;
}

/// What was done to make a picture square.
enum SquareShaping {
  /// It was square already (near enough), and is kept as it came.
  asIs,

  /// The square asked for was cut out of it.
  cropped,

  /// Kept whole, with black bands either side to fill the square.
  padded,

  /// Not made square at all: kept as it came, for a place, which is wide.
  kept,
}

/// A picture made square, ready for the art store.
class SquarePicture {
  const SquarePicture({
    required this.bytes,
    required this.side,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.shaping,
  });

  final Uint8List bytes;
  final int side;
  final int sourceWidth;
  final int sourceHeight;
  final SquareShaping shaping;
}

/// Checks that [bytes] are a picture and measures it, keeping it as it came:
/// for a picture of a place, which is shown wide. Null when they are not a
/// picture.
Future<SquarePicture?> keptPicture(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final (w, h) = (image.width, image.height);
    image.dispose();
    return SquarePicture(bytes: bytes, side: math.max(w, h), sourceWidth: w, sourceHeight: h, shaping: SquareShaping.kept);
  } catch (_) {
    return null;
  }
}

/// Makes [bytes] square without asking anybody -- for pictures an app sends,
/// where there is no one to show the crop dialog to.
///
/// With [crop], that square is cut out (kept inside the picture). Without
/// one, a picture square near enough (see [isSquareEnough]) is kept as it is,
/// the way the picker keeps it, and anything else is kept whole and padded
/// with black bands to a square, rather than having a part of it chosen by a
/// guess. Cut or padded pictures are at most [maxSide] across, as PNG.
///
/// Null when [bytes] are not a picture.
Future<SquarePicture?> squarePicture(
  Uint8List bytes, {
  PictureCrop? crop,
  int maxSide = cropMaxSide,
}) async {
  final ui.Image image;
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    image = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    return null;
  }
  try {
    final (w, h) = (image.width, image.height);
    if (crop != null) {
      final out = await cropToSquarePng(
        image,
        ui.Rect.fromLTWH(crop.x.toDouble(), crop.y.toDouble(), crop.size.toDouble(), crop.size.toDouble()),
        maxSide: maxSide,
      );
      if (out == null) return null;
      final across = math.max(1, math.min(crop.size, math.min(w, h)));
      return SquarePicture(
        bytes: out,
        side: math.min(across, maxSide),
        sourceWidth: w,
        sourceHeight: h,
        shaping: SquareShaping.cropped,
      );
    }
    if (isSquareEnough(w, h)) {
      return SquarePicture(bytes: bytes, side: math.max(w, h), sourceWidth: w, sourceHeight: h, shaping: SquareShaping.asIs);
    }

    final whole = math.max(w, h);
    final out = math.min(whole, maxSide);
    final scale = out / whole;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..drawRect(ui.Rect.fromLTWH(0, 0, out.toDouble(), out.toDouble()), ui.Paint()..color = const ui.Color(0xFF000000));
    final dw = w * scale, dh = h * scale;
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Rect.fromLTWH((out - dw) / 2, (out - dh) / 2, dw, dh),
      ui.Paint()..filterQuality = scale < 1 ? ui.FilterQuality.medium : ui.FilterQuality.none,
    );
    final picture = recorder.endRecording();
    ui.Image? padded;
    try {
      padded = await picture.toImage(out, out);
      final data = await padded.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return SquarePicture(
        bytes: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        side: out,
        sourceWidth: w,
        sourceHeight: h,
        shaping: SquareShaping.padded,
      );
    } finally {
      padded?.dispose();
      picture.dispose();
    }
  } finally {
    image.dispose();
  }
}
