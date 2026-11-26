import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

/// How far from square a picture may be and still be taken as it is: two per
/// cent of its longer side.
///
/// A cover that is 1200 by 1190 is square for everything a tile does with it,
/// and asking where to cut ten pixels would be a question with no answer worth
/// giving. Anything further off is a photograph or a wallpaper, and which part
/// of *that* shows is a real choice.
const squareTolerance = 0.02;

/// Whether a picture of this size needs no choosing: it is square, near enough.
///
/// Also true when either side is nothing, because there is no picture there to
/// ask about.
bool isSquareEnough(int width, int height) {
  final longer = math.max(width, height);
  if (width <= 0 || height <= 0) return true;
  return (width - height).abs() <= longer * squareTolerance;
}

/// A square laid over a picture: the part of it that is kept.
///
/// All in the picture's own pixels, never the screen's, so what is drawn, what
/// is asked and what is finally cut are one rectangle and cannot disagree about
/// where it is. The widget that shows it only ever scales.
///
/// The biggest square a picture holds has the length of its shorter side, so at
/// first it can only slide one way -- along the longer one. [zoom] is what lets
/// it be smaller, for a face in a wide photograph: 1 is the biggest square,
/// 2 is half that across, and so on up to [maxZoom].
///
/// Immutable; every move hands back a new one, already kept inside the picture.
@immutable
class CropFrame {
  const CropFrame._(this.image, this.zoom, this.origin);

  /// The biggest square, in the middle: exactly what a tile shows of a picture
  /// when nobody has chosen, so accepting it unchanged costs nothing.
  factory CropFrame.centred(Size image) {
    final base = math.min(image.width, image.height);
    return CropFrame._(
      image,
      1,
      Offset((image.width - base) / 2, (image.height - base) / 2),
    );
  }

  /// The whole picture, in pixels.
  final Size image;

  /// 1 for the biggest square, more for a smaller one.
  final double zoom;

  /// Where the square's top left corner is.
  final Offset origin;

  /// The shorter side of the picture: the biggest a square can be.
  double get base => math.min(image.width, image.height);

  /// How far across the square is.
  double get side => base / zoom;

  /// The smallest a square may get, in pixels. Below this there is nothing to
  /// see, and a handful of pixels blown up to a tile is not a picture.
  static const smallestSide = 64.0;

  /// The most it may be zoomed. Four times is already a sixteenth of the area.
  static const deepestZoom = 4.0;

  /// How far it can be zoomed: not so far that the square is smaller than
  /// [smallestSide], not past [deepestZoom], and not at all for a picture
  /// that is already about that small.
  double get maxZoom => (base / smallestSide).clamp(1.0, deepestZoom);

  /// The square, in picture pixels.
  Rect get region => origin & Size.square(side);

  /// The square on whole pixels, for the cut: a half-pixel edge would blur the
  /// outermost row of the result. Never leaves the picture, and never empty.
  Rect get pixelRegion {
    final width = image.width.floor();
    final height = image.height.floor();
    final across = math.max(1, math.min(side.round(), math.min(width, height)));
    final left = math.max(0, math.min(origin.dx.round(), width - across));
    final top = math.max(0, math.min(origin.dy.round(), height - across));
    return Rect.fromLTWH(
      left.toDouble(),
      top.toDouble(),
      across.toDouble(),
      across.toDouble(),
    );
  }

  Offset get centre => origin + Offset(side / 2, side / 2);

  /// Put the square's top left corner here, or as near as the picture allows.
  CropFrame movedTo(Offset corner) =>
      CropFrame._(image, zoom, _inside(corner, side));

  CropFrame movedBy(Offset delta) => movedTo(origin + delta);

  /// Put the square's middle here, or as near as the picture allows.
  CropFrame centredOn(Offset point) =>
      movedTo(point - Offset(side / 2, side / 2));

  /// [corner], pulled to where the square would be exactly in the middle of the
  /// picture, along each axis on which it is within [reach] pixels of that.
  ///
  /// For a drag that is meant to stop dead at the middle: the corner a pointer
  /// asks for is handed in, and what comes back is either that or the one that
  /// centres the square. The axes are decided one at a time, so a square that is
  /// near the middle from left to right and well away from it top to bottom is
  /// centred in the first and left where it is in the second.
  ///
  /// Not clamped: the middle is somewhere a square always fits, so a corner that
  /// is pulled there is inside the picture already, and one that is not is
  /// [movedTo]'s to keep in.
  Offset snapToMiddle(Offset corner, {required double reach}) {
    double along(double at, double picture) {
      final centred = (picture - side) / 2;
      return (at - centred).abs() <= reach ? centred : at;
    }

    return Offset(along(corner.dx, image.width), along(corner.dy, image.height));
  }

  /// Make it bigger or smaller about its middle, within what [maxZoom] allows.
  ///
  /// About the middle, so that zooming never throws away what was being looked
  /// at; and then pulled back inside the picture, because a square that has
  /// just grown can be hanging over an edge.
  CropFrame zoomedTo(double value) {
    final next = value.clamp(1.0, maxZoom);
    final nextSide = base / next;
    final middle = centre;
    return CropFrame._(
      image,
      next,
      _inside(middle - Offset(nextSide / 2, nextSide / 2), nextSide),
    );
  }

  Offset _inside(Offset corner, double across) => Offset(
        corner.dx.clamp(0.0, math.max(0.0, image.width - across)),
        corner.dy.clamp(0.0, math.max(0.0, image.height - across)),
      );

  @override
  bool operator ==(Object other) =>
      other is CropFrame &&
      other.image == image &&
      other.zoom == zoom &&
      other.origin == origin;

  @override
  int get hashCode => Object.hash(image, zoom, origin);

  @override
  String toString() => 'CropFrame($region of ${image.width}x${image.height})';
}
