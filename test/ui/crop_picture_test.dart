import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/features/edit/crop_frame.dart';
import 'package:marmelade/features/edit/crop_picture.dart';
import 'package:path/path.dart' as p;

/// Choosing which part of a picture that is not square a tile keeps.
///
/// Three things here that want looking at separately. *Where the square is* is
/// plain geometry and is checked as such. *What gets cut* is checked on real
/// pixels -- a picture made of solid bands, so that where a cut came from can be
/// read back off its colours instead of being taken on trust. And *the dialog*
/// is checked by what it hands back, which is the only thing a caller sees.
void main() {
  const red = Color(0xFFFF0000);
  const green = Color(0xFF00FF00);
  const blue = Color(0xFF0000FF);

  group('what needs choosing', () {
    test('a square picture does not', () {
      expect(isSquareEnough(1000, 1000), isTrue);
    });

    test('nor does one a few pixels off, which a tile cannot tell apart', () {
      expect(isSquareEnough(1000, 985), isTrue);
      expect(isSquareEnough(985, 1000), isTrue);
      expect(isSquareEnough(1200, 1190), isTrue);
    });

    test('a picture that is plainly wider or taller does', () {
      expect(isSquareEnough(1000, 900), isFalse);
      expect(isSquareEnough(900, 1000), isFalse);
      expect(isSquareEnough(1920, 1080), isFalse);
      expect(isSquareEnough(600, 800), isFalse);
    });

    test('the line is two per cent of the longer side', () {
      expect(isSquareEnough(1000, 980), isTrue, reason: 'exactly two per cent');
      expect(isSquareEnough(1000, 979), isFalse);
    });

    test('a picture with nothing in it is left alone, not asked about', () {
      expect(isSquareEnough(0, 0), isTrue);
      expect(isSquareEnough(500, 0), isTrue);
      expect(isSquareEnough(0, 500), isTrue);
    });
  });

  group('the square', () {
    const wide = Size(600, 200);
    const tall = Size(200, 600);

    test('starts as the biggest one, in the middle: what a tile would show',
        () {
      expect(CropFrame.centred(wide).region, const Rect.fromLTWH(200, 0, 200, 200));
      expect(CropFrame.centred(tall).region, const Rect.fromLTWH(0, 200, 200, 200));
      expect(
        CropFrame.centred(const Size(300, 300)).region,
        const Rect.fromLTWH(0, 0, 300, 300),
      );
    });

    test('slides along the longer side and cannot slide along the other', () {
      final frame = CropFrame.centred(wide);

      expect(frame.movedBy(const Offset(50, 80)).origin, const Offset(250, 0));
      expect(frame.movedBy(const Offset(-30, -80)).origin, const Offset(170, 0));
      expect(
        CropFrame.centred(tall).movedBy(const Offset(40, 50)).origin,
        const Offset(0, 250),
      );
    });

    test('never leaves the picture, however far it is pushed', () {
      final frame = CropFrame.centred(wide);

      expect(frame.movedTo(const Offset(-500, 0)).origin, Offset.zero);
      expect(frame.movedTo(const Offset(5000, 0)).origin, const Offset(400, 0));
      expect(frame.movedBy(const Offset(9999, 0)).region.right, 600);
    });

    test('can be centred on a point, as near as the picture lets it be', () {
      final frame = CropFrame.centred(wide);

      expect(frame.centredOn(const Offset(300, 100)).origin, const Offset(200, 0));
      expect(frame.centredOn(const Offset(130, 100)).origin, const Offset(30, 0));
      expect(frame.centredOn(const Offset(20, 100)).origin, Offset.zero,
          reason: 'there is no room for a square centred that near the edge');
      expect(frame.centredOn(const Offset(590, 100)).origin, const Offset(400, 0));
    });

    test('zooming makes it smaller about its middle', () {
      final zoomed = CropFrame.centred(wide).zoomedTo(2);

      expect(zoomed.zoom, 2);
      expect(zoomed.side, 100);
      expect(zoomed.centre, const Offset(300, 100));
      expect(zoomed.region, const Rect.fromLTWH(250, 50, 100, 100));
    });

    test('zooming back out cannot leave it hanging over an edge', () {
      final atTheEdge = CropFrame.centred(wide).zoomedTo(2).movedTo(const Offset(500, 50));
      expect(atTheEdge.region.right, 600);

      final out = atTheEdge.zoomedTo(1);

      expect(out.side, 200);
      expect(out.region, const Rect.fromLTWH(400, 0, 200, 200));
    });

    test('cannot be zoomed past what is left to look at, or past 1', () {
      final frame = CropFrame.centred(wide);

      // 200 across, and 64 is as small as it goes.
      expect(frame.maxZoom, closeTo(200 / 64, 1e-9));
      expect(frame.zoomedTo(99).side, closeTo(64, 1e-9));
      expect(frame.zoomedTo(0.2).zoom, 1);
    });

    test('is never deeper than four times, however big the picture', () {
      expect(CropFrame.centred(const Size(4000, 3000)).maxZoom, CropFrame.deepestZoom);
    });

    test('cannot be zoomed at all in a picture that is already tiny', () {
      final tiny = CropFrame.centred(const Size(60, 40));

      expect(tiny.maxZoom, 1);
      expect(tiny.zoomedTo(3).zoom, 1);
    });

    test('is cut on whole pixels, inside the picture', () {
      // An odd width leaves the middle half a pixel off.
      final frame = CropFrame.centred(const Size(601, 200));
      expect(frame.region.left, 200.5);

      final cut = frame.pixelRegion;
      expect(cut.left, cut.left.roundToDouble());
      expect(cut.width, 200);
      expect(cut.right, lessThanOrEqualTo(601));

      final farRight = frame.movedTo(const Offset(9999, 0)).pixelRegion;
      expect(farRight.right, 601);
      expect(farRight.left, 401);
    });

    test('rounding never pushes the cut a pixel past the edge', () {
      // 201 across, zoomed to 100.5: at the far edge the corner is at 499.5 and
      // rounds up, and the side is 100.5 and rounds up too -- 601 of a 600-pixel
      // picture, if each were rounded on its own.
      final frame = CropFrame.centred(const Size(600, 201)).zoomedTo(2);

      final right = frame.movedTo(const Offset(9999, 0));
      expect(right.region.right, 600);
      expect(right.pixelRegion.right, lessThanOrEqualTo(600));
      expect(right.pixelRegion.width, 101);

      final bottom = frame.movedTo(const Offset(0, 9999));
      expect(bottom.region.bottom, 201);
      expect(bottom.pixelRegion.bottom, lessThanOrEqualTo(201));
    });

    test('is the same square when it is asked for the same way', () {
      expect(CropFrame.centred(wide), CropFrame.centred(wide));
      expect(CropFrame.centred(wide).hashCode, CropFrame.centred(wide).hashCode);
      expect(CropFrame.centred(wide), isNot(CropFrame.centred(wide).zoomedTo(2)));
    });

    group('pulled to the middle of the picture', () {
      // In a 600 by 200 picture the biggest square, 200 across, is centred with
      // its corner at 200.
      final frame = CropFrame.centred(wide);

      test('along an axis it is near enough on', () {
        expect(frame.snapToMiddle(const Offset(208, 0), reach: 10), const Offset(200, 0));
        expect(frame.snapToMiddle(const Offset(192, 0), reach: 10), const Offset(200, 0));
      });

      test('and left where it is when it is not', () {
        expect(frame.snapToMiddle(const Offset(212, 0), reach: 10), const Offset(212, 0));
        expect(frame.snapToMiddle(const Offset(188, 0), reach: 10), const Offset(188, 0));
        expect(frame.snapToMiddle(const Offset(40, 0), reach: 10), const Offset(40, 0));
      });

      test('the reach itself is inside it', () {
        expect(frame.snapToMiddle(const Offset(210, 0), reach: 10), const Offset(200, 0));
        expect(frame.snapToMiddle(const Offset(190, 0), reach: 10), const Offset(200, 0));
        expect(frame.snapToMiddle(const Offset(210.5, 0), reach: 10), const Offset(210.5, 0));
      });

      test('a reach of nothing is only the middle itself', () {
        expect(frame.snapToMiddle(const Offset(200, 0), reach: 0), const Offset(200, 0));
        expect(frame.snapToMiddle(const Offset(200.5, 0), reach: 0), const Offset(200.5, 0));
      });

      test('is decided one axis at a time', () {
        // 800 by 400, zoomed to half: 200 across, centred with its corner at
        // 300 across and 100 down.
        final zoomed = CropFrame.centred(const Size(800, 400)).zoomedTo(2);
        expect(zoomed.side, 200);

        // Near in height only.
        expect(zoomed.snapToMiddle(const Offset(600, 104), reach: 10), const Offset(600, 100));
        // Near in width only.
        expect(zoomed.snapToMiddle(const Offset(304, 50), reach: 10), const Offset(300, 50));
        // Near in both.
        expect(zoomed.snapToMiddle(const Offset(304, 96), reach: 10), const Offset(300, 100));
        // Near in neither.
        expect(zoomed.snapToMiddle(const Offset(600, 50), reach: 10), const Offset(600, 50));
      });

      test('means the middle of the square, not its corner, so a smaller square '
          'has a different corner to snap to', () {
        // Half the size, 100 across: centred means a corner at 250 and 50.
        final small = frame.zoomedTo(2);
        expect(small.side, 100);

        expect(small.snapToMiddle(const Offset(254, 54), reach: 10), const Offset(250, 50));
        // Where the corner of the big square was is nowhere near for this one.
        expect(small.snapToMiddle(const Offset(200, 0), reach: 10), const Offset(200, 0));
      });

      test('lands somewhere the square fits, so there is nothing left to keep in',
          () {
        for (final size in [wide, tall, const Size(800, 400)]) {
          for (final zoom in [1.0, 2.0, 3.0]) {
            final square = CropFrame.centred(size).zoomedTo(zoom);
            // A reach longer than the picture: everything is pulled to the middle.
            final snapped = square.snapToMiddle(const Offset(500, 500), reach: 1000);

            expect(square.movedTo(snapped).origin, snapped, reason: '$size at $zoom');
            expect(square.movedTo(snapped).centre,
                Offset(size.width / 2, size.height / 2), reason: '$size at $zoom');
          }
        }
      });
    });
  });

  /// Solid bands side by side (or one above another), so a cut can be told by
  /// its colour.
  Future<ui.Image> bands(
    int width,
    int height,
    List<Color> colours, {
    Axis along = Axis.horizontal,
  }) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final length = along == Axis.horizontal ? width : height;
    final each = length / colours.length;
    for (var i = 0; i < colours.length; i++) {
      canvas.drawRect(
        along == Axis.horizontal
            ? Rect.fromLTWH(i * each, 0, each, height.toDouble())
            : Rect.fromLTWH(0, i * each, width.toDouble(), each),
        Paint()
          ..color = colours[i]
          ..isAntiAlias = false,
      );
    }
    return recorder.endRecording().toImage(width, height);
  }

  Future<Uint8List> encode(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  /// The colour at one pixel, read back out of a decoded picture.
  Future<Color> pixel(ui.Image image, int x, int y) async {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final at = (y * image.width + x) * 4;
    return Color.fromARGB(
      data.getUint8(at + 3),
      data.getUint8(at),
      data.getUint8(at + 1),
      data.getUint8(at + 2),
    );
  }

  group('cutting it', () {
    testWidgets('keeps exactly the part asked for', (tester) async {
      await tester.runAsync(() async {
        final image = await bands(600, 200, [red, green, blue]);

        for (final (left, colour) in [(0.0, red), (200.0, green), (400.0, blue)]) {
          final png = await cropToSquarePng(image, Rect.fromLTWH(left, 0, 200, 200));
          final cut = await decodeImageFromList(png!);

          expect((cut.width, cut.height), (200, 200), reason: 'from $left');
          for (final (x, y) in [(0, 0), (199, 0), (100, 100), (0, 199), (199, 199)]) {
            expect(await pixel(cut, x, y), colour, reason: '$x,$y of the cut from $left');
          }
          cut.dispose();
        }
        image.dispose();
      });
    });

    testWidgets('takes a square from the middle of a tall picture too',
        (tester) async {
      await tester.runAsync(() async {
        final image = await bands(200, 600, [red, green, blue], along: Axis.vertical);

        final png = await cropToSquarePng(image, const Rect.fromLTWH(0, 200, 200, 200));
        final cut = await decodeImageFromList(png!);

        expect(await pixel(cut, 100, 100), green);
        expect(await pixel(cut, 0, 0), green);
        expect(await pixel(cut, 199, 199), green);
      });
    });

    testWidgets('a smaller square is cut at its own size, never enlarged',
        (tester) async {
      await tester.runAsync(() async {
        final image = await bands(600, 200, [red, green, blue]);

        final png = await cropToSquarePng(image, const Rect.fromLTWH(250, 50, 100, 100));
        final cut = await decodeImageFromList(png!);

        expect((cut.width, cut.height), (100, 100));
        expect(await pixel(cut, 50, 50), green);
      });
    });

    testWidgets('a big one is brought down to the most a picture is kept at',
        (tester) async {
      await tester.runAsync(() async {
        final image = await bands(600, 200, [red, green, blue]);

        final png = await cropToSquarePng(
          image,
          const Rect.fromLTWH(200, 0, 200, 200),
          maxSide: 64,
        );
        final cut = await decodeImageFromList(png!);

        expect((cut.width, cut.height), (64, 64));
        expect(await pixel(cut, 32, 32), green);
        expect(await pixel(cut, 2, 2), green);
        expect(await pixel(cut, 61, 61), green);
      });
    });

    testWidgets('keeps at most cropMaxSide across by default', (tester) async {
      await tester.runAsync(() async {
        final image = await bands(2400, 1200, [red, green]);

        final png = await cropToSquarePng(image, const Rect.fromLTWH(0, 0, 1200, 1200));
        final cut = await decodeImageFromList(png!);

        expect(cut.width, cropMaxSide);
        expect(cut.height, cropMaxSide);
      });
    });

    testWidgets('a square hanging over the edge is pulled back inside, not '
        'refused', (tester) async {
      await tester.runAsync(() async {
        final image = await bands(600, 200, [red, green, blue]);

        final png = await cropToSquarePng(image, const Rect.fromLTWH(500, 0, 200, 200));
        final cut = await decodeImageFromList(png!);

        expect((cut.width, cut.height), (200, 200));
        expect(await pixel(cut, 100, 100), blue);
      });
    });

    testWidgets('a rectangle that is not square is cut by its shorter side',
        (tester) async {
      await tester.runAsync(() async {
        final image = await bands(600, 200, [red, green, blue]);

        final png = await cropToSquarePng(image, const Rect.fromLTWH(0, 0, 450, 200));
        final cut = await decodeImageFromList(png!);

        expect((cut.width, cut.height), (200, 200));
      });
    });

    testWidgets('the same cut twice is the same bytes, so the store finds the '
        'first', (tester) async {
      await tester.runAsync(() async {
        final image = await bands(600, 200, [red, green, blue]);
        const region = Rect.fromLTWH(200, 0, 200, 200);

        final first = await cropToSquarePng(image, region);
        final second = await cropToSquarePng(image, region);

        expect(first, second);
      });
    });
  });

  group('asking about a file', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('marmelade_crop_'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold a decode open a moment longer.
      }
    });

    Future<File> write(String name, ui.Image image) async {
      final file = File(p.join(dir.path, name));
      await file.writeAsBytes(await encode(image));
      return file;
    }

    testWidgets('a square one is not asked about at all', (tester) async {
      await tester.runAsync(() async {
        final file = await write('square.png', await bands(200, 200, [red, blue]));
        var asked = 0;

        final choice = await chooseSquare(file, ask: (image) async {
          asked++;
          return null;
        });

        expect(choice, isA<WholePicture>());
        expect(asked, 0);
      });
    });

    testWidgets('nor is one a few pixels off square', (tester) async {
      await tester.runAsync(() async {
        final file = await write('almost.png', await bands(200, 196, [red, blue]));
        var asked = 0;

        final choice = await chooseSquare(file, ask: (image) async {
          asked++;
          return null;
        });

        expect(choice, isA<WholePicture>());
        expect(asked, 0);
      });
    });

    testWidgets('one that is not is shown, and what is chosen is cut',
        (tester) async {
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquare(file, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(400, 0, 200, 200);
        });

        expect((shown!.width, shown!.height), (600, 200));
        final cut = await decodeImageFromList((choice as CroppedPicture).png);
        expect((cut.width, cut.height), (200, 200));
        expect(await pixel(cut, 100, 100), blue);
      });
    });

    testWidgets('a region is cut whatever it covers: only choosing again can '
        'leave a picture as it is', (tester) async {
      // The dialog never answers with the whole of a picture that is not square.
      // But if it did, on the way in that must not read as backing out, which
      // would lose the picture the person had just chosen.
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));

        final choice = await chooseSquare(
          file,
          ask: (image) async => const Rect.fromLTWH(0, 0, 600, 200),
        );

        expect(choice, isA<CroppedPicture>());
      });
    });

    testWidgets('the decoded picture is let go of once it has been cut',
        (tester) async {
      // A 4000-pixel wallpaper is thirty-odd megabytes decoded.
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        await chooseSquare(file, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(0, 0, 200, 200);
        });

        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('backing out of the question is no picture, not the whole one',
        (tester) async {
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquare(file, ask: (image) async {
          shown = image;
          return null;
        });

        expect(choice, isA<NoPicture>());
        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('a file that cannot be read is sent on as it was, unasked',
        (tester) async {
      // The header of a 400 by 200 PNG with nothing after it: the probe is
      // satisfied and the decoder is not.
      final header = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(Uint8List(25)
          ..buffer.asByteData().setUint32(0, 13)
          ..setRange(4, 8, 'IHDR'.codeUnits)
          ..buffer.asByteData().setUint32(8, 400)
          ..buffer.asByteData().setUint32(12, 200))
        ..add(List.filled(40, 7));
      final file = File(p.join(dir.path, 'broken.png'))..writeAsBytesSync(header.toBytes());

      await tester.runAsync(() async {
        var asked = 0;

        final choice = await chooseSquare(file, ask: (image) async {
          asked++;
          return null;
        });

        expect(choice, isA<WholePicture>());
        expect(asked, 0);
      });
    });

    testWidgets('a file that is not there is sent on too, for the store to '
        'refuse', (tester) async {
      await tester.runAsync(() async {
        final choice = await chooseSquare(
          File(p.join(dir.path, 'gone.png')),
          ask: (image) async => fail('there is nothing to ask about'),
        );

        expect(choice, isA<WholePicture>());
      });
    });
  });

  group('asking about a picture held in memory', () {
    // The same question as for a file, put to bytes that never were one: a
    // photo fetched from a page. A picture is treated alike wherever it came
    // from.
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('marmelade_crop_bytes_'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold a decode open a moment longer.
      }
    });

    testWidgets('a square one is not asked about at all', (tester) async {
      await tester.runAsync(() async {
        final bytes = await encode(await bands(200, 200, [red, blue]));
        var asked = 0;

        final choice = await chooseSquareOfBytes(bytes, ask: (image) async {
          asked++;
          return null;
        });

        expect(choice, isA<WholePicture>());
        expect(asked, 0);
      });
    });

    testWidgets('nor is one a few pixels off square', (tester) async {
      await tester.runAsync(() async {
        final bytes = await encode(await bands(200, 196, [red, blue]));
        var asked = 0;

        final choice = await chooseSquareOfBytes(bytes, ask: (image) async {
          asked++;
          return null;
        });

        expect(choice, isA<WholePicture>());
        expect(asked, 0);
      });
    });

    testWidgets('one that is not is shown, and what is chosen is cut',
        (tester) async {
      await tester.runAsync(() async {
        final bytes = await encode(await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquareOfBytes(bytes, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(400, 0, 200, 200);
        });

        expect((shown!.width, shown!.height), (600, 200));
        final cut = await decodeImageFromList((choice as CroppedPicture).png);
        expect((cut.width, cut.height), (200, 200));
        expect(await pixel(cut, 100, 100), blue);
      });
    });

    testWidgets('the decoded picture is let go of once it has been cut',
        (tester) async {
      await tester.runAsync(() async {
        final bytes = await encode(await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        await chooseSquareOfBytes(bytes, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(0, 0, 200, 200);
        });

        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('backing out of the question is no picture, not the whole one',
        (tester) async {
      await tester.runAsync(() async {
        final bytes = await encode(await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquareOfBytes(bytes, ask: (image) async {
          shown = image;
          return null;
        });

        expect(choice, isA<NoPicture>());
        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('bytes that are no picture at all are sent on as they were, '
        'unasked', (tester) async {
      await tester.runAsync(() async {
        final choice = await chooseSquareOfBytes(
          Uint8List.fromList(List.filled(64, 7)),
          ask: (image) async => fail('there is nothing to ask about'),
        );

        expect(choice, isA<WholePicture>());
      });
    });

    testWidgets('a header that promised more than the body delivered is sent '
        'on too', (tester) async {
      // The header of a 400 by 200 PNG with nothing after it: the probe is
      // satisfied and the decoder is not.
      final header = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(Uint8List(25)
          ..buffer.asByteData().setUint32(0, 13)
          ..setRange(4, 8, 'IHDR'.codeUnits)
          ..buffer.asByteData().setUint32(8, 400)
          ..buffer.asByteData().setUint32(12, 200))
        ..add(List.filled(40, 7));

      await tester.runAsync(() async {
        var asked = 0;

        final choice = await chooseSquareOfBytes(header.toBytes(), ask: (image) async {
          asked++;
          return null;
        });

        expect(choice, isA<WholePicture>());
        expect(asked, 0);
      });
    });

    testWidgets('cuts exactly what the same picture would have been cut to as '
        'a file', (tester) async {
      await tester.runAsync(() async {
        final bytes = await encode(await bands(600, 200, [red, green, blue]));
        final file = File(p.join(dir.path, 'same.png'))..writeAsBytesSync(bytes);
        Future<Rect?> ask(ui.Image image) async => const Rect.fromLTWH(200, 0, 200, 200);

        final fromFile = await chooseSquare(file, ask: ask);
        final fromBytes = await chooseSquareOfBytes(bytes, ask: ask);

        expect((fromBytes as CroppedPicture).png, (fromFile as CroppedPicture).png);
      });
    });
  });

  group('asking again about a picture in use', () {
    // Pressing Crop on a picture that is already the picture. Asked about
    // whether or not it is square, and answered in its own terms: leave it, cut
    // it, or it could not be opened.
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('marmelade_recrop_'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may hold a decode open a moment longer.
      }
    });

    Future<File> write(String name, ui.Image image) async {
      final file = File(p.join(dir.path, name));
      await file.writeAsBytes(await encode(image));
      return file;
    }

    testWidgets('asks about a square one, which it was not when it was picked',
        (tester) async {
      await tester.runAsync(() async {
        final file = await write('square.png', await bands(300, 300, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquareAgain(file, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(100, 100, 100, 100);
        });

        expect((shown!.width, shown!.height), (300, 300));
        final cut = await decodeImageFromList((choice as CroppedPicture).png);
        expect((cut.width, cut.height), (100, 100));
        expect(await pixel(cut, 50, 50), green);
      });
    });

    testWidgets('and about one a few pixels off square', (tester) async {
      await tester.runAsync(() async {
        final file = await write('almost.png', await bands(200, 196, [red, blue]));
        var asked = 0;

        await chooseSquareAgain(file, ask: (image) async {
          asked++;
          return null;
        });

        expect(asked, 1);
      });
    });

    testWidgets('cuts a picture that is not square as it is cut on the way in',
        (tester) async {
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));
        const region = Rect.fromLTWH(400, 0, 200, 200);

        final again = await chooseSquareAgain(file, ask: (image) async => region);
        final first = await chooseSquare(file, ask: (image) async => region);

        expect((again as CroppedPicture).png, (first as CroppedPicture).png);
      });
    });

    testWidgets('keeping all of a picture leaves it as it is, rather than '
        'handing back a copy of it', (tester) async {
      await tester.runAsync(() async {
        final file = await write('square.png', await bands(300, 300, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquareAgain(file, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(0, 0, 300, 300);
        });

        expect(choice, isA<NoPicture>());
        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('and so does a square that reaches past it, which is all of it '
        'too', (tester) async {
      await tester.runAsync(() async {
        final file = await write('square.png', await bands(300, 300, [red, blue]));

        final choice = await chooseSquareAgain(
          file,
          ask: (image) async => const Rect.fromLTWH(-5, -5, 400, 400),
        );

        expect(choice, isA<NoPicture>());
      });
    });

    testWidgets('a square one pixel short of all of it is a cut', (tester) async {
      await tester.runAsync(() async {
        final file = await write('square.png', await bands(300, 300, [red, blue]));

        final choice = await chooseSquareAgain(
          file,
          ask: (image) async => const Rect.fromLTWH(1, 1, 299, 299),
        );

        final cut = await decodeImageFromList((choice as CroppedPicture).png);
        expect((cut.width, cut.height), (299, 299));
      });
    });

    testWidgets('a region that misses an edge by a pixel, whichever edge, is a '
        'cut', (tester) async {
      await tester.runAsync(() async {
        final file = await write('square.png', await bands(300, 300, [red, blue]));

        for (final (edge, region) in [
          ('top', const Rect.fromLTWH(0, 1, 300, 299)),
          ('left', const Rect.fromLTWH(1, 0, 299, 300)),
          ('right', const Rect.fromLTWH(0, 0, 299, 300)),
          ('bottom', const Rect.fromLTWH(0, 0, 300, 299)),
        ]) {
          final choice = await chooseSquareAgain(file, ask: (image) async => region);

          expect(choice, isA<CroppedPicture>(), reason: 'missing the $edge');
        }
      });
    });

    testWidgets('a part from the edge, even one that touches three sides, is a '
        'cut', (tester) async {
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));

        // Touches the left, top and bottom: all of the height, not of the width.
        final choice = await chooseSquareAgain(
          file,
          ask: (image) async => const Rect.fromLTWH(0, 0, 200, 200),
        );

        expect(choice, isA<CroppedPicture>());
      });
    });

    testWidgets('backing out leaves it as it is, and lets the picture go',
        (tester) async {
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        final choice = await chooseSquareAgain(file, ask: (image) async {
          shown = image;
          return null;
        });

        expect(choice, isA<NoPicture>());
        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('lets the picture go once it has been cut', (tester) async {
      await tester.runAsync(() async {
        final file = await write('wide.png', await bands(600, 200, [red, green, blue]));
        ui.Image? shown;

        await chooseSquareAgain(file, ask: (image) async {
          shown = image;
          return const Rect.fromLTWH(0, 0, 200, 200);
        });

        expect(shown!.debugDisposed, isTrue);
      });
    });

    testWidgets('a file that is not there cannot be cut, and is not asked about',
        (tester) async {
      await tester.runAsync(() async {
        final choice = await chooseSquareAgain(
          File(p.join(dir.path, 'gone.png')),
          ask: (image) async => fail('there is nothing to ask about'),
        );

        expect(choice, isA<WholePicture>());
      });
    });

    testWidgets('nor is one that is no picture at all', (tester) async {
      await tester.runAsync(() async {
        final file = File(p.join(dir.path, 'text.png'))
          ..writeAsBytesSync(List.filled(64, 7));

        final choice = await chooseSquareAgain(
          file,
          ask: (image) async => fail('there is nothing to ask about'),
        );

        expect(choice, isA<WholePicture>());
      });
    });
  });

  test('a cut is recorded as the part chosen by hand, and says what it was cut '
      'from', () {
    // Kept beside "chosen by hand", the words a whole picture is recorded
    // under: the image row is where it is remembered that a cut was somebody's
    // choice and not what a file said.
    expect(cutSource('C:/pictures/wide.png'),
        'cut out by hand: C:/pictures/wide.png');
  });

  group('the dialog', () {
    /// What the dialog said once it closed.
    final answers = <Rect?>[];
    var closed = false;

    setUp(() {
      answers.clear();
      closed = false;
    });

    Future<ui.Image> pictureOf(
      WidgetTester tester,
      int width,
      int height,
    ) async {
      final image = (await tester.runAsync(
        () => bands(width, height, [red, green, blue]),
      ))!;
      addTearDown(image.dispose);
      return image;
    }

    Future<void> open(WidgetTester tester, ui.Image image) async {
      await tester.binding.setSurfaceSize(const Size(1000, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    answers.add(await showCropPicture(context, image: image));
                    closed = true;
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    /// Where a point of the picture, in its own pixels, is on the screen.
    Offset at(WidgetTester tester, ui.Image image, double x, double y) {
      final shown = tester.getRect(find.byType(RawImage));
      final scale = shown.width / image.width;
      return shown.topLeft + Offset(x, y) * scale;
    }

    Future<void> use(WidgetTester tester) async {
      await tester.tap(find.text('Use this part'));
      await tester.pumpAndSettle();
    }

    testWidgets('opens on the biggest square, in the middle, so accepting it '
        'unchanged is the same as not being asked', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await use(tester);

      expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
    });

    testWidgets('on a picture that is square it opens on all of it, and can be '
        'zoomed into', (tester) async {
      // Which is what Crop on a picture already in use is for.
      final image = await pictureOf(tester, 300, 300);
      await open(tester, image);

      await use(tester);
      expect(answers.single, const Rect.fromLTWH(0, 0, 300, 300));

      answers.clear();
      await open(tester, image);
      await tester.drag(find.byType(Slider), const Offset(2000, 0));
      await tester.pumpAndSettle();
      await use(tester);
      expect(answers.single!.width, lessThan(300));
      expect(answers.single!.center.dx, closeTo(150, 1));
      expect(answers.single!.center.dy, closeTo(150, 1));
    });

    testWidgets('shows the whole picture, as large as the room allows',
        (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      final shown = tester.getSize(find.byType(RawImage));
      expect(shown.width / shown.height, closeTo(3, 1e-6),
          reason: 'in its own proportions');
      expect(shown.width, greaterThan(500));
    });

    group('says how much of the picture is kept', () {
      testWidgets('as the numbers alone', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        expect(find.text('200 × 200'), findsOneWidget);
        // No sentence round them, and nothing about what they are a part of.
        expect(find.textContaining('Keeps'), findsNothing);
        expect(find.textContaining('600 × 200'), findsNothing);
      });

      testWidgets('in the footer, at the left of the buttons', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        final footer = find.ancestor(
          of: find.text('200 × 200'),
          matching: find.byType(OverflowBar),
        );
        expect(footer, findsOneWidget);
        expect(find.descendant(of: footer, matching: find.text('Cancel')), findsOneWidget);
        expect(find.descendant(of: footer, matching: find.text('Use this part')),
            findsOneWidget);
        expect(
          tester.getTopLeft(find.text('200 × 200')).dx,
          lessThan(tester.getTopLeft(find.text('Cancel')).dx),
        );
        expect(
          tester.widget<AlertDialog>(find.byType(AlertDialog)).actionsAlignment,
          MainAxisAlignment.spaceBetween,
          reason: 'the numbers at one end and the buttons at the other',
        );
      });

      testWidgets('lined up with the text above the picture', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        expect(
          tester.getTopLeft(find.text('200 × 200')).dx,
          closeTo(tester.getTopLeft(find.textContaining('Drag the square')).dx, 1),
        );
      });

      testWidgets('and what they are a part of is in a tooltip', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        expect(find.byTooltip('Keeps 200 × 200 of the 600 × 200 picture'),
            findsOneWidget);
      });

      testWidgets('the footer keeps both buttons at the right, Cancel first',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        expect(
          tester.getTopLeft(find.text('Cancel')).dx,
          lessThan(tester.getTopLeft(find.text('Use this part')).dx),
        );
        // And the pair is at the right of the dialog's footer, not the middle:
        // flush with the right edge of the body above it.
        final body = tester.getRect(find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 560 && w.height == 470,
        ));
        expect(tester.getRect(find.widgetWithText(FilledButton, 'Use this part')).right,
            closeTo(body.right, 1));
      });
    });

    testWidgets('dragging moves the square with the pointer, not to it',
        (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      // Held a little left of the middle of the square, and carried 30 pixels
      // of the picture to the left.
      await tester.dragFrom(
        at(tester, image, 260, 100),
        at(tester, image, 230, 100) - at(tester, image, 260, 100),
      );
      await tester.pumpAndSettle();
      await use(tester);

      expect(answers.single!.left, closeTo(170, 1.5));
      expect(answers.single!.width, 200);
    });

    testWidgets('cannot be dragged out of the picture', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.dragFrom(at(tester, image, 300, 100), const Offset(900, 0));
      await tester.pumpAndSettle();
      await use(tester);

      expect(answers.single, const Rect.fromLTWH(400, 0, 200, 200));
    });

    testWidgets('dragging up and down changes nothing when the square is as '
        'tall as the picture', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.dragFrom(at(tester, image, 300, 100), const Offset(0, 60));
      await tester.pumpAndSettle();
      await use(tester);

      expect(answers.single!.top, 0);
      expect(answers.single!.left, 200);
    });

    testWidgets('a tall picture slides the other way', (tester) async {
      final image = await pictureOf(tester, 200, 600);
      await open(tester, image);

      await tester.dragFrom(at(tester, image, 100, 300), const Offset(0, 40));
      await tester.pumpAndSettle();
      await use(tester);

      expect(answers.single!.left, 0);
      expect(answers.single!.top, greaterThan(200));
    });

    testWidgets('a click beside the square puts it there', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.tapAt(at(tester, image, 130, 100));
      await tester.pumpAndSettle();
      await use(tester);

      // Centred on the click: 130 across from the left, so 30 from the edge.
      expect(answers.single!.left, closeTo(30, 1.5));
    });

    testWidgets('a click beside it near an edge puts it as near as it can '
        'go', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.tapAt(at(tester, image, 10, 100));
      await tester.pumpAndSettle();
      await use(tester);

      expect(answers.single!.left, 0);
    });

    testWidgets('a click inside the square leaves it where it is', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.tapAt(at(tester, image, 250, 100));
      await tester.pumpAndSettle();
      await use(tester);

      expect(answers.single!.left, 200);
    });

    testWidgets('the arrow keys nudge it, a few per cent of its side at a time',
        (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await use(tester);

      // 4 per cent of 200 is 8 pixels: two left, one right.
      expect(answers.single!.left, 192);
    });

    testWidgets('the vertical arrows do nothing where there is no room, and '
        'something where there is', (tester) async {
      final wide = await pictureOf(tester, 600, 200);
      await open(tester, wide);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await use(tester);
      expect(answers.single!.top, 0);

      answers.clear();
      final tall = await pictureOf(tester, 200, 600);
      await open(tester, tall);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await use(tester);
      expect(answers.single!.top, 208);
    });

    testWidgets('Enter takes it, from where the keys left it', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      expect(answers.single!.left, 208);
    });

    testWidgets('zooming shrinks the square about its middle', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.drag(find.byType(Slider), const Offset(2000, 0));
      await tester.pumpAndSettle();
      await use(tester);

      final region = answers.single!;
      expect(region.width, 64, reason: 'as small as a square goes');
      expect(region.height, 64);
      expect(region.center.dx, closeTo(300, 1));
      expect(region.center.dy, closeTo(100, 1));
    });

    testWidgets('the numbers follow the zoom', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.drag(find.byType(Slider), const Offset(2000, 0));
      await tester.pumpAndSettle();

      expect(find.text('64 × 64'), findsOneWidget);
      expect(find.text('200 × 200'), findsNothing);
      expect(find.byTooltip('Keeps 64 × 64 of the 600 × 200 picture'), findsOneWidget);
    });

    testWidgets('the hint says what the wheel and Ctrl do', (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      expect(find.textContaining('Scroll to zoom'), findsOneWidget);
      expect(find.textContaining('hold Ctrl while dragging'), findsOneWidget);
    });

    group('the wheel', () {
      /// A turn of the wheel with the pointer at [position], [dy] being negative
      /// for up -- as it is in the events a mouse makes.
      Future<void> scroll(
        WidgetTester tester,
        Offset position,
        double dy, {
        double dx = 0,
      }) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: Offset(dx, dy)),
        );
        await tester.pump();
      }

      testWidgets('scrolling up zooms in about the middle of the square',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, at(tester, image, 300, 100), -100);
        await use(tester);

        final region = answers.single!;
        expect(region.width, lessThan(200), reason: 'smaller: zoomed in');
        expect(region.width, greaterThan(150),
            reason: 'a notch is a fifth or so, not a leap');
        expect(region.height, region.width);
        expect(region.center.dx, closeTo(300, 1));
        expect(region.center.dy, closeTo(100, 1));
      });

      testWidgets('scrolling down zooms out again', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, at(tester, image, 300, 100), -100);
        await scroll(tester, at(tester, image, 300, 100), 100);
        await use(tester);

        expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
      });

      testWidgets('it is the same share further in each time', (tester) async {
        final image = await pictureOf(tester, 4000, 1000);
        await open(tester, image);
        final over = at(tester, image, 2000, 500);

        await scroll(tester, over, -100);
        final one = tester.widget<Slider>(find.byType(Slider)).value;
        await scroll(tester, over, -100);
        final two = tester.widget<Slider>(find.byType(Slider)).value;

        expect(two / one, closeTo(one / 1, 1e-9));
      });

      testWidgets('further scrolled is further zoomed', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        final over = at(tester, image, 300, 100);

        await scroll(tester, over, -100);
        final one = tester.widget<Slider>(find.byType(Slider)).value;
        await scroll(tester, over, -100);
        final two = tester.widget<Slider>(find.byType(Slider)).value;
        await scroll(tester, over, -300);
        final five = tester.widget<Slider>(find.byType(Slider)).value;

        expect(one, greaterThan(1));
        expect(two, greaterThan(one));
        expect(five, greaterThan(two));
      });

      testWidgets('the slider follows it', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        expect(tester.widget<Slider>(find.byType(Slider)).value, 1);

        await scroll(tester, at(tester, image, 300, 100), -100);

        expect(tester.widget<Slider>(find.byType(Slider)).value, greaterThan(1));
      });

      testWidgets('and the numbers in the footer', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, at(tester, image, 300, 100), -100);

        expect(find.text('200 × 200'), findsNothing);
      });

      testWidgets('cannot zoom out past the whole of the picture', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, at(tester, image, 300, 100), 5000);
        await use(tester);

        expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
      });

      testWidgets('cannot zoom in past as small as a square goes', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        for (var i = 0; i < 30; i++) {
          await scroll(tester, at(tester, image, 300, 100), -100);
        }
        await use(tester);

        expect(answers.single!.width, 64);
        expect(answers.single!.height, 64);
      });

      testWidgets('one big scroll is as far as the zoom goes, and no further',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, at(tester, image, 300, 100), -100000);
        await use(tester);

        expect(answers.single!.width, 64);
      });

      testWidgets('zooms about the middle of the square, wherever that is',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        // Moved to the left first.
        await tester.dragFrom(
          at(tester, image, 300, 100),
          at(tester, image, 200, 100) - at(tester, image, 300, 100),
        );
        await tester.pumpAndSettle();
        await scroll(tester, at(tester, image, 300, 100), -100);
        await use(tester);

        final region = answers.single!;
        expect(region.center.dx, closeTo(200, 2.5));
        expect(region.width, lessThan(200));
      });

      testWidgets('zooms wherever the pointer is over the dialog\'s body, not '
          'only over the picture', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        // Above the picture, in the room around a wide one.
        final shown = tester.getRect(find.byType(RawImage));
        await scroll(tester, shown.topLeft + const Offset(50, -20), -100);
        await use(tester);

        expect(answers.single!.width, lessThan(200));
      });

      testWidgets('and over the slider', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, tester.getCenter(find.byType(Slider)), -100);
        await use(tester);

        expect(answers.single!.width, lessThan(200));
      });

      testWidgets('sideways is not a zoom', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        await scroll(tester, at(tester, image, 300, 100), 0, dx: 300);
        await use(tester);

        expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
      });

      testWidgets('a picture too small to zoom is not moved by it',
          (tester) async {
        final image = await pictureOf(tester, 60, 40);
        await open(tester, image);

        await scroll(tester, at(tester, image, 30, 20), -300);
        await use(tester);

        expect(answers.single!.width, 40);
        expect(tester.takeException(), isNull);
      });
    });

    group('holding Ctrl while dragging', () {
      Future<void> ctrl(WidgetTester tester, Future<void> Function() body) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        try {
          await body();
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }
      }

      /// Drags the square -- left at [from] along the picture's long side, held
      /// at its middle -- so that its corner ends at [corner].
      Future<void> dragCornerTo(
        WidgetTester tester,
        ui.Image image, {
        required double from,
        required double corner,
        required double side,
        double y = 100,
      }) async {
        final held = from + side / 2;
        final released = corner + side / 2;
        await tester.dragFrom(
          at(tester, image, held, y),
          at(tester, image, released, y) - at(tester, image, held, y),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('pulls the square to the middle when it is dragged near it',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        // Out of the middle, to the left of it.
        await dragCornerTo(tester, image, from: 200, corner: 100, side: 200);

        // Back to 5 pixels of the picture short of the middle: closer than ten of
        // the screen's.
        await ctrl(tester, () => dragCornerTo(tester, image, from: 100, corner: 195, side: 200));
        await use(tester);

        expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
      });

      testWidgets('and from the other side', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        await dragCornerTo(tester, image, from: 200, corner: 300, side: 200);

        await ctrl(tester, () => dragCornerTo(tester, image, from: 300, corner: 205, side: 200));
        await use(tester);

        expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
      });

      testWidgets('but not without Ctrl: it goes where it is dragged',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        await dragCornerTo(tester, image, from: 200, corner: 100, side: 200);

        await dragCornerTo(tester, image, from: 100, corner: 195, side: 200);
        await use(tester);

        expect(answers.single!.left, closeTo(195, 1.5));
        expect(answers.single!.left, isNot(200));
      });

      testWidgets('not when it is dragged further from the middle than the '
          'reach', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);

        // 30 pixels of the picture is 28 of the screen's: well beyond ten.
        await ctrl(tester, () => dragCornerTo(tester, image, from: 200, corner: 170, side: 200));
        await use(tester);

        expect(answers.single!.left, closeTo(170, 1.5));
      });

      testWidgets('reaches ten pixels of the screen, however many that is of the '
          'picture', (tester) async {
        // 3000 across, shown about 560: a pixel of the screen is five of the
        // picture's. Seven on the screen is thirty-odd, which is near; fifteen is
        // seventy-odd, which is not.
        final image = await pictureOf(tester, 3000, 1000);
        await open(tester, image);
        // 1000 across, centred with its corner at 1000.
        await dragCornerTo(tester, image, from: 1000, corner: 300, side: 1000, y: 500);
        await ctrl(tester,
            () => dragCornerTo(tester, image, from: 300, corner: 960, side: 1000, y: 500));
        await use(tester);
        expect(answers.single!.left, 1000, reason: '40 of the picture, 7 of the screen');

        answers.clear();
        await open(tester, image);
        await dragCornerTo(tester, image, from: 1000, corner: 300, side: 1000, y: 500);
        await ctrl(tester,
            () => dragCornerTo(tester, image, from: 300, corner: 920, side: 1000, y: 500));
        await use(tester);
        expect(answers.single!.left, closeTo(920, 6),
            reason: '80 of the picture, 15 of the screen');
      });

      testWidgets('is decided along each axis on its own', (tester) async {
        final image = await pictureOf(tester, 800, 400);
        await open(tester, image);
        // As deep as it goes, so that the square can move both ways.
        await tester.drag(find.byType(Slider), const Offset(2000, 0));
        await tester.pumpAndSettle();
        final side = 100.0; // 400 across, at four times
        // Starts in the middle: corner at (350, 150).

        // Far to the right, and a few pixels below the middle.
        final from = at(tester, image, 400, 200);
        await ctrl(tester, () async {
          await tester.dragFrom(from, at(tester, image, 500, 203) - from);
          await tester.pumpAndSettle();
        });
        await use(tester);

        final region = answers.single!;
        expect(region.width, side);
        expect(region.top, 150, reason: 'level with the middle: pulled to it');
        expect(region.left, closeTo(450, 1.5), reason: 'nowhere near: left alone');
      });

      testWidgets('and without Ctrl neither axis is pulled', (tester) async {
        final image = await pictureOf(tester, 800, 400);
        await open(tester, image);
        await tester.drag(find.byType(Slider), const Offset(2000, 0));
        await tester.pumpAndSettle();

        final from = at(tester, image, 400, 200);
        await tester.dragFrom(from, at(tester, image, 500, 203) - from);
        await tester.pumpAndSettle();
        await use(tester);

        expect(answers.single!.top, isNot(150));
        expect(answers.single!.top, closeTo(153, 1.5));
      });

      testWidgets('a click beside the square puts it in the middle too, when it '
          'is near', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        await dragCornerTo(tester, image, from: 200, corner: 0, side: 200);

        // Beside the square, and 5 of the picture's pixels from the middle.
        await ctrl(tester, () async {
          await tester.tapAt(at(tester, image, 305, 100));
          await tester.pumpAndSettle();
        });
        await use(tester);

        expect(answers.single, const Rect.fromLTWH(200, 0, 200, 200));
      });

      testWidgets('and without Ctrl it is put where the click was',
          (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        await dragCornerTo(tester, image, from: 200, corner: 0, side: 200);

        await tester.tapAt(at(tester, image, 305, 100));
        await tester.pumpAndSettle();
        await use(tester);

        expect(answers.single!.left, closeTo(205, 1.5));
      });

      testWidgets('counts only while it is held: let go mid-drag and the '
          'rest is free', (tester) async {
        final image = await pictureOf(tester, 600, 200);
        await open(tester, image);
        await dragCornerTo(tester, image, from: 200, corner: 100, side: 200);

        // Held at its middle, 300.
        final gesture = await tester.startGesture(at(tester, image, 200, 100));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await gesture.moveTo(at(tester, image, 304, 100)); // corner 204: snaps
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await gesture.moveTo(at(tester, image, 305, 100)); // corner 205: free
        await gesture.up();
        await tester.pumpAndSettle();
        await use(tester);

        expect(answers.single!.left, closeTo(205, 1.5));
        expect(answers.single!.left, isNot(200));
      });
    });

    testWidgets('a picture too small to zoom has no zoom to offer',
        (tester) async {
      final image = await pictureOf(tester, 60, 40);
      await open(tester, image);

      expect(find.byType(Slider), findsNothing);
      await use(tester);
      expect(answers.single, isNotNull);
    });

    testWidgets('Cancel answers with nothing, however much was moved',
        (tester) async {
      final image = await pictureOf(tester, 600, 200);
      await open(tester, image);

      await tester.dragFrom(at(tester, image, 300, 100), const Offset(-100, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      expect(answers.single, isNull);
    });

    testWidgets('draws a tall picture in its own proportions too',
        (tester) async {
      final image = await pictureOf(tester, 200, 600);
      await open(tester, image);

      final shown = tester.getSize(find.byType(RawImage));
      expect(shown.height / shown.width, closeTo(3, 1e-6));
    });
  });
}
