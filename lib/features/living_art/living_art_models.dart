import 'dart:typed_data';
import 'dart:ui' as ui;

/// One togglable layer of the effect, and of the debug view.
///
/// Kept as one enum rather than a bundle of booleans so the debug panel can
/// loop over [values] to build its checkboxes instead of listing each one by
/// hand twice.
enum LivingArtLayer {
  /// Small bright blobs -- petals, sparks, stars -- that drift and spring
  /// back around where they were found.
  particles('Particles', 'Small bright blobs that drift in place'),

  /// Larger, softer bright patches -- the kind of shine a glossy surface or
  /// an eye catches -- that shimmer rather than travel.
  highlights('Highlights', 'Soft bright patches that shimmer'),

  /// Thin bright streaks radiating from the strongest highlight, the
  /// shakiest of the detectors -- see [LivingArtAnalysis.rays].
  rays('Light rays', 'Streaks from the brightest point (experimental)'),

  /// A two-layer sway: whatever was not flood-filled from the border drifts
  /// slightly against what was.
  parallax('Parallax', 'Foreground sways against the background'),

  /// Debug only: tints whatever [parallax] currently considers foreground.
  foregroundMask('Foreground mask', 'What counts as foreground, tinted'),

  /// Debug only: tints whatever the text heuristic flagged, which every
  /// other layer is damped inside of.
  textMask('Text mask', 'Where text was guessed to be, tinted');

  const LivingArtLayer(this.label, this.description);

  final String label;
  final String description;
}

/// Which half of the lab is on screen.
enum LivingArtViewMode {
  /// The animated particles/highlights/rays/parallax composite -- the
  /// original ask, and still what this is all in service of.
  effects('Effects'),

  /// The segmentation's own regions and their `z` levels, isolatable one at
  /// a time or by range -- the rebuild this is all a step towards: coherent
  /// effects need to know what they are actually animating first.
  inspector('Object inspector');

  const LivingArtViewMode(this.label);
  final String label;
}

/// A detected bright blob -- a particle or a highlight, told apart only by
/// [radius] against the thresholds used to find it.
///
/// Position and radius are stored in the *working* image's normalised 0..1
/// space (see [LivingArtAnalysis.workingSize]), so they scale to whatever
/// size the painter is actually asked to draw at.
class LivingArtBlob {
  const LivingArtBlob({
    required this.center,
    required this.radius,
    required this.brightness,
    required this.color,
    required this.isHighlight,
    required this.seed,
  });

  /// Normalised 0..1, relative to the working image.
  final ui.Offset center;

  /// Normalised 0..1, relative to the working image's shorter side.
  final double radius;

  /// Peak luminance found inside the blob, 0..1.
  final double brightness;

  /// The blob's own average colour, for drawing its glow in something other
  /// than plain white.
  final ui.Color color;

  final bool isHighlight;

  /// Arbitrary per-blob number, stable across frames, used to desynchronise
  /// one blob's wander from its neighbours' without storing a whole random
  /// generator per blob.
  final int seed;
}

/// A candidate light ray -- a thin wedge of sustained brightness radiating
/// outward from a strong highlight.
///
/// The least trustworthy detector of the set: a cartoon sunburst and a
/// photo's lens flare both produce these, but so does a plain gradient
/// background, which has no "ray" in it at all. Always shown behind its own
/// toggle for that reason, never folded into [LivingArtLayer.highlights].
class LivingArtRay {
  const LivingArtRay({
    required this.origin,
    required this.angle,
    required this.length,
    required this.intensity,
    required this.seed,
  });

  /// Normalised 0..1, relative to the working image.
  final ui.Offset origin;

  /// Radians, measured from the positive x axis.
  final double angle;

  /// Normalised 0..1, relative to the working image's shorter side.
  final double length;

  /// How much brighter the ray's own cone ran than the local background it
  /// sits against, 0..1 after normalising.
  final double intensity;

  final int seed;
}

/// One region a segmentation pass found -- the unit the object inspector
/// shows, selects and isolates.
///
/// Not a claim about what the region *is*: it is a patch of similarly
/// coloured, connected pixels, which is what "an object" reduces to without
/// a real model of the world. A face might be one region or several, a
/// shadow across two objects might fuse them into one -- the inspector
/// exists to make exactly that kind of failure visible and correctable
/// (lower the merge threshold, look again), not to hide it.
class LivingArtRegion {
  const LivingArtRegion({
    required this.id,
    required this.z,
    required this.color,
    required this.area,
    required this.bounds,
    required this.centroid,
    required this.touchesBorder,
  });

  /// Index into [LivingArtAnalysis.regionIdAt] -- `0` is reserved for "no
  /// region" (shouldn't occur after segmentation, but a label map read out
  /// of range reads as this rather than crashing).
  final int id;

  /// Relative depth: the shortest number of region-boundary crossings back
  /// to something touching the image's own edge, which is treated as the
  /// outermost layer, `z = 0`. A region nested inside another is `z = 1`
  /// more than whichever neighbour encloses it -- a button sitting on a
  /// shirt is one level deeper than the shirt, which is one level deeper
  /// than the background behind it. Not a claim about *visual* front/back
  /// ordering in general (two unrelated things both touching the background
  /// both read as `z = 1`, whichever one a human would say is "in front"),
  /// only about nesting -- see the module doc for why that is still useful.
  final int z;

  /// This region's own average colour, before any lighting analysis.
  final ui.Color color;

  /// Pixel count, in the working image's own resolution.
  final int area;

  /// Bounding box, in the working image's own pixel coordinates.
  final ui.Rect bounds;

  /// Centre of mass, in the working image's own pixel coordinates.
  final ui.Offset centroid;

  /// Whether this region reaches the working image's own edge -- the seed
  /// condition for `z = 0`, not merely something true of it.
  final bool touchesBorder;
}

/// Everything one source image's analysis produced.
///
/// Three images ride along for the painter to composite with: [full] is
/// what actually gets drawn, [blurredFill] stands in for whatever a moving
/// particle vacates, and [foregroundMask]/[textMask] are greyscale alpha
/// masks -- white where the mask applies, sized to [workingSize] -- used
/// both to gate effects and, on request, to be tinted on screen so the
/// detector's opinion is something you can actually look at.
class LivingArtAnalysis {
  const LivingArtAnalysis({
    required this.full,
    required this.blurredFill,
    required this.foregroundMask,
    required this.textMask,
    required this.blobs,
    required this.rays,
    required this.workingSize,
    required this.regions,
    required this.regionIdAt,
    required this.maxZ,
    required this.regionOverlay,
  });

  final ui.Image full;
  final ui.Image blurredFill;
  final ui.Image foregroundMask;
  final ui.Image textMask;

  /// Every region tinted by its own `z` level, with a dark outline between
  /// neighbours -- the object inspector's own "what did the segmentation
  /// actually find" view, independent of whatever is currently selected.
  final ui.Image regionOverlay;

  final List<LivingArtBlob> blobs;
  final List<LivingArtRay> rays;

  /// The resolution analysis actually ran at -- every blob/ray/region
  /// coordinate above is normalised against this, not against [full]'s own
  /// size.
  final ui.Size workingSize;

  /// Every region the segmentation pass settled on, in no particular order.
  final List<LivingArtRegion> regions;

  /// Which region owns each pixel of the working image, row-major --
  /// `regionIdAt[y * workingSize.width + x]` is a [LivingArtRegion.id].
  /// Kept as a flat CPU array rather than only as a rendered image: picking
  /// an object by tapping it, or re-deriving an isolation mask when the
  /// selection changes, both need to answer "which region is at this
  /// pixel" directly, which a GPU-side image can't be asked without reading
  /// it back.
  final Uint32List regionIdAt;

  /// The deepest [LivingArtRegion.z] found, so the inspector's own z-range
  /// control knows its bounds without scanning [regions] itself.
  final int maxZ;

  Iterable<LivingArtBlob> get particles =>
      blobs.where((b) => !b.isHighlight);

  Iterable<LivingArtBlob> get highlights => blobs.where((b) => b.isHighlight);

  LivingArtRegion? regionAt(int x, int y) {
    if (x < 0 || y < 0 || x >= workingSize.width || y >= workingSize.height) {
      return null;
    }
    final id = regionIdAt[y * workingSize.width.round() + x];
    for (final region in regions) {
      if (region.id == id) return region;
    }
    return null;
  }

  void dispose() {
    full.dispose();
    blurredFill.dispose();
    foregroundMask.dispose();
    textMask.dispose();
    regionOverlay.dispose();
  }
}

/// A snapshot of smoothed audio energy, read once per painted frame.
///
/// Three bands rather than the full 256-bin spectrum: the effect only ever
/// asks "how much bass, how much treble, did something just hit" -- the rest
/// of the detail a full spectrum carries has nothing to attach to here.
class LivingArtAudio {
  const LivingArtAudio({
    this.bass = 0,
    this.treble = 0,
    this.pulse = 0,
  });

  /// Smoothed low-band energy, 0..1. Drives the rays' own intensity and the
  /// parallax sway's amplitude -- "flow as the wind longs".
  final double bass;

  /// Smoothed high-band energy, 0..1. Drives how fast highlights shimmer.
  final double treble;

  /// A short decaying spike on a detected onset, 0..1. Drives the brief
  /// flash layered over rays and highlights on a struck note.
  final double pulse;

  static const silent = LivingArtAudio();
}
