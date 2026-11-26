import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/features/edit/crop_picture.dart';
import 'package:marmelade/features/edit/picture_section.dart';
import 'package:marmelade/services/art/art_store.dart';

/// The Picture card of the artist, album and copyright editors: choosing a file,
/// being asked which part of it to keep when it is not square, and handing the
/// editor what came of it.
///
/// The file dialog and the question are both provider seams, so a test says what
/// was chosen without a native dialog or a decoded picture; the question itself
/// is covered in crop_picture_test.dart, and what the editors do with the answer
/// in editor_pictures_test.dart.
void main() {
  late Directory artRoot;

  setUp(() {
    artRoot = Directory.systemTemp.createTempSync('marmelade_picture_section_');
  });

  tearDown(() {
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  final picked = File('/pictures/wide.png');
  final cutBytes = Uint8List.fromList([1, 2, 3]);

  /// What the section handed to its owner.
  final wholes = <File>[];
  final cuts = <({Uint8List png, File from})>[];

  /// Which files the section asked about.
  final asked = <File>[];

  Future<void> pump(
    WidgetTester tester, {
    Future<File?> Function()? picker,
    SquareChoice choice = const WholePicture(),
    Future<SquareChoice> Function()? choose,
    bool wholeOk = true,
    bool cutOk = true,
    String? imagePath,
  }) async {
    wholes.clear();
    cuts.clear();
    asked.clear();
    await tester.binding.setSurfaceSize(const Size(900, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          artStoreProvider.overrideWithValue(ArtStore(artRoot)),
          imageFilePickerProvider.overrideWithValue(picker ?? () async => picked),
          squareChooserProvider.overrideWithValue((context, file) {
            asked.add(file);
            return choose != null ? choose() : Future.value(choice);
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PictureSection(
              imagePath: imagePath,
              fallbackSeed: 'Koiflower',
              onPick: (file) async {
                wholes.add(file);
                return wholeOk;
              },
              onPickCut: (png, from) async {
                cuts.add((png: png, from: from));
                return cutOk;
              },
              onClear: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester) async {
    await tester.tap(find.text('Choose a picture'));
    await tester.pumpAndSettle();
  }

  /// Whether the button that opens the file dialog is switched on.
  bool buttonOn(WidgetTester tester) => tester
      .widget<FilledButton>(find.widgetWithText(FilledButton, 'Choose a picture'))
      .onPressed != null;

  group('choosing a file', () {
    testWidgets('one that needs no choosing is stored as it is', (tester) async {
      await pump(tester, choice: const WholePicture());

      await choose(tester);

      expect(wholes, [picked]);
      expect(cuts, isEmpty);
    });

    testWidgets('one that is not square is asked about, and what is kept is '
        'stored as a picture of its own', (tester) async {
      await pump(tester, choice: CroppedPicture(cutBytes));

      await choose(tester);

      expect(cuts, hasLength(1));
      expect(cuts.single.png, cutBytes);
      expect(cuts.single.from, picked, reason: 'so it can say what it was cut from');
      expect(wholes, isEmpty, reason: 'the whole of it is not stored as well');
    });

    testWidgets('the question is about the file that was chosen', (tester) async {
      await pump(tester, choice: const WholePicture());

      await choose(tester);

      expect(asked, [picked]);
    });

    testWidgets('backing out of the question stores nothing and says nothing',
        (tester) async {
      await pump(tester, choice: const NoPicture());

      await choose(tester);

      expect(wholes, isEmpty);
      expect(cuts, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('not choosing a file asks nothing at all', (tester) async {
      await pump(tester, picker: () async => null);

      await choose(tester);

      expect(asked, isEmpty);
      expect(wholes, isEmpty);
      expect(cuts, isEmpty);
    });

    testWidgets('a picture that cannot be stored says so', (tester) async {
      await pump(tester, choice: const WholePicture(), wholeOk: false);

      await choose(tester);

      expect(find.text('That file could not be read as an image.'), findsOneWidget);
    });

    testWidgets('and so does a cut that cannot', (tester) async {
      await pump(tester, choice: CroppedPicture(cutBytes), cutOk: false);

      await choose(tester);

      expect(find.text('That file could not be read as an image.'), findsOneWidget);
    });

    testWidgets('replacing a picture that is there asks the same way',
        (tester) async {
      await pump(tester, choice: CroppedPicture(cutBytes), imagePath: 'ab/old.jpg');

      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();

      expect(cuts, hasLength(1));
    });
  });

  group('while it is under way', () {
    testWidgets('a second click opens no second file dialog', (tester) async {
      // The Windows file dialog is modal to the whole app, and a second one
      // asked for while the first is open wedges it.
      final gate = Completer<File?>();
      var opened = 0;
      await pump(tester, picker: () {
        opened++;
        return gate.future;
      });

      await tester.tap(find.text('Choose a picture'));
      await tester.pump();
      expect(buttonOn(tester), isFalse, reason: 'off from the moment it is asked for');

      await tester.tap(find.text('Choose a picture'), warnIfMissed: false);
      await tester.pump();
      expect(opened, 1);

      gate.complete(null);
      await tester.pumpAndSettle();
      expect(buttonOn(tester), isTrue, reason: 'and back on once it has answered');
    });

    testWidgets('it stays off while the part to keep is being chosen',
        (tester) async {
      final question = Completer<SquareChoice>();
      await pump(tester, choose: () => question.future);

      await tester.tap(find.text('Choose a picture'));
      await tester.pump();
      expect(asked, [picked], reason: 'the question is open');
      expect(buttonOn(tester), isFalse);

      question.complete(CroppedPicture(cutBytes));
      await tester.pumpAndSettle();

      expect(buttonOn(tester), isTrue);
      expect(cuts, hasLength(1));
    });

    testWidgets('and comes back on when the person backs out', (tester) async {
      final question = Completer<SquareChoice>();
      await pump(tester, choose: () => question.future);

      await tester.tap(find.text('Choose a picture'));
      await tester.pump();
      question.complete(const NoPicture());
      await tester.pumpAndSettle();

      expect(buttonOn(tester), isTrue);
      expect(wholes, isEmpty);
      expect(cuts, isEmpty);
    });
  });
}
