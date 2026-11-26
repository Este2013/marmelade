/// How alike two names are, for suggesting which of several things somebody
/// most likely means.
///
/// Not a search: search asks whether a name *contains* what was typed. This asks
/// the opposite question -- given a name, which other names are probably the
/// same thing under a different spelling -- which is what finding the album an
/// emptied one should be folded into comes down to.
library;

import 'normalize.dart';

/// A score from 0 (nothing in common) to 1 (the same name), for two names as
/// they are written: both are folded with [normalizeKey] first, so case,
/// accents, punctuation and full-width letters make no difference.
double nameSimilarity(String a, String b) =>
    keySimilarity(normalizeKey(a), normalizeKey(b));

/// [nameSimilarity] for two names that are already [normalizeKey] keys, which is
/// what the database stores -- so comparing one name with thousands of albums
/// folds each of them once, when it was written, rather than on every question.
///
/// Three tiers, and the gaps between them are the point:
///
///  * **The same name** is 1.
///  * **One name is the other with more words** -- "Antenna" and "Antenna
///    (Deluxe Edition)", "The Shimmering Voyage" and "The Shimmering Voyage
///    Vol. 2" -- scores between 0.8 and 0.95, nearer the top the less was added.
///    That is the commonest way one release turns into two in a library, and the
///    shape a name takes when a tag was edited, so it outranks anything fuzzy.
///  * **Everything else** is how much of the spelling they share, scaled to stay
///    under 0.8 so that a long run of coincidentally shared letters can never
///    beat a name that really does contain the other.
double keySimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;

  final shorter = a.length <= b.length ? a : b;
  final longer = a.length <= b.length ? b : a;
  // Whole words only, or "art" would be "contained" in "heart".
  if (' $longer '.contains(' $shorter ')) {
    return 0.8 + 0.15 * (shorter.length / longer.length);
  }

  return 0.8 * _dice(a.replaceAll(' ', ''), b.replaceAll(' ', ''));
}

/// The Sørensen-Dice coefficient over pairs of neighbouring characters.
///
/// Pairs rather than single letters because "listen" and "silent" share every
/// letter and almost no pair, and pairs rather than longer runs because a song
/// or album title is short enough that anything longer would find nothing in
/// common between two spellings of the same word. Characters are runes, so a
/// Japanese title is compared by the characters it is written in rather than by
/// the halves of surrogate pairs.
double _dice(String a, String b) {
  final left = _pairs(a);
  final right = _pairs(b);
  final total = _count(left) + _count(right);
  if (total == 0) return 0;

  var shared = 0;
  for (final entry in left.entries) {
    final other = right[entry.key];
    if (other != null) shared += entry.value < other ? entry.value : other;
  }
  return 2 * shared / total;
}

Map<String, int> _pairs(String text) {
  final runes = text.runes.toList();
  final out = <String, int>{};
  for (var i = 0; i + 1 < runes.length; i++) {
    final pair = String.fromCharCodes([runes[i], runes[i + 1]]);
    out[pair] = (out[pair] ?? 0) + 1;
  }
  return out;
}

int _count(Map<String, int> pairs) =>
    pairs.values.fold(0, (sum, one) => sum + one);
