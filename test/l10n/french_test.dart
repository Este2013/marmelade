import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/l10n/french.dart';
import 'package:marmelade/l10n/tr.dart';

void main() {
  tearDown(() => appLanguage = AppLanguage.english);

  test('every text there is has a French one', () {
    final call = RegExp(r"""\btr\(\s*(?:'((?:\\.|[^'\\])*)'|"((?:\\.|[^"\\])*)")""");
    final missing = <String>{};
    var found = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.endsWith('tr.dart')) continue;
      for (final match in call.allMatches(file.readAsStringSync())) {
        final raw = match.group(1) ?? match.group(2)!;
        // A text put together from a few fixed words, listed out in french.dart.
        if (RegExp(r'(?<!\\)\$').hasMatch(raw)) continue;
        found++;
        final text = raw.replaceAll(r'\n', '\n').replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);
        if (!french.containsKey(text)) missing.add(text);
      }
    }
    expect(found, greaterThan(1400));
    expect(missing, isEmpty);
  });

  test('a French text fills in what the English one does', () {
    Set<String> holes(String text) => {for (final m in RegExp(r'\{(\d+)').allMatches(text)) m.group(1)!};
    final invented = {
      for (final MapEntry(:key, :value) in french.entries)
        if (holes(value).difference(holes(key)).isNotEmpty) key,
    };
    expect(invented, isEmpty);
  });

  test('counts take the plural of the language', () {
    expect([0, 1, 2].map((n) => countOf(n, 'song')), ['0 songs', '1 song', '2 songs']);
    expect(countOf(3, 'entry', 'entries'), '3 entries');
    expect(tr('{0} {0:filter|filters} on', [0]), '0 filters on');

    appLanguage = AppLanguage.french;
    expect([0, 1, 2].map((n) => countOf(n, 'song')), ['0 morceau', '1 morceau', '2 morceaux']);
    expect(tr('{0} {0:filter|filters} on', [0]), '0 filtre actif');
    expect(tr('Deleted {0}.', [countOf(2, 'empty album')]), '2 albums vides supprimés.');
  });

  test('a text without a French one stays in English', () {
    appLanguage = AppLanguage.french;
    expect(tr('Not a text of the app {0}', [1]), 'Not a text of the app 1');
  });

  test('the system decides unless a language was picked', () {
    expect(AppLanguage.system.resolve(['fr', 'en']), AppLanguage.french);
    expect(AppLanguage.system.resolve(['de', 'fr']), AppLanguage.french);
    expect(AppLanguage.system.resolve(['ja']), AppLanguage.english);
    expect(AppLanguage.english.resolve(['fr']), AppLanguage.english);
    expect(AppLanguage.of('gone'), AppLanguage.system);
  });
}
