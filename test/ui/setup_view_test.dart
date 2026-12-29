import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/app/theme/app_theme.dart';
import 'package:marmelade/app/theme/theme_settings.dart';
import 'package:marmelade/core/os/platform_support.dart' show debugTouch;
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/features/setup/setup_view.dart';
import 'package:path/path.dart' as p;

import '../support/phone_screen.dart';

/// The page a new installation starts with.
void main() {
  late MarmeladeDatabase db;
  late SettingsRepository settings;

  // The test font is twice as wide as the real one, and the row of themes
  // would not fit beside its title.
  setUpAll(loadPhoneFonts);
  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    settings = SettingsRepository(db);
  });
  tearDown(() => db.close());

  Future<void> pump(WidgetTester tester, {List<LibraryFolder> folders = const []}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          setupNeededProvider.overrideWith(() => SetupNeeded(true)),
          libraryFoldersProvider.overrideWith((ref) => Stream.value(folders)),
        ],
        child: Consumer(
          builder: (context, ref, _) => RepaintBoundary(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(seed: marmeladeSeed, brightness: Brightness.dark),
              home: ref.watch(setupNeededProvider) ? const SetupView() : const Text('the app'),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final directory = Platform.environment['MARMELADE_UI_SHOTS'];
    if (directory == null) return;
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      File(p.join(directory, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Next'));
    // The pictures never stop moving, so there is no settling.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('what is chosen is kept, and the pages do not come back', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester);
    await capture(tester, 'setup-desktop-1');

    await tester.tap(find.text('Light'));
    await tester.tap(find.byKey(const Key('accent-colour')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Teal'));
    await tester.pump(const Duration(milliseconds: 300));
    await next(tester);
    await capture(tester, 'setup-desktop-2');
    expect(find.text('Choose a folder'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    await next(tester);
    await capture(tester, 'setup-desktop-3');

    // Told about updates unless it is switched off.
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    expect(find.text('Skip'), findsNothing);
    await tester.tap(find.text('Start jamming!'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('the app'), findsOneWidget);
    expect(await settings.get(SettingKeys.setupDone, false), isTrue);
    expect(await settings.get(SettingKeys.themeMode, ''), ThemeMode.light.name);
    expect(await settings.get(SettingKeys.accentSource, ''), AccentSource.custom.name);
    expect(await settings.get(SettingKeys.checkForUpdates, true), isFalse);
  });

  testWidgets('skipping changes no setting', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester);
    await tester.tap(find.text('Skip'));
    await tester.pump(const Duration(milliseconds: 50));
    expect((await settings.all()).keys, [SettingKeys.setupDone]);
  });

  group('on a phone', () {
    setUp(() => debugTouch = true);
    tearDown(() => debugTouch = null);

    for (final (name, size) in [('phone', phoneSize), ('small phone', smallPhoneSize)]) {
      testWidgets('fits a $name, and can be swiped through', (tester) async {
        usePhoneScreen(tester, size);
        await pump(tester);
        for (var page = 1; page <= 3; page++) {
          await capture(tester, 'setup-$name-$page');
          expect(tester.takeException(), isNull);
          expect(find.bySemanticsLabel(RegExp('Page $page of 3')), findsOneWidget);
          expect(find.byType(FilledButton).last.hitTestable(), findsOneWidget);
          if (page == 3) break;
          await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 60));
          }
        }
      });
    }
  });
}
