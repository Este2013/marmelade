/// Which language the app is in, and changing it while it runs.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/settings_repository.dart';
import '../l10n/tr.dart';
import 'providers.dart';

const languageDelegates = GlobalMaterialLocalizations.delegates;

final supportedLanguages = [
  for (final language in AppLanguage.values)
    if (language.code case final code?) Locale(code),
];

/// The choice in the settings, which can be to follow the system. What the app
/// is in as a result is [appLanguage].
final languageProvider = NotifierProvider<LanguageChoice, AppLanguage>(LanguageChoice.new);

class LanguageChoice extends Notifier<AppLanguage> {
  @override
  AppLanguage build() => AppLanguage.system;

  /// Read before the first frame, so that nothing shows in another language.
  Future<void> load() async {
    state = AppLanguage.of(await _settings.get(SettingKeys.language, AppLanguage.system.name));
    appLanguage = _resolved;
  }

  Future<void> set(AppLanguage choice) async {
    state = choice;
    _apply();
    await _settings.set(SettingKeys.language, choice.name);
  }

  /// The system's own language changed.
  void systemChanged() => _apply();

  SettingsRepository get _settings => ref.read(settingsRepositoryProvider);

  AppLanguage get _resolved =>
      state.resolve([for (final locale in WidgetsBinding.instance.platformDispatcher.locales) locale.languageCode]);

  void _apply() {
    if (appLanguage == _resolved) return;
    appLanguage = _resolved;
    // Lists carry a few texts of their own ("Unknown artist"), so they are read again.
    final db = ref.read(databaseProvider);
    db.markTablesUpdated(db.allTables);
    // Everything on screen is built again where it stands: const widgets would
    // keep their texts, and a new key would send every page back to its start.
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
  }
}

/// Tells [languageProvider] when the system's language changes.
class SystemLanguageWatch extends ConsumerStatefulWidget {
  const SystemLanguageWatch({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SystemLanguageWatch> createState() => _SystemLanguageWatchState();
}

class _SystemLanguageWatchState extends ConsumerState<SystemLanguageWatch> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) => ref.read(languageProvider.notifier).systemChanged();

  @override
  Widget build(BuildContext context) => widget.child;
}
