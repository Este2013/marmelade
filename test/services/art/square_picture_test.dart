import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/art/square_picture.dart';

/// Making an app's picture square without asking: the crop it gave, or the
/// whole picture with black bands.
void main() {
  /// A [w] × [h] picture, red throughout, as PNG.
  Future<Uint8List> red(int w, int h) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFFFF0000));
    final image = await recorder.endRecording().toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  Future<(int, int, ByteData)> decode(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    return (image.width, image.height, (await image.toByteData())!);
  }

  int pixel(ByteData rgba, int width, int x, int y) => rgba.getUint32((y * width + x) * 4);

  testWidgets('a wide picture is kept whole, with black bands above and below', (tester) async {
    await tester.runAsync(() async {
      final square = (await squarePicture(await red(300, 100)))!;
      expect(square.shaping, SquareShaping.padded);
      final (w, h, rgba) = await decode(square.bytes);
      expect((w, h, square.side), (300, 300, 300));
      expect(pixel(rgba, w, 150, 10), 0x000000FF, reason: 'a band');
      expect(pixel(rgba, w, 150, 150), 0xFF0000FF, reason: 'the picture, centred');
      expect(pixel(rgba, w, 150, 290), 0x000000FF);
    });
  });

  testWidgets('a large one is brought down to 1024 across', (tester) async {
    await tester.runAsync(() async {
      final square = (await squarePicture(await red(1600, 800)))!;
      final (w, h, _) = await decode(square.bytes);
      expect((w, h), (1024, 1024));
      expect((square.sourceWidth, square.sourceHeight), (1600, 800));
    });
  });

  testWidgets('a crop cuts out the square asked for, kept inside the picture', (tester) async {
    await tester.runAsync(() async {
      final square = (await squarePicture(await red(300, 100), crop: const PictureCrop(x: 250, y: 0, size: 80)))!;
      expect(square.shaping, SquareShaping.cropped);
      final (w, h, rgba) = await decode(square.bytes);
      expect((w, h), (80, 80));
      expect(pixel(rgba, w, 0, 0), 0xFF0000FF, reason: 'no band: all of it is the picture');
    });
  });

  testWidgets('a square one is kept as it came; what is not a picture is null', (tester) async {
    await tester.runAsync(() async {
      final bytes = await red(200, 198);
      final square = (await squarePicture(bytes))!;
      expect(square.shaping, SquareShaping.asIs);
      expect(square.bytes, same(bytes));
      expect(await squarePicture(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });
}
