import 'dart:ui';

/// The destination rect that draws [image] into [dest] the way `BoxFit.cover`
/// would -- centred, scaled uniformly so it fills [dest] on both axes,
/// cropping whichever axis has spare room. Shared by every painter in this
/// feature so a region's normalised (0..1) coordinate maps onto the canvas
/// the same way regardless of which one is drawing it.
Rect coverFit(Size image, Size dest) {
  if (image.width <= 0 || image.height <= 0) return Offset.zero & dest;
  final scale = (dest.width / image.width > dest.height / image.height)
      ? dest.width / image.width
      : dest.height / image.height;
  final w = image.width * scale;
  final h = image.height * scale;
  return Rect.fromLTWH((dest.width - w) / 2, (dest.height - h) / 2, w, h);
}
