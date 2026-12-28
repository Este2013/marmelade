import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/fs/image_probe.dart';
import 'crop_frame.dart';
import '../../core/os/platform_support.dart';

/// The most a cropped picture is kept at, across, in pixels.
///
/// A hand-chosen picture is drawn a few hundred pixels wide at most. The only
/// format the engine can encode is PNG, which weighs several times what a JPEG
/// of the same picture does -- so there is no sense in keeping pixels nothing
/// will ever show, and a wallpaper cut at its own size would be several
/// megabytes for a tile.
const cropMaxSide = 1024;

/// What became of a picture that was offered for cropping.
sealed class SquareChoice {
  const SquareChoice();
}

/// Use it as it is: it is square already, or is not something that can be cut.
final class WholePicture extends SquareChoice {
  const WholePicture();
}

/// The person backed out, so there is no picture.
final class NoPicture extends SquareChoice {
  const NoPicture();
}

/// The part of it they chose, as a square PNG.
final class CroppedPicture extends SquareChoice {
  const CroppedPicture(this.png);

  final Uint8List png;
}

/// Reads [file] and, when it is not square, asks which part to keep.
///
/// [ask] is given the decoded picture and answers with the square to keep, in
/// its pixels, or null to back out. It is a parameter rather than a dialog
/// opened from in here so that everything else -- what counts as square, what
/// is cut, what happens to a file that cannot be read -- can be looked at
/// without a screen.
///
/// A picture that is square, or near enough, is never asked about, and neither
/// is one that cannot be decoded: [WholePicture] sends it on as it was, which is
/// what happened to every picture before there was anything to ask.
Future<SquareChoice> chooseSquare(
  File file, {
  required Future<ui.Rect?> Function(ui.Image image) ask,
}) {
  // The header says how big it is without decoding anything, which is what
  // settles the common case -- a square cover -- cheaply. A picture turned by
  // its EXIF orientation swaps its sides, and a square swapped is still square.
  final info = ImageProbe.probeFile(file);
  return _chooseSquare(
    needsChoosing: info != null && !isSquareEnough(info.width, info.height),
    read: file.readAsBytes,
    ask: ask,
  );
}

/// [chooseSquare] for a picture that never was a file: the bytes fetched from a
/// page, say.
///
/// The same question with the same answers -- what is square is not asked about,
/// what cannot be read is sent on as it was, backing out is no picture -- so
/// that a picture is treated alike wherever it came from.
Future<SquareChoice> chooseSquareOfBytes(
  Uint8List bytes, {
  required Future<ui.Rect?> Function(ui.Image image) ask,
}) {
  final info = ImageProbe.probeBytes(bytes);
  return _chooseSquare(
    needsChoosing: info != null && !isSquareEnough(info.width, info.height),
    read: () async => bytes,
    ask: ask,
  );
}

/// Asks again which part of [file] to keep, for a picture that is already in use.
///
/// Unlike [chooseSquare] it asks about every picture, square or not: somebody who
/// pressed Crop has said they want to look, and a square can be cut too -- a
/// smaller part of it, a face out of a portrait. And what its answers mean is
/// not quite what they mean there, because there is no file on its way to a store
/// that would otherwise have been used as it was:
///
///  * [CroppedPicture] is the part chosen, to be stored as a picture of its own.
///  * [NoPicture] is *leave it as it is*: the person backed out, or kept the whole
///    of it, which is the picture already in use. Re-encoding a 3000-pixel cover
///    as a smaller PNG for a choice that changed nothing would only make it worse.
///  * [WholePicture] is that it could not be opened to be cut.
///
/// [ask] is the same seam as in [chooseSquare].
Future<SquareChoice> chooseSquareAgain(
  File file, {
  required Future<ui.Rect?> Function(ui.Image image) ask,
}) {
  return _chooseSquare(
    needsChoosing: true,
    read: file.readAsBytes,
    ask: ask,
    again: true,
  );
}

/// What the file and the bytes versions share, once each has worked out from
/// the header whether there is anything to choose.
///
/// [again] is [chooseSquareAgain]'s reading of the answers: keeping all of a
/// picture is no choice at all.
Future<SquareChoice> _chooseSquare({
  required bool needsChoosing,
  required Future<Uint8List> Function() read,
  required Future<ui.Rect?> Function(ui.Image image) ask,
  bool again = false,
}) async {
  if (!needsChoosing) return const WholePicture();

  final ui.Image image;
  try {
    image = await decodeImageFromList(await read());
  } on Exception {
    // Gone since it was picked, or a header that promised more than the body
    // delivered. The store has its own opinion of both.
    return const WholePicture();
  }

  try {
    final region = await ask(image);
    if (region == null) return const NoPicture();
    if (again && _keepsAll(region, image)) return const NoPicture();
    final png = await cropToSquarePng(image, region);
    return png == null ? const WholePicture() : CroppedPicture(png);
  } finally {
    image.dispose();
  }
}

/// Whether [region] leaves nothing of [image] out.
bool _keepsAll(ui.Rect region, ui.Image image) =>
    region.left <= 0 &&
    region.top <= 0 &&
    region.right >= image.width &&
    region.bottom >= image.height;

/// What an image row records about a picture that is the part somebody chose out
/// of another one, so that where it was cut from is not lost with the original.
///
/// [from] is whatever the whole picture was known by: a file's path, or the page
/// it was fetched from. The counterpart of the "chosen by hand" a file is
/// recorded as.
String cutSource(String from) => 'cut out by hand: $from';

/// The part of [image] inside [region], as a square PNG.
///
/// [region] is rounded onto whole pixels and kept inside the picture, so a
/// slightly wrong rectangle is a slightly different crop and never an error.
/// Smaller than [maxSide] it is cut at its own size, never enlarged.
Future<Uint8List?> cropToSquarePng(
  ui.Image image,
  ui.Rect region, {
  int maxSide = cropMaxSide,
}) async {
  final across = math.max(
    1,
    math.min(
      math.min(region.width, region.height).round(),
      math.min(image.width, image.height),
    ),
  );
  final left = math.max(0, math.min(region.left.round(), image.width - across));
  final top = math.max(0, math.min(region.top.round(), image.height - across));
  final out = math.min(across, maxSide);

  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    ui.Rect.fromLTWH(
      left.toDouble(),
      top.toDouble(),
      across.toDouble(),
      across.toDouble(),
    ),
    ui.Rect.fromLTWH(0, 0, out.toDouble(), out.toDouble()),
    // Resampled only when it has to be: at one to one the pixels are copied
    // across as they are, which is what keeps a crop sharp. Brought down with
    // mipmaps (medium) rather than the cubic filter (high), which the engine's
    // own notes say is worse than medium for anything shrunk past half.
    Paint()..filterQuality = out < across ? FilterQuality.medium : FilterQuality.none,
  );
  final picture = recorder.endRecording();
  ui.Image? cut;
  try {
    cut = await picture.toImage(out, out);
    final data = await cut.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    cut?.dispose();
    picture.dispose();
  }
}

/// Turns a picked file into the square a tile will show, asking where to cut it
/// when that is not obvious.
typedef SquareChooser = Future<SquareChoice> Function(
  BuildContext context,
  File file,
);

/// The way [SquareChooser] is answered.
///
/// A provider so that a test can say what the person chose without decoding a
/// picture and driving a dialog over it -- the same reason the file picker is
/// one.
final squareChooserProvider = Provider<SquareChooser>(
  (ref) => (context, file) => chooseSquare(
        file,
        ask: (image) async =>
            context.mounted ? showCropPicture(context, image: image) : null,
      ),
);

/// The way a picture already in use is asked about again, by the Crop button:
/// every one of them, square or not, answered as [chooseSquareAgain] does.
///
/// Its own provider rather than [squareChooserProvider] with a flag, because it
/// is a different question -- that one decides whether there is anything to ask,
/// and this one has been told there is -- and a test faking one should not have
/// to fake the other.
final recropChooserProvider = Provider<SquareChooser>(
  (ref) => (context, file) => chooseSquareAgain(
        file,
        ask: (image) async =>
            context.mounted ? showCropPicture(context, image: image) : null,
      ),
);

/// [SquareChooser] for a picture held in memory.
typedef SquareBytesChooser = Future<SquareChoice> Function(
  BuildContext context,
  Uint8List bytes,
);

/// The way [SquareBytesChooser] is answered: the question about a picture that
/// came off the internet and was never a file, answered by a provider for the
/// same reason [squareChooserProvider] is.
final squareBytesChooserProvider = Provider<SquareBytesChooser>(
  (ref) => (context, bytes) => chooseSquareOfBytes(
        bytes,
        ask: (image) async =>
            context.mounted ? showCropPicture(context, image: image) : null,
      ),
);

/// Asks which square of [image] to keep.
///
/// Opens on the biggest square, in the middle -- what a tile would show of it
/// if nobody asked -- so that "Use this part" with nothing touched is the same
/// as not having been asked. Returns the square, in the picture's pixels, or
/// null when the person cancelled. [image] stays the caller's to dispose.
Future<ui.Rect?> showCropPicture(
  BuildContext context, {
  required ui.Image image,
  String title = 'Choose the part to keep',
}) {
  return showDialog<ui.Rect>(
    context: context,
    builder: (context) => _CropDialog(image: image, title: title),
  );
}

class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.image, required this.title});

  final ui.Image image;
  final String title;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

/// Where the pointer is over the picture, in the picture's own pixels, and how
/// far a snap reaches there: [_snapReach] of the screen's pixels, in the
/// picture's. The scale between the two is the surface's to know, so it hands
/// both over together.
typedef _Touch = ({Offset at, double reach});

/// How near the middle of the picture, in screen pixels, the square has to be
/// dragged with Ctrl held for it to be pulled there.
///
/// Measured on the screen and not in the picture: a 4000-pixel photograph shown
/// 500 across has a pixel of the screen for eight of its own, and a snap that
/// reached eight pixels of *it* would be a nudge nobody could feel.
const _snapReach = 10.0;

class _CropDialogState extends State<_CropDialog> {
  late CropFrame _frame = CropFrame.centred(
    Size(widget.image.width.toDouble(), widget.image.height.toDouble()),
  );

  /// Where inside the square it is being held, in picture pixels, so that it
  /// moves with the pointer instead of jumping to put its corner under it.
  var _grip = Offset.zero;

  /// Keys move it by this much of its own side: small enough to line a face up,
  /// big enough that crossing a wide photograph is not a hundred presses.
  static const _nudge = 0.04;

  /// How much scrolling is one step of the zoom: the zoom is multiplied by e to
  /// the power of the scroll over this, so that it is the same *share* further in
  /// however far in it already is, and the same going out as coming in. A notch
  /// of a mouse wheel is a hundred or so of these, which is about a fifth; a
  /// touchpad sends many small ones and gets the same, smoothly.
  static const _wheelRange = 600.0;

  /// One step of the zoom slider, as a share of the zoom: one per cent.
  static const _zoomStep = 0.01;

  void _grab(_Touch touch) {
    if (_frame.region.contains(touch.at)) {
      // Taken where it is.
      _grip = touch.at - _frame.origin;
      return;
    }
    // Pressed beside it: put the square there, and carry on holding it by its
    // middle.
    _grip = Offset(_frame.side / 2, _frame.side / 2);
    setState(() => _frame = _frame.movedTo(_placed(touch.at - _grip, touch.reach)));
  }

  void _drag(_Touch touch) {
    setState(() => _frame = _frame.movedTo(_placed(touch.at - _grip, touch.reach)));
  }

  /// Where the square's corner goes when the pointer asks for [corner]: there,
  /// or -- with Ctrl held, and the square near enough to the middle of the
  /// picture along an axis -- where it would be centred on that axis.
  Offset _placed(Offset corner, double reach) =>
      HardwareKeyboard.instance.isControlPressed
          ? _frame.snapToMiddle(corner, reach: reach)
          : corner;

  void _step(double dx, double dy) {
    setState(() => _frame = _frame.movedBy(Offset(dx, dy) * (_frame.side * _nudge)));
  }

  /// A turn of the wheel anywhere over the dialog's body: up zooms in, the way a
  /// map does, and down zooms out. The dialog is small enough never to scroll, so
  /// there is nothing else for the wheel to do.
  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // Registered rather than just acted on, so that if something else in the
    // tree wants the same turn of the wheel only one of them gets it.
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = (event as PointerScrollEvent).scrollDelta.dy;
      setState(() => _frame = _frame.zoomedTo(_frame.zoom * math.exp(-scroll / _wheelRange)));
    });
  }

  void _confirm() => Navigator.of(context).pop(_frame.pixelRegion);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final kept = _frame.pixelRegion;
    final image = widget.image;
    final keeps = '${kept.width.round()} × ${kept.height.round()}';

    return AlertDialog(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 560,
        height: 470,
        child: Listener(
          // Translucent: the margins around a wide picture are as much the
          // dialog's as the picture is, and a wheel over them should zoom too.
          behavior: HitTestBehavior.translucent,
          onPointerSignal: _onSignal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isTouch
                    ? 'Drag the square over the part to keep, or tap to put it '
                        'there. The slider zooms it. The rest is left out.'
                    : 'Drag the square over the part to keep, or click to put it '
                        'there. Scroll to zoom it, and hold Ctrl while dragging to snap '
                        'it to the centre. The rest is left out.',
                style: muted,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1, 0),
                    const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1, 0),
                    const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(0, -1),
                    const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(0, 1),
                    const SingleActivator(LogicalKeyboardKey.enter): _confirm,
                  },
                  child: Focus(
                    autofocus: true,
                    child: Semantics(
                      label: 'The part of the picture to keep',
                      hint: 'Drag it, or use the arrow keys',
                      child: _CropSurface(
                        image: image,
                        frame: _frame,
                        onGrab: _grab,
                        onDrag: _drag,
                      ),
                    ),
                  ),
                ),
              ),
              // Left out of the tree, not parked at no width, for a picture too
              // small to zoom: see flutter-windows-a11y-zero-size.
              if (_frame.maxZoom > 1) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.zoom_out, size: 20),
                    Expanded(
                      // On the logarithm of the zoom, the way the wheel works:
                      // each step of it is the same share further in, wherever
                      // it is. Linear, the first stretch of the track was all
                      // the coarse change and the rest was hardly any.
                      //
                      // Divided into steps of one per cent, so an arrow key is
                      // a fine adjustment -- without divisions a key press is a
                      // tenth of the whole track. The ticks would be a solid
                      // bar at that density, so they are left undrawn.
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(tickMarkShape: SliderTickMarkShape.noTickMark),
                        child: Slider(
                          value: math.log(_frame.zoom).clamp(0.0, math.log(_frame.maxZoom)),
                          max: math.log(_frame.maxZoom),
                          divisions: math.max(1, (math.log(_frame.maxZoom) / math.log(1 + _zoomStep)).ceil()),
                          semanticFormatterCallback: (value) => 'Zoom ${(math.exp(value) * 100).round()} per cent',
                          onChanged: (value) => setState(() => _frame = _frame.zoomedTo(math.exp(value))),
                        ),
                      ),
                    ),
                    const Icon(Icons.zoom_in, size: 20),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      // How much is kept sits at the left of the footer, as the numbers alone;
      // what they are a part of is in the tooltip, and what a screen reader says.
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        Tooltip(
          message: 'Keeps $keeps of the ${image.width} × ${image.height} picture',
          child: Text(
            keeps,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _confirm, child: const Text('Use this part')),
          ],
        ),
      ],
    );
  }
}

/// The picture, as large as it fits, with the square drawn over it and
/// everything outside the square dimmed.
class _CropSurface extends StatelessWidget {
  const _CropSurface({
    required this.image,
    required this.frame,
    required this.onGrab,
    required this.onDrag,
  });

  final ui.Image image;
  final CropFrame frame;

  /// A press, in picture pixels.
  final ValueChanged<_Touch> onGrab;

  /// The pointer moved with the press still down, in picture pixels.
  final ValueChanged<_Touch> onDrag;

  /// A point on the surface, in the picture's pixels, with a snap's reach there.
  static _Touch _touch(Offset local, double scale) =>
      (at: local / scale, reach: _snapReach / scale);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final scale = math.min(
          box.maxWidth / image.width,
          box.maxHeight / image.height,
        );
        final shown = Size(image.width * scale, image.height * scale);

        return Center(
          child: SizedBox.fromSize(
            size: shown,
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Down rather than start: a click that never moves has to
                // place the square too, and a pan only starts after it has.
                onPanDown: (details) => onGrab(_touch(details.localPosition, scale)),
                onPanUpdate: (details) => onDrag(_touch(details.localPosition, scale)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RawImage(
                      image: image,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                    ),
                    CustomPaint(
                      painter: _FramePainter(
                        Rect.fromLTWH(
                          frame.region.left * scale,
                          frame.region.top * scale,
                          frame.region.width * scale,
                          frame.region.height * scale,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FramePainter extends CustomPainter {
  const _FramePainter(this.frame);

  /// The square, in the painted box's own pixels.
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    // Everything but the square, dimmed: even-odd leaves the hole undimmed.
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(frame);
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));

    // A dark line outside a light one, so the edge shows against a white sky
    // and a black one alike.
    canvas.drawRect(
      frame.inflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x99000000),
    );
    canvas.drawRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}
