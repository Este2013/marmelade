import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/list_sections.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/list_sections_by_sort.dart';

void main() {
  String letter(String key) => nameSection(key).label;

  test('names go by their first letter, whatever the script', () {
    expect([for (final key in ['apple', 'Ärger', '7th', '"Zed"', '', 'ガール', 'ハロー', '東京', '한국', 'Жук']) letter(key)],
        ['A', 'A', '#', 'Z', '#', 'か', 'は', '漢', '한', 'Ж']);
  });

  test('a section starts where the label changes', () {
    final sections = sectionsOf(['a', 'ab', 'b', 'c', 'cc'], nameSection);
    expect([for (final s in sections) (s.start, s.label)], [(0, 'A'), (2, 'B'), (3, 'C')]);
  });

  test('counts and lengths are grouped more coarsely as they grow', () {
    expect([for (final n in [0, 1, 9, 14, 72, 340, 4200]) countSection(n, 'play').label],
        ['0', '1', '9', '10+', '50+', '300+', '4000+']);
    expect(countSection(1, 'play').name, '1 play');
    expect([for (final m in [0.5, 3, 27, 61]) durationSection((m * 60000).round()).label], ['<1m', '3m', '20m', '1h']);
  });

  test('dates go by month, or by day when they are close together', () {
    final far = [DateTime(2026, 3, 2), DateTime(2025, 12, 1), DateTime(2024, 1, 1), null];
    expect([for (final at in far) dateSections(far)(at).label], ["Mar '26", "Dec '25", "Jan '24", '–']);
    final near = [DateTime(2026, 3, 2), DateTime(2026, 3, 1)];
    expect([for (final at in near) dateSections(near)(at).label], ['2 Mar', '1 Mar']);
  });

  test('songs follow the order they are in', () {
    TrackRow song(String title, int year, int plays) =>
        TrackRow(id: 1, title: title, credits: const [], durationMs: 1, releaseYear: year, playCount: plays);
    final songs = [song('B', 2020, 3), song('A', 2019, 2)];
    expect([for (final s in trackSections(songs, LibrarySort.nameDescending)) s.label], ['B', 'A']);
    expect([for (final s in trackSections(songs, LibrarySort.releaseYear)) s.label], ['2020', '2019']);
    expect([for (final s in trackSections(songs, LibrarySort.mostPlayed)) s.name], ['3 plays', '2 plays']);
    expect(trackSections(songs, LibrarySort.random), isEmpty);
  });
}
