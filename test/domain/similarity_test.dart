import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/text/similarity.dart';

/// Which of several names is probably the same thing under another spelling.
///
/// What matters here is the *order* the answers come in, so most of these are
/// comparisons rather than thresholds.
void main() {
  group('the same name', () {
    test('scores one', () {
      expect(nameSimilarity('Antenna', 'Antenna'), 1);
    });

    test('whatever the case, accents or punctuation', () {
      expect(nameSimilarity('Björk: Homogenic!', 'bjork homogenic'), 1);
    });

    test('in hiragana or katakana, full-width or not', () {
      expect(nameSimilarity('ぴのきおぴー', 'ピノキオピー'), 1);
      expect(nameSimilarity('ＲＥＯＬ', 'reol'), 1);
    });
  });

  group('one name being the other with more words', () {
    test('scores high, and higher the less was added', () {
      final small = nameSimilarity('Antenna', 'Antenna Deluxe');
      final large = nameSimilarity('Antenna', 'Antenna Deluxe Edition Remastered');

      expect(small, greaterThan(0.8));
      expect(large, greaterThan(0.8));
      expect(small, greaterThan(large));
    });

    test('is the commonest way one release becomes two', () {
      expect(
        nameSimilarity('The Shimmering Voyage', 'The Shimmering Voyage Vol. 2'),
        greaterThan(0.85),
      );
    });

    test('wins over anything merely spelled alike', () {
      final contained = nameSimilarity('Antenna', 'Antenna (Deluxe Edition)');
      final alike = nameSimilarity('Antenna', 'Antennae');

      expect(contained, greaterThan(alike));
    });

    test('means whole words: "art" is not inside "heart"', () {
      expect(nameSimilarity('Art', 'Heart'), lessThan(0.8));
    });
  });

  group('names that are only spelled alike', () {
    test('score by how much spelling they share, below the tier above', () {
      final score = nameSimilarity('Shimmering Voyage', 'Shimmerng Voyage');

      expect(score, greaterThan(0.6));
      expect(score, lessThan(0.8));
    });

    test('are scored the same either way round', () {
      expect(
        nameSimilarity('Dream of the Wind', 'Dreams of Wind'),
        nameSimilarity('Dreams of Wind', 'Dream of the Wind'),
      );
    });

    test('notice a different order of the same words', () {
      expect(nameSimilarity('Blue Moon Night', 'Night Blue Moon'),
          greaterThan(0.5));
    });

    test('score close to nothing when nothing is shared', () {
      expect(nameSimilarity('Antenna', 'Zzzzzz'), lessThan(0.1));
    });

    test('compare Japanese by the characters it is written in', () {
      // No spaces to mark where one word ends, so this is as a spelling and
      // not as one name containing another -- but it still ranks far above a
      // title with nothing in common.
      final alike = nameSimilarity('星空のメロディ', '星空のメロディー');
      final unrelated = nameSimilarity('星空のメロディ', '海辺の散歩');

      expect(alike, greaterThan(0.6));
      expect(unrelated, lessThan(0.3));
      expect(alike, greaterThan(unrelated));
    });
  });

  group('nothing to compare', () {
    test('an empty name is like nothing', () {
      expect(nameSimilarity('', 'Antenna'), 0);
      expect(nameSimilarity('Antenna', ''), 0);
      expect(nameSimilarity('', ''), 0);
    });

    test('a single character is only like itself', () {
      expect(nameSimilarity('a', 'b'), 0);
      expect(nameSimilarity('a', 'a'), 1);
    });

    test('a name of nothing but punctuation is nothing', () {
      expect(nameSimilarity('???', 'Antenna'), 0);
    });
  });

  group('keys that are already folded', () {
    test('score the same as the names they came from', () {
      expect(keySimilarity('antenna', 'antenna deluxe'),
          nameSimilarity('Antenna', 'Antenna Deluxe'));
    });
  });
}
