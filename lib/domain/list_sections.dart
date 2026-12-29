import 'text/normalize.dart' show normalizeKey;
import '../l10n/tr.dart';

/// A stretch of a list that belongs together under the way it is sorted: the
/// songs starting with M, or the ones from 2019.
class ListSection {
  const ListSection({required this.start, required this.label, required this.name});

  /// The index of its first item.
  final int start;

  /// What the strip beside the list shows: a few characters at most.
  final String label;

  /// What is said while it is under the finger.
  final String name;
}

typedef SectionName = ({String label, String name});

/// Where one section ends and the next begins, in a list already in order.
List<ListSection> sectionsOf<T>(List<T> items, SectionName Function(T item) of) {
  final sections = <ListSection>[];
  for (final (index, item) in items.indexed) {
    final (:label, :name) = of(item);
    if (sections.isNotEmpty && sections.last.label == label) continue;
    sections.add(ListSection(start: index, label: label, name: name));
  }
  return sections;
}

/// The first letter of [sortKey], the text a list by name is ordered by.
///
/// Kana go by their row, the way a Japanese index is made; kanji and Hangul,
/// where nearly every name would start a section of its own, are one each.
SectionName nameSection(String sortKey) {
  final key = normalizeKey(sortKey);
  if (key.isEmpty) return (label: '#', name: '#');
  final rune = key.runes.first;
  final kana = rune >= 0x30A1 && rune <= 0x30F6 ? rune - 0x60 : rune;
  final label = switch (rune) {
    >= 0x30 && <= 0x39 => '#',
    _ when kana >= 0x3041 && kana <= 0x3096 => _kanaRow(kana),
    >= 0x3400 && <= 0x9FFF || >= 0xF900 && <= 0xFAFF => '漢',
    >= 0xAC00 && <= 0xD7AF => '한',
    _ => String.fromCharCode(rune).toUpperCase(),
  };
  return (label: label, name: label);
}

String _kanaRow(int kana) => switch (kana) {
  < 0x304B => 'あ',
  < 0x3055 => 'か',
  < 0x305F => 'さ',
  < 0x306A => 'た',
  < 0x306F => 'な',
  < 0x307E => 'は',
  < 0x3083 => 'ま',
  < 0x3089 => 'や',
  < 0x308E => 'ら',
  _ => 'わ',
};

SectionName yearSection(int? year) => year == null
    ? (label: '?', name: tr('No year'))
    : (label: '$year', name: '$year');

/// One by one up to ten, then in steps that grow with the number.
SectionName countSection(int count, String noun) {
  final step = switch (count) {
    < 10 => 1,
    < 50 => 10,
    < 100 => 50,
    < 1000 => 100,
    _ => 1000,
  };
  final floor = count - count % step;
  final label = step == 1 ? '$floor' : '$floor+';
  return (label: label, name: step == 1 ? countOf(floor, noun) : countOf(floor, noun).replaceFirst('$floor', label));
}

/// By the minute up to ten, by ten minutes up to an hour, then by the hour.
SectionName durationSection(int milliseconds) {
  final minutes = milliseconds ~/ 60000;
  if (minutes >= 60) {
    final hours = minutes ~/ 60;
    return (label: '${hours}h', name: hours == 1 ? tr('1 hour') : tr('{0} hours', [hours]));
  }
  if (minutes < 1) return (label: '<1m', name: tr('Under a minute'));
  final floor = minutes < 10 ? minutes : minutes - minutes % 10;
  return (label: '${floor}m', name: floor == 1 ? tr('1 minute') : tr('{0} minutes', [floor]));
}

List<String> get _months => [tr('Jan'), tr('Feb'), tr('Mar'), tr('Apr'), tr('May'), tr('Jun'), tr('Jul'), tr('Aug'), tr('Sep'), tr('Oct'), tr('Nov'), tr('Dec')];

/// By month, or by day when everything happened within two months: most of a
/// library is added on the day it is set up.
SectionName Function(DateTime? at) dateSections(
  Iterable<DateTime?> all, {
  String? never,
}) {
  final months = {for (final at in all) if (at != null) (at.toLocal().year, at.toLocal().month)};
  final byDay = months.length < 3;
  return (at) {
    if (at == null) return (label: '–', name: never ?? tr('Never'));
    final local = at.toLocal();
    final month = _months[local.month - 1];
    return byDay
        ? (label: '${local.day} $month', name: '${local.day} $month ${local.year}')
        : (label: "$month '${(local.year % 100).toString().padLeft(2, '0')}", name: '$month ${local.year}');
  };
}
