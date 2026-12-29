/// The app's texts in the language it is shown in.
///
/// The English text is its own key: `tr('Add folder')` is what an English app
/// shows and what `french.dart` is looked up by, so a text reads in the code as
/// it does on the screen, and one that has not been translated yet shows in
/// English instead of failing. A test holds the French to every text there is.
library;

import 'french.dart';

/// The languages the app speaks, and following the system.
enum AppLanguage {
  system,
  english('en', 'English'),
  french('fr', 'Français');

  const AppLanguage([this.code, this.ownName]);

  final String? code;

  /// What it is called by those who speak it. Null for [system].
  final String? ownName;

  static AppLanguage of(String name) =>
      values.where((l) => l.name == name).firstOrNull ?? system;

  /// The language to show, given what the system prefers, best first.
  AppLanguage resolve(Iterable<String> systemCodes) {
    if (this != system) return this;
    for (final code in systemCodes) {
      for (final language in values) {
        if (language.code == code) return language;
      }
    }
    return english;
  }
}

/// The language in use. Set through the app's own settings, and English until
/// then, which is what the tests run in.
AppLanguage appLanguage = AppLanguage.english;

bool get _inFrench => appLanguage == AppLanguage.french;

final _hole = RegExp(r'\{(\d+)(?::([^{}|]*)\|([^{}|]*))?\}');
final _leadingNumber = RegExp(r'^\s*(\d+)');

/// [text] in the app's language, with `{0}`, `{1}`... filled in from [args].
///
/// `{0:one|many}` is the word that goes with the number in `{0}`, which may
/// also be a text that starts with one ("3 songs"). None is many in English,
/// and one in French.
String tr(String text, [List<Object?> args = const []]) {
  final template = _inFrench ? french[text] ?? text : text;
  if (args.isEmpty) return template;
  return template.replaceAllMapped(_hole, (match) {
    final index = int.parse(match.group(1)!);
    if (index >= args.length) return match.group(0)!;
    final value = args[index];
    if (match.group(2) == null) return '$value';
    final count = value is num
        ? value
        : num.parse(_leadingNumber.firstMatch('$value')?.group(1) ?? '1');
    return isSingular(count) ? match.group(2)! : match.group(3)!;
  });
}

bool isSingular(num count) => _inFrench ? count < 2 : count == 1;

/// "1 song", "3 songs". [plural] is the English one, where adding an s is not
/// enough.
String countOf(int count, String singular, [String? plural]) {
  if (_inFrench) {
    if (frenchNouns[singular] case final noun?) {
      return '$count ${isSingular(count) ? noun.$1 : noun.$2}';
    }
  }
  return '$count ${count == 1 ? singular : (plural ?? '${singular}s')}';
}

/// The name of something the library came with, unless it was renamed: those
/// are stored like any other, in English.
String seededName(String name) =>
    const {'Genre', 'Language', 'Mood', 'Recently played'}.contains(name) ? tr(name) : name;
