import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/language.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/features/settings/appearance_section.dart';
import 'package:marmelade/l10n/tr.dart';

void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });
  tearDown(() async {
    appLanguage = AppLanguage.english;
    await db.close();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      // Const, as pages are: they have to change language all the same.
      child: const MaterialApp(
        localizationsDelegates: languageDelegates,
        supportedLocales: [Locale('en'), Locale('fr')],
        home: Scaffold(body: SingleChildScrollView(child: AppearanceSection())),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('picking a language changes what is on screen, and is kept', (tester) async {
    await pump(tester);
    expect(find.text('Contrast'), findsOne);

    await tester.tap(find.text('Français'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Contraste'), findsOne);
    expect(find.text('Contrast'), findsNothing);
    expect(tester.takeException(), isNull);
    expect(await SettingsRepository(db).get(SettingKeys.language, ''), 'french');

    await tester.tap(find.text('English'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Contrast'), findsOne);
  });

  testWidgets('the system decides at first, and its change is followed', (tester) async {
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'BE'), Locale('en')];
    final container = ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    await container.read(languageProvider.notifier).load();
    expect(container.read(languageProvider), AppLanguage.system);
    expect(appLanguage, AppLanguage.french);

    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    container.read(languageProvider.notifier).systemChanged();
    expect(appLanguage, AppLanguage.english);
  });
}
