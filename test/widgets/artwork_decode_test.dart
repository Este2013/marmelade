import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/widgets/artwork.dart';
import 'package:path/path.dart' as p;

/// What size a cover is decoded at.
///
/// Two failure modes sit either side of this number, and both are invisible
/// in a screenshot of a still grid. Too small and every tile is a blurred
/// upscale; too large and forty covers of 1400 pixels each is 300 MB of
/// bitmaps for one screen, which blows the image cache and leaves it
/// re-decoding while you scroll.
void main() {
  late Directory artRoot;
  const stored = 'ab/cover.png';

  setUp(() {
    artRoot = Directory.systemTemp.createTempSync('marmelade_decode_');
    final file = File(p.join(artRoot.path, 'ab', 'cover.png'))
      ..parent.createSync(recursive: true);
    file.writeAsBytesSync(_onePixelPng);
  });
  tearDown(() {
    try {
      artRoot.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may hold the decode open a moment longer.
    }
  });

  Future<int?> decodeWidthFor(
    WidgetTester tester, {
    required double side,
    required double devicePixelRatio,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [artStoreProvider.overrideWithValue(ArtStore(artRoot))],
        child: MediaQuery(
          data: MediaQueryData(devicePixelRatio: devicePixelRatio),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: side,
                height: side,
                child: const Artwork(storedPath: stored),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    return (image.image as ResizeImage).width;
  }

  testWidgets('follows the display, not the logical size', (tester) async {
    // The machine this was reported on runs at 1.25. Decoding 180 pixels for
    // a box that is 225 device pixels wide is a quarter of the detail thrown
    // away before anything is drawn.
    final at1 = await decodeWidthFor(tester, side: 180, devicePixelRatio: 1);
    final at125 =
        await decodeWidthFor(tester, side: 180, devicePixelRatio: 1.25);

    expect(at125, greaterThan(at1!));
    // Not to the pixel: the width moves in steps (see artworkDecodeWidth), so
    // it is at least what the box needs at that density and one step over it
    // at most.
    expect(at1, inInclusiveRange((180 * 1.05).ceil(), (180 * 1.05).ceil() + 63));
    expect(at125,
        inInclusiveRange((180 * 1.25 * 1.05).ceil(), (180 * 1.25 * 1.05).ceil() + 63));
  });

  testWidgets('leaves room for the hover lift', (tester) async {
    // Both grids scale a cover by 3 to 4 per cent on hover. Decoded to
    // exactly its box, a tile is resampled the moment you point at it, which
    // is what made a hovered tile look softer than its neighbours.
    const side = 180.0;
    const dpr = 1.25;
    final decoded = await decodeWidthFor(
      tester,
      side: side,
      devicePixelRatio: dpr,
    );

    expect(decoded, greaterThan(side * dpr * 1.04),
        reason: 'covers the larger of the two lifts');
  });

  testWidgets('but not extravagantly', (tester) async {
    // The other failure mode. Headroom is for a hover lift, not a licence to
    // decode a poster for a thumbnail.
    const side = 180.0;
    const dpr = 1.25;
    final decoded = await decodeWidthFor(
      tester,
      side: side,
      devicePixelRatio: dpr,
    );

    expect(decoded, lessThan(side * dpr * 1.2));
  });

  testWidgets('and never past the cap, whatever the screen', (tester) async {
    // A 4K display and a full-window cover would otherwise ask for a decode
    // larger than any source image actually is.
    final decoded =
        await decodeWidthFor(tester, side: 2000, devicePixelRatio: 3);

    expect(decoded, maxDecodeWidth);
  });

  group('which width', () {
    // A decode width is part of what a decoded picture is cached under, so one
    // that follows the layout to the pixel is a fresh read and decode of the
    // same file whenever the layout moves by one -- every frame of a window
    // being dragged by its edge, for every cover on the screen. The width moves
    // in steps instead.
    int widthFor(double logical, [double dpr = 1.25]) =>
        artworkDecodeWidth(logicalWidth: logical, devicePixelRatio: dpr);

    test('is never less than the box needs, nor past the cap', () {
      for (final dpr in [1.0, 1.25, 1.5, 2.0, 3.0]) {
        for (var logical = 10.0; logical <= 1500; logical += 3.7) {
          final needed = (logical * dpr * 1.05).ceil().clamp(32, maxDecodeWidth);
          final width = widthFor(logical, dpr);
          expect(width, greaterThanOrEqualTo(needed),
              reason: '$logical px at $dpr');
          expect(width, lessThanOrEqualTo(maxDecodeWidth));
        }
      }
    });

    test('is never more than a step over what the box needs', () {
      // A step being a bigger share of a small picture than of a large one, the
      // small ones move in half the distance.
      for (var logical = 10.0; logical <= 900; logical += 3.7) {
        final needed = (logical * 1.25 * 1.05).ceil();
        if (needed > maxDecodeWidth) continue;
        expect(widthFor(logical) - needed, lessThan(needed <= 128 ? 32 : 64),
            reason: '$logical px');
      }
    });

    test('a box a hair over a step needs the next one', () {
      // Rounding to the nearest pixel would hand back the step below, which is
      // a hair less than the box needs.
      for (var step = 128; step < maxDecodeWidth - 64; step += 64) {
        final logical = (step + 0.2) / (1.25 * 1.05);
        expect(widthFor(logical), step + 64, reason: 'a hair over $step');
      }
      expect(widthFor((96 + 0.2) / (1.25 * 1.05)), 128);
    });

    test('is a multiple of 32 below 128 pixels and of 64 above, or the cap',
        () {
      for (var logical = 5.0; logical <= 1500; logical += 1.3) {
        final width = widthFor(logical);
        if (width == maxDecodeWidth) continue;
        expect(width % (width <= 128 ? 32 : 64), 0, reason: '$logical px');
      }
    });

    test('never goes down as the box grows', () {
      var previous = 0;
      for (var logical = 1.0; logical <= 1500; logical += 0.5) {
        final width = widthFor(logical);
        expect(width, greaterThanOrEqualTo(previous), reason: '$logical px');
        previous = width;
      }
    });

    test('is never under 32, even for a box with no width', () {
      expect(widthFor(0), 32);
      expect(widthFor(1), 32);
    });

    test('is two widths over a drag of a window edge, not dozens', () {
      // An Albums card at 125%: as the window is dragged the column count takes
      // up the width, so a card stays between about 170 and 230 logical pixels
      // wide. Exactly the sawtooth that asked for 58 widths when it followed the
      // layout to the pixel.
      final seen = {
        for (var logical = 170.0; logical <= 230; logical += 0.25)
          widthFor(logical),
      };

      expect(seen, hasLength(2), reason: '$seen');
    });
  });

  group('a cover', () {
    setUp(() {
      File(p.join(artRoot.path, 'cd', 'other.png'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(_onePixelPng);
    });

    Future<ValueNotifier<({double side, String path})>> pumpGrowable(
      WidgetTester tester,
      ({double side, String path}) first,
    ) async {
      final box = ValueNotifier(first);
      addTearDown(box.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [artStoreProvider.overrideWithValue(ArtStore(artRoot))],
          child: MediaQuery(
            data: const MediaQueryData(devicePixelRatio: 1.25),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: ValueListenableBuilder(
                  valueListenable: box,
                  builder: (context, value, _) => SizedBox(
                    width: value.side,
                    height: value.side,
                    child: Artwork(storedPath: value.path),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return box;
    }

    int? requested(WidgetTester tester) =>
        (tester.widget<Image>(find.byType(Image)).image as ResizeImage).width;

    testWidgets('asks for the same decode while its box changes a little',
        (tester) async {
      final box = await pumpGrowable(tester, (side: 200, path: stored));
      final first = requested(tester);
      final state = tester.state(find.byType(Image));

      // 200 -> 240 logical pixels at 1.25 is 263 -> 316 device pixels: one step.
      for (var side = 202.0; side <= 240; side += 2) {
        box.value = (side: side, path: stored);
        await tester.pump();
        expect(requested(tester), first, reason: 'at $side px');
      }
      expect(tester.state(find.byType(Image)), same(state),
          reason: 'the same picture, not a new one');
    });

    testWidgets('asks again once its box passes a step', (tester) async {
      final box = await pumpGrowable(tester, (side: 200, path: stored));
      final before = requested(tester);

      box.value = (side: 300, path: stored);
      await tester.pump();

      expect(requested(tester), greaterThan(before!));
    });

    testWidgets('keeps showing the picture it has while the next size loads',
        (tester) async {
      await pumpGrowable(tester, (side: 200, path: stored));

      expect(tester.widget<Image>(find.byType(Image)).gaplessPlayback, isTrue);
    });

    testWidgets('but a different picture in the same place starts from nothing',
        (tester) async {
      // Gapless is for the same picture at a new size. Handed another cover --
      // a grid re-sorted under it -- the old one must not hang on in its place.
      final box = await pumpGrowable(tester, (side: 200, path: stored));
      final state = tester.state(find.byType(Image));

      box.value = (side: 200, path: 'cd/other.png');
      await tester.pump();

      expect(tester.state(find.byType(Image)), isNot(same(state)));
      // Keyed by the file the store resolves it to, whatever the separators.
      expect(tester.widget<Image>(find.byType(Image)).key,
          ValueKey(ArtStore(artRoot).fileFor('cd/other.png').path));
    });
  });
}

/// The smallest valid PNG, so there is a real file to resolve.
const _onePixelPng = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];
