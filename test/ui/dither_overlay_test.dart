import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/widgets/dither_overlay.dart';

void main() {
  final boundary = GlobalKey();

  /// Shows the grain over plain black, once its tile is there.
  Future<void> show(WidgetTester tester, double strength, {Size size = const Size(64, 64)}) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundary,
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: Stack(
                  children: [
                    const Positioned.fill(child: ColoredBox(color: Colors.black)),
                    DitherOverlay(strength: strength),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
  }

  Future<Set<int>> reds(WidgetTester tester) async {
    late ByteData pixels;
    await tester.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      pixels = (await image.toByteData())!;
    });
    return {for (var i = 0; i < pixels.lengthInBytes; i += 4) pixels.getUint8(i)};
  }

  testWidgets('is a tenth of a grey that varies a little', (tester) async {
    await show(tester, 0.1);
    final levels = await reds(tester);
    // A tenth of 114 to 142.
    expect(levels.length, greaterThan(1), reason: 'it is grain, not a flat grey');
    expect(levels.every((level) => level >= 10 && level <= 15), isTrue, reason: '$levels');
  });

  testWidgets('covers all of it, and only it', (tester) async {
    await show(tester, 0.1, size: const Size(150, 90));
    final grain = find.descendant(of: find.byType(DitherOverlay), matching: find.byType(CustomPaint));
    expect(await reds(tester), isNot(contains(0)), reason: 'no place is left without');
    expect(grain, paints..clipRect(rect: const Rect.fromLTWH(0, 0, 150, 90)));
  });

  testWidgets('is not drawn with a repeating shader', (tester) async {
    // That took gigabytes of graphics memory on Windows, see _NoisePainter.
    await show(tester, 0.1);
    final grain = find.descendant(of: find.byType(DitherOverlay), matching: find.byType(CustomPaint));
    expect(grain, paints..something((method, arguments) => method == #drawAtlas && (arguments.last as Paint).shader == null));
    expect(grain, isNot(paints..something((method, _) => method == #drawRect)));
  });
}
