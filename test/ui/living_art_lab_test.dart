import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/features/living_art/living_art_analysis.dart';
import 'package:marmelade/features/living_art/living_art_inspector_painter.dart';
import 'package:marmelade/features/living_art/living_art_lab_screen.dart';
import 'package:marmelade/features/living_art/living_art_models.dart';
import 'package:marmelade/features/living_art/living_art_painter.dart';
import 'package:marmelade/features/living_art/living_art_providers.dart';
import 'package:marmelade/services/audio/playback_engine.dart';

import '../support/silent_player.dart';

/// Paints a small synthetic "album cover" with a few things the detectors
/// are supposed to find: a handful of small bright dots (particles), one
/// larger soft bright patch (a highlight), and one very bright disc with
/// nothing around it (a highlight strong enough to seed a ray or two) --
/// against a flat dark background a real photo never quite gives you,
/// which is exactly why this is synthetic rather than a fixture JPEG. A
/// test asserting exact blob counts against a lossily-compressed real photo
/// would be asserting against whatever libjpeg felt like that week.
Future<File> _writeTestArt(Directory dir, {int size = 256}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF101018),
  );

  // Small, isolated, bright -- particle bait. Deliberately well inside the
  // particle/highlight radius boundary (not drawn exactly at it) so
  // antialiasing spreading the detected area a little past the nominal
  // radius cannot tip these into "highlight" instead.
  for (final (dx, dy) in const [(0.2, 0.3), (0.7, 0.2), (0.5, 0.75), (0.85, 0.6)]) {
    canvas.drawCircle(
      ui.Offset(dx * size, dy * size),
      size * 0.006,
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
  }

  // Bigger and softer -- highlight bait.
  canvas.drawCircle(
    ui.Offset(0.35 * size, 0.55 * size),
    size * 0.05,
    ui.Paint()
      ..color = const ui.Color(0xFFFFFFEE)
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 6),
  );

  // Very bright and isolated -- ray-origin bait.
  canvas.drawCircle(
    ui.Offset(0.65 * size, 0.4 * size),
    size * 0.035,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();

  final file = File('${dir.path}/test_art.png');
  await file.writeAsBytes(bytes!.buffer.asUint8List());
  return file;
}

/// Three flat-coloured rectangles, each entirely inside the last -- a
/// background touching every edge (z = 0), a "character" entirely inside it
/// (z = 1), and a "button" entirely inside that (z = 2). Centred, so tapping
/// the middle of wherever this gets drawn always lands on the innermost one.
Future<File> _writeNestedShapesArt(Directory dir, {int size = 128}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF1a1a60),
  );
  canvas.drawRect(
    const ui.Rect.fromLTWH(34, 34, 60, 60),
    ui.Paint()..color = const ui.Color(0xFFd06428),
  );
  canvas.drawRect(
    const ui.Rect.fromLTWH(58, 58, 12, 12),
    ui.Paint()..color = const ui.Color(0xFFf0f0f0),
  );
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final file = File('${dir.path}/nested.png');
  await file.writeAsBytes(bytes!.buffer.asUint8List());
  return file;
}

void main() {
  late MarmeladeDatabase db;
  late Directory tempDir;
  late File artFile;
  late File nestedFile;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    tempDir = Directory.systemTemp.createTempSync('marmelade_living_art_');
    artFile = await _writeTestArt(tempDir);
    nestedFile = await _writeNestedShapesArt(tempDir);
  });

  tearDown(() async {
    await db.close();
    // Windows can briefly hold the art file's handle open past the end of a
    // widget test -- the decoder's own async teardown, not anything this
    // test controls the timing of. The directory is still under the OS
    // temp root either way, so losing this cleanup once in a while is a
    // litter problem, not a correctness one.
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } on FileSystemException {
      // Ignored -- see above.
    }
  });

  group('analyzeImage', () {
    test('finds the planted particles and highlights, and does not throw',
        () async {
      final analysis = await analyzeImage(artFile);
      addTearDown(analysis.dispose);

      expect(analysis.full.width, 256);
      expect(
        analysis.blobs,
        isNotEmpty,
        reason: 'four sparkles, a soft patch and a bright disc were planted',
      );
      expect(
        analysis.particles,
        isNotEmpty,
        reason: 'the four small dots should read as particles',
      );
      // Not asserting an exact ray count: ray detection is explicitly the
      // shakiest heuristic of the set. Just that running it over a planted
      // bright disc does not throw and stays within its own cap.
      expect(analysis.rays.length, lessThanOrEqualTo(16));
    });

    test('a flat, featureless image finds nothing and still does not throw',
        () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 64, 64),
        ui.Paint()..color = const ui.Color(0xFF808080),
      );
      final image = await recorder.endRecording().toImage(64, 64);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final flatFile = File('${tempDir.path}/flat.png');
      await flatFile.writeAsBytes(bytes!.buffer.asUint8List());

      final analysis = await analyzeImage(flatFile);
      addTearDown(analysis.dispose);

      expect(analysis.blobs, isEmpty);
      expect(analysis.rays, isEmpty);
      expect(
        analysis.regions,
        hasLength(1),
        reason: 'nothing to segment apart in one flat colour',
      );
      expect(analysis.regions.single.z, 0);
    });

    test('nested shapes segment into their own regions, each one level '
        'deeper than what encloses it', () async {
      final analysis = await analyzeImage(nestedFile);
      addTearDown(analysis.dispose);

      expect(
        analysis.regions.length,
        greaterThanOrEqualTo(3),
        reason: 'background, character and button should all survive as '
            'their own regions',
      );
      expect(analysis.maxZ, greaterThanOrEqualTo(2));

      final corner = analysis.regionAt(2, 2);
      final characterArea = analysis.regionAt(40, 40);
      final button = analysis.regionAt(64, 64);
      expect(corner, isNotNull);
      expect(characterArea, isNotNull);
      expect(button, isNotNull);
      expect(corner!.z, 0);
      expect(corner.touchesBorder, isTrue);
      expect(characterArea!.z, corner.z + 1);
      expect(button!.z, characterArea.z + 1);
      expect(
        characterArea.id,
        isNot(button.id),
        reason: 'the button must not have been swallowed into the character',
      );
    });

    test('a small, high-contrast mark survives as its own region even '
        'though it is well below the minimum area -- the fix for text and '
        'logos being merged away', () async {
      const size = 128;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
        ui.Paint()..color = const ui.Color(0xFF102040),
      );
      // A "logo" mark: 2x8px = 16px, well under minArea for this image
      // (max(4, 128*128*0.0015) = 25px), but stark white against a dark
      // blue background -- a colour distance of several hundred, nowhere
      // near mergeColorThreshold.
      canvas.drawRect(
        const ui.Rect.fromLTWH(62, 60, 2, 8),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      final image = await recorder.endRecording().toImage(size, size);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('${tempDir.path}/logo.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List());

      final analysis = await analyzeImage(file);
      addTearDown(analysis.dispose);

      final mark = analysis.regionAt(62, 64);
      final background = analysis.regionAt(10, 10);
      expect(mark, isNotNull);
      expect(background, isNotNull);
      final minArea = (size * size * defaultLivingArtSettings.minRegionAreaFraction).round();
      expect(
        mark!.area,
        lessThan(minArea),
        reason: 'the test fixture itself needs to be smaller than the '
            'threshold being tested, or this proves nothing',
      );
      expect(
        mark.id,
        isNot(background!.id),
        reason: 'a mark under the minimum area, and would be merged into '
            'the background without the colour-distance gate protecting it',
      );
    });

    test('a steep but genuinely continuous colour ramp collapses back down '
        'to a handful of regions instead of staying fragmented, and does so '
        'quickly', () async {
      // A strict checkerboard over a decent-sized patch: under 4-connectivity
      // every single cell starts out as its own isolated region (up to
      // 40*40 = 1600 of them here), since no same-colour cell ever touches
      // another one edge-on -- about as adversarial a starting point for the
      // merge step as a real photo's gradient banding or JPEG noise gets,
      // and a direct stand-in for both: the slow load the user reported, and
      // the "gradient sky chunked into nonsense" complaint that came with it.
      const size = 160;
      const cell = 4;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      for (var y = 0; y < size; y += cell) {
        for (var x = 0; x < size; x += cell) {
          final light = ((x ~/ cell) + (y ~/ cell)).isEven;
          canvas.drawRect(
            ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), cell.toDouble(), cell.toDouble()),
            ui.Paint()..color = light ? const ui.Color(0xFF8C9CB4) : const ui.Color(0xFF7890AC),
          );
        }
      }
      final image = await recorder.endRecording().toImage(size, size);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File('${tempDir.path}/checker.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List());

      final stopwatch = Stopwatch()..start();
      final analysis = await analyzeImage(file);
      stopwatch.stop();
      addTearDown(analysis.dispose);

      expect(
        analysis.regions.length,
        lessThan(50),
        reason: 'up to 1600 cells should have cascaded back down to a '
            'handful once the similarly-coloured neighbours they actually '
            'are get to merge',
      );
      expect(
        stopwatch.elapsed,
        lessThan(const Duration(seconds: 5)),
        reason: 'a generous bound, not a tight benchmark -- this is here to '
            'catch "regressed back to minutes", not to chase milliseconds',
      );
    });

    test('settings are a record, so the same picture and thresholds share '
        'one cached analysis', () {
      const a = defaultLivingArtSettings;
      const b = (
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
        mergeColorThreshold: 64.0,
      );
      expect(a, equals(b));
    });
  });

  group('LivingArtLabScreen', () {
    /// Builds the container and, if [imagePath] is given, waits for that
    /// picture's analysis to fully resolve -- before any widget exists to
    /// pump.
    ///
    /// `analyzeImage` is never awaited directly in a `testWidgets` body:
    /// every one of `file.readAsBytes()`, `instantiateImageCodec` and
    /// `Image.toByteData` is a genuinely async engine/IO call, and none of
    /// them ever completes under the fake-async zone `testWidgets` itself
    /// runs in -- confirmed down to a bare `file.readAsBytes()` hanging
    /// forever with no `runAsync` around it, the same reason this project's
    /// own screenshot helper wraps `toImage`/`toByteData` in `runAsync` for
    /// its PNG captures. The whole call has to be *inside* `runAsync`, not
    /// just awaited there afterwards -- starting it under the wrong zone
    /// and only waiting under the right one still never resolves, which is
    /// also why `Isolate.run` was dropped from `analyzeImage` entirely
    /// rather than kept and merely called more carefully: it hung the same
    /// way even fully wrapped, all the way down to a bare
    /// `Isolate.run(() => 1 + 1)`, so no amount of zone discipline around
    /// the call site was ever going to fix it.
    Future<ProviderContainer> buildContainer(
      WidgetTester tester, {
      String? imagePath,
    }) async {
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
          // A single value rather than the real provider: that one starts
          // a genuine Timer.periodic on first build (it is not autoDispose,
          // so nothing but the whole container disposing ever stops it --
          // the same as it would in a real, long-running app session, but
          // flutter_test's own post-test invariant check runs before this
          // container's teardown and reports exactly that as a leak).
          spectrumProvider.overrideWith((ref) => Stream.value(SpectrumFrame.empty)),
        ],
      );
      addTearDown(container.dispose);

      if (imagePath != null) {
        final key = (path: imagePath, settings: defaultLivingArtSettings);
        // A real, kept-open listener -- not just a one-off .read() -- all
        // established *inside* runAsync: livingArtAnalysisProvider is
        // autoDispose, so building it (container.listen does that
        // immediately, synchronously, the instant it is called) kicks off
        // the real file read and image decode right then and there, not at
        // some later await. Opening the listener outside runAsync starts
        // that work under the wrong zone just as surely as awaiting the
        // future alone did -- the earlier version of this fix learned that
        // the hard way. With nothing yet watching, resolving it would also
        // leave it eligible for disposal the moment this returns, and the
        // panel's own first ref.watch() (once pumped, further down) would
        // then have to recompute it from scratch, that time from inside
        // pumpWidget -- which is the one place real async work here never
        // completes at all.
        late ProviderSubscription<Object?> subscription;
        await tester.runAsync(() async {
          subscription = container.listen(livingArtAnalysisProvider(key), (_, _) {});
          await container.read(livingArtAnalysisProvider(key).future);
        });
        addTearDown(subscription.close);
        container.read(livingArtLabProvider.notifier).setImagePath(imagePath);
      }
      return container;
    }

    /// Resolves the isolation mask for a given selection the same way
    /// [buildContainer] resolves the analysis itself -- kept open with a
    /// real listener, the whole thing inside one `runAsync` call -- since
    /// `buildIsolationMask` is exactly as real-async as `analyzeImage` is.
    Future<void> resolveIsolationMask(
      WidgetTester tester,
      ProviderContainer container,
      String path, {
      int? regionId,
      int? zMin,
      int? zMax,
    }) async {
      final key = (
        path: path,
        settings: defaultLivingArtSettings,
        regionId: regionId,
        zMin: zMin,
        zMax: zMax,
      );
      late ProviderSubscription<Object?> subscription;
      await tester.runAsync(() async {
        subscription = container.listen(livingArtIsolationMaskProvider(key), (_, _) {});
        await container.read(livingArtIsolationMaskProvider(key).future);
      });
      addTearDown(subscription.close);
    }

    Future<void> pump(WidgetTester tester, ProviderContainer container) async {
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: LivingArtLabScreen()),
        ),
      );
      await tester.pump();
      // A deliberate unmount before teardown: the screen's own Ticker has
      // to stop before the database closes and the art file's directory
      // gets deleted out from under it.
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      });
    }

    testWidgets('loads a picked image, analyses it and paints with no '
        'exceptions', (tester) async {
      final container = await buildContainer(tester, imagePath: artFile.path);
      await pump(tester, container);

      expect(find.byType(CustomPaint), findsWidgets);
      expect(tester.takeException(), isNull);

      // The stats text this triggers lives further down the control
      // panel's ListView than the test's surface size ever builds, so the
      // real assertion is against the provider state directly: analysis
      // actually produced blobs for a picture planted with some.
      final result = container.read(
        livingArtAnalysisProvider((path: artFile.path, settings: defaultLivingArtSettings)),
      );
      expect(result, isA<AsyncData<LivingArtAnalysis>>());
      expect((result as AsyncData<LivingArtAnalysis>).value.blobs, isNotEmpty);
    });

    testWidgets('toggling a layer and the debug overlay repaints with no '
        'exceptions', (tester) async {
      final container = await buildContainer(tester, imagePath: artFile.path);
      await pump(tester, container);

      container.read(livingArtLabProvider.notifier)
        ..toggleLayer(LivingArtLayer.rays)
        ..setShowDebugOverlay(true)
        ..togglePlaying();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));

      expect(tester.takeException(), isNull);
    });

    group('object inspector', () {
      testWidgets('starts in inspector mode, showing the segmented regions',
          (tester) async {
        final container = await buildContainer(tester, imagePath: nestedFile.path);
        await pump(tester, container);

        expect(container.read(livingArtLabProvider).viewMode, LivingArtViewMode.inspector);
        expect(
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LivingArtInspectorPainter),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('tapping the canvas selects whatever region is under the '
          'pointer', (tester) async {
        final container = await buildContainer(tester, imagePath: nestedFile.path);
        await pump(tester, container);

        // The nested-shapes fixture is centred, so the middle of the
        // canvas -- wherever cover-fit actually draws it -- always lands on
        // the innermost shape, whichever region that turns out to be.
        //
        // Deliberately not pumped yet: a tap's own callback runs during
        // tester.tap() itself (Notifier state assignment schedules the
        // rebuild for later, it does not force one synchronously), so the
        // selection is already readable straight from the container. The
        // next pump is what would make the inspector canvas's own
        // ref.watch() reach for this selection's isolation mask -- before
        // anything has resolved that provider, which kicks off its real
        // file-read-and-decode work under the wrong zone, same as awaiting
        // analysis itself too late does.
        await tester.tap(
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LivingArtInspectorPainter),
        );
        final selected = container.read(livingArtLabProvider).selectedRegionId;
        expect(selected, isNotNull);

        await resolveIsolationMask(tester, container, nestedFile.path, regionId: selected);
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Tapping the same spot again clears it, rather than re-selecting
        // the same region -- a null selection needs nothing resolved first,
        // since the isolation mask provider short-circuits before touching
        // the analysis at all when nothing is selected.
        await tester.tap(
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LivingArtInspectorPainter),
        );
        expect(container.read(livingArtLabProvider).selectedRegionId, isNull);
        await tester.pump();
        expect(tester.takeException(), isNull);
      });

      testWidgets('a z range isolates by depth, and Clear removes it',
          (tester) async {
        final container = await buildContainer(tester, imagePath: nestedFile.path);
        await pump(tester, container);

        container.read(livingArtLabProvider.notifier).setZRange(0, 0);
        await resolveIsolationMask(tester, container, nestedFile.path, zMin: 0, zMax: 0);
        await tester.pump();

        var labState = container.read(livingArtLabProvider);
        expect(labState.hasSelection, isTrue);
        expect(labState.selectedRegionId, isNull, reason: 'a z range, not one region');
        expect(tester.takeException(), isNull);

        container.read(livingArtLabProvider.notifier).clearSelection();
        await tester.pump();
        labState = container.read(livingArtLabProvider);
        expect(labState.hasSelection, isFalse);
      });

      testWidgets('switching back to effects mode still renders with no '
          'exceptions', (tester) async {
        final container = await buildContainer(tester, imagePath: nestedFile.path);
        await pump(tester, container);

        container.read(livingArtLabProvider.notifier).setViewMode(LivingArtViewMode.effects);
        await tester.pump(const Duration(milliseconds: 16));

        expect(
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LivingArtPainter),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('with nothing loaded, the lab prompts instead of crashing',
        (tester) async {
      final container = await buildContainer(tester);
      await pump(tester, container);
      await tester.pump(const Duration(milliseconds: 16));

      expect(find.textContaining('Pick an image'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
