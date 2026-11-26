import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/text/romanize.dart';

/// Reading kana out as Latin letters, to suggest an alias.
///
/// The point is a search key somebody can type, so these pin the conventions
/// that decide whether it is one: ASCII, long vowels doubled, no apostrophe. And
/// what it must *not* do -- read a kanji, or tidy away decoration -- matters as
/// much as what it does.
void main() {
  String r(String source) => romanize(source).text;

  /// Runs every pair, naming the one that failed.
  void expectAll(Map<String, String> cases) {
    for (final entry in cases.entries) {
      expect(r(entry.key), entry.value, reason: 'romanize("${entry.key}")');
    }
  }

  group('the syllabary', () {
    test('every row, in hiragana and katakana', () {
      expectAll({
        'あいうえお': 'Aiueo',
        'かきくけこ': 'Kakikukeko',
        'さしすせそ': 'Sashisuseso',
        'たちつてと': 'Tachitsuteto',
        'なにぬねの': 'Naninuneno',
        'まみむめも': 'Mamimumemo',
        'やゆよ': 'Yayuyo',
        'らりるれろ': 'Rarirurero',
        'アイウエオ': 'Aiueo',
        'カキクケコ': 'Kakikukeko',
        'サシスセソ': 'Sashisuseso',
        'タチツテト': 'Tachitsuteto',
        'ナニヌネノ': 'Naninuneno',
        'ハヒフヘホ': 'Hahifuheho',
        'マミムメモ': 'Mamimumemo',
        'ヤユヨ': 'Yayuyo',
        'ラリルレロ': 'Rarirurero',
        'ワヲン': 'Waon',
      });
    });

    test('a word with a leading は is not a particle', () {
      expect(r('はひふへほ'), 'Hahifuheho');
    });

    test('voiced and half-voiced', () {
      expectAll({
        'がぎぐげご': 'Gagigugego',
        'ざじずぜぞ': 'Zajizuzezo',
        'だぢづでど': 'Dajizudedo',
        'ばびぶべぼ': 'Babibubebo',
        'ぱぴぷぺぽ': 'Papipupepo',
      });
    });

    test('Hepburn: shi, chi, tsu, fu, ji', () {
      expectAll({'し': 'Shi', 'ち': 'Chi', 'つ': 'Tsu', 'ふ': 'Fu', 'じ': 'Ji'});
    });

    test('contracted sounds', () {
      expectAll({
        'きゃきゅきょ': 'Kyakyukyo',
        'しゃしゅしょ': 'Shashusho',
        'ちゃちゅちょ': 'Chachucho',
        'じゃじゅじょ': 'Jajujo',
        'にゃ': 'Nya',
        'ひゃ': 'Hya',
        'みゅ': 'Myu',
        'りょ': 'Ryo',
        'ぎゃ': 'Gya',
        'びょ': 'Byo',
        'ぴゅ': 'Pyu',
      });
    });

    test('sounds that only loanwords need', () {
      expectAll({
        'ファイト': 'Faito',
        'フォーク': 'Fooku',
        'ヴァイオリン': 'Vaiorin',
        'ウィンド': 'Windo',
        'ウォーター': 'Wootaa',
        'チェック': 'Chekku',
        'シェフ': 'Shefu',
        'ジェット': 'Jetto',
        'ディスコ': 'Disuko',
        'パーティー': 'Paatii',
        'トゥー': 'Tuu',
        'ツァ': 'Tsa',
        'ヴ': 'Vu',
      });
    });

    test('a small kana nothing joins reads as its vowel', () {
      expect(r('カァ'), 'Kaa');
    });

    test('every hiragana and katakana reads as plain ASCII letters', () {
      // Nothing in the syllabary may fall through to being left as kana.
      for (var c = 0x3041; c <= 0x3096; c++) {
        final text = r(String.fromCharCode(c));
        expect(text, matches(RegExp(r'^[A-Za-z]*$')), reason: 'U+${c.toRadixString(16)}');
      }
      for (var c = 0x30A1; c <= 0x30FA; c++) {
        final text = r(String.fromCharCode(c));
        expect(text, matches(RegExp(r'^[A-Za-z]*$')), reason: 'U+${c.toRadixString(16)}');
      }
    });
  });

  group('doubled consonants', () {
    test('っ doubles the next consonant', () {
      expectAll({
        'がっこう': 'Gakkou',
        'きって': 'Kitte',
        'ぽっぽ': 'Poppo',
        'ねっこ': 'Nekko',
        'ヒット': 'Hitto',
        'ベッド': 'Beddo',
        'ハッピー': 'Happii',
        'まっつ': 'Mattsu',
      });
    });

    test('with the spellings Hepburn gives it: ssh, tch, jj', () {
      expectAll({
        'ざっし': 'Zasshi',
        'いっしょ': 'Issho',
        'まっちゃ': 'Matcha',
        'ジャッジ': 'Jajji',
      });
    });

    test('and is dropped when there is no consonant to double', () {
      expectAll({
        'あっ': 'A',
        'あっあ': 'Aa',
        'ッ': '',
      });
    });
  });

  group('ん and long vowels', () {
    test('ん is n, with no apostrophe', () {
      // The matcher turns an apostrophe into a word break, which would split
      // what somebody typed as one word.
      expectAll({
        'ほんや': 'Honya',
        'しんや': 'Shinya',
        'ぜんぶ': 'Zenbu',
        'かんぱい': 'Kanpai',
      });
    });

    test('ー repeats the vowel before it', () {
      expectAll({
        'コーヒー': 'Koohii',
        'ラーメン': 'Raamen',
        'スーパー': 'Suupaa',
        'ぴのきおぴー': 'Pinokiopii',
        'キャリーぱみゅぱみゅ': 'Kyariipamyupamyu',
      });
    });

    test('hiragana long vowels are written out, not shortened', () {
      // ASCII, and what a word processor produces: the reason is in the file's
      // own header.
      expectAll({
        'とうきょう': 'Toukyou',
        'おおさか': 'Oosaka',
        'せんせい': 'Sensei',
        'ようこそ': 'Youkoso',
        'ありがとう': 'Arigatou',
      });
    });

    test('a ー with no vowel before it is a hyphen', () {
      expect(r('ンー'), 'N-');
    });
  });

  group('how it was typed', () {
    test('half-width katakana, with its marks', () {
      expectAll({
        'ﾋﾟｱﾉ': 'Piano',
        'ｶﾞｯｺｳ': 'Gakkou',
        'ﾊﾟｰﾃｨｰ': 'Paatii',
        'ｱｲｳ': 'Aiu',
      });
    });

    test('every half-width katakana is understood', () {
      for (var c = 0xFF66; c <= 0xFF9D; c++) {
        final result = romanize(String.fromCharCode(c));
        expect(result.isComplete, isTrue, reason: 'U+${c.toRadixString(16)}');
        // A lone ｯ doubles a consonant that is not there, and says nothing.
        if (c != 0xFF6F) {
          expect(result.converted, isTrue, reason: 'U+${c.toRadixString(16)}');
        }
      }
    });

    test('a voicing mark written separately joins its letter', () {
      // Tags written on a Mac arrive decomposed.
      expect(r('が'), 'Ga');
      expect(r('ぱ'), 'Pa');
      expect(r('ガ'), 'Ga');
    });

    test('full-width Latin and digits become ASCII', () {
      expectAll({
        'ＲＥＯＬ': 'REOL',
        '１２３': '123',
        'Ｒｅ：ゼロ': 'Re: Zero',
      });
    });

    test('text with no kana is not a conversion at all', () {
      // Only its width changed; there is nothing here to suggest.
      expect(romanize('ＲＥＯＬ').converted, isFalse);
      expect(romanize('Hello').converted, isFalse);
      expect(romanize('千本桜').converted, isFalse);
      expect(romanize('ぴ').converted, isTrue);
    });
  });

  group('particles', () {
    test('を is always o', () {
      expect(r('ちょうをみた'), 'Chou o Mita');
    });

    test('は and へ read wa and e after a kanji, set apart', () {
      expectAll({
        '君の名は。': '君 no 名 wa.',
        '空へ': '空 e',
        '私はあなた': '私 wa Anata',
      });
    });

    test('and after katakana or a number', () {
      expectAll({
        'ミクは': 'Miku wa',
        'ミクへ': 'Miku e',
        '39は': '39 wa',
        'ようこそジャパリパークへ': 'Youkosojaparipaaku e',
      });
    });

    test('and standing alone between spaces', () {
      expect(r('きみ は なに'), 'Kimi wa Nani');
    });

    test('の is set apart after a kanji, a katakana word or Latin', () {
      // It reads no wherever it is. The space is for the person: ミクのうた is
      // three words, and Mikunouta hides that.
      expectAll({
        'ミクのうた': 'Miku no Uta',
        '初音ミクの消失': '初音 Miku no 消失',
        'AKB48のうた': 'AKB48 no Uta',
        'iPhoneのうた': 'iPhone no Uta',
      });
    });

    test('but inside a hiragana word の is just a letter', () {
      expectAll({
        'きみのなまえ': 'Kiminonamae',
        'のり': 'Nori',
        'ののか': 'Nonoka',
      });
    });

    test('へ that ends a hiragana word is the particle', () {
      expect(r('あなたへ'), 'Anata e');
    });

    test('but は and へ inside a word are not', () {
      expectAll({
        'はるのうた': 'Harunouta',
        'ははは': 'Hahaha',
        'あなたへの': 'Anataheno',
        'ミクハ': 'Mikuha',
      });
    });

    test('a particle is the one known limit: こんにちは stays ha', () {
      // After hiragana there is no telling は from the end of a word, so it is
      // left as the letter it is. Here that is wrong, and it is a one-letter
      // fix for the person looking at it.
      expect(r('こんにちは'), 'Konnichiha');
    });

    test('ヲ in katakana is a letter, not a particle', () {
      expect(r('ヲタク'), 'Otaku');
    });
  });

  group('mixed scripts', () {
    test('kanji are kept, with the kana beside them read', () {
      expectAll({
        '夜に駆ける': '夜 ni 駆 keru',
        '初音ミク': '初音 Miku',
        '恋愛サーキュレーション': '恋愛 Saakyureeshon',
      });
    });

    test('a hiragana ending after a kanji is not a new word', () {
      // 駆ける is one word; ミク after 初音 is another.
      expect(r('駆ける'), '駆 keru');
      expect(r('初音ミク'), '初音 Miku');
    });

    test('Latin and digits are kept as typed, and set apart', () {
      expectAll({
        'ありがとうThanks': 'Arigatou Thanks',
        'TVアニメ': 'TV Anime',
        'ミク39': 'Miku 39',
        'AKB48': 'AKB48',
      });
    });

    test('Latin that already has its own case keeps it', () {
      expect(r('iPhoneうた'), 'iPhone uta');
    });

    test('a title already in Latin letters is left alone', () {
      expectAll({
        'Hello': 'Hello',
        'Björk': 'Björk',
        'AC/DC': 'AC/DC',
        'Re:Zero': 'Re:Zero',
      });
    });

    test('other scripts are left as they were', () {
      expectAll({'Привет': 'Привет', 'Ψ': 'Ψ'});
    });
  });

  group('words and spaces', () {
    test('spaces in the source are kept, once', () {
      expectAll({
        'ぴの　きおぴー': 'Pino Kiopii',
        'ぴの   きおぴー': 'Pino Kiopii',
        '  ぴの  ': 'Pino',
      });
    });

    test('a middle dot separates words', () {
      expect(r('ジョン・レノン'), 'Jon Renon');
    });

    test('each word is capitalised, a lone particle is not', () {
      expectAll({
        'きみ の なまえ': 'Kimi no Namae',
        'の': 'No', // first word: capitalised whatever it is
        'ひとり と ふたり': 'Hitori to Futari',
      });
    });
  });

  group('punctuation and decoration', () {
    test('Japanese punctuation becomes its ASCII twin, with its space', () {
      expectAll({
        'ハロー、プラネット。': 'Haroo, Puranetto.',
        'ありがとう！またね': 'Arigatou! Matane',
        'なに？': 'Nani?',
        'なに？！': 'Nani?!',
        'Ｒｅ：ゼロ': 'Re: Zero',
      });
    });

    test('ASCII punctuation is not given a space it did not have', () {
      expect(r('Re:ゼロ'), 'Re:Zero');
    });

    test('the sparkly characters are left exactly where they were', () {
      expectAll({
        'ゆめ★': 'Yume★',
        '☆ゆめ☆': '☆Yume☆',
        '♪ララ♪': '♪Rara♪',
        '†ゆめ†': '†Yume†',
        '♡ゆめ♡': '♡Yume♡',
        '「ありがとう」': '「Arigatou」',
        'ゆめ…': 'Yume…',
        '∀ガンダム': '∀Gandamu',
      });
    });

    test('a wave dash, either kind, becomes a tilde', () {
      expectAll({'ゆめ～': 'Yume~', 'ゆめ〜': 'Yume~'});
    });
  });

  group('what it cannot read', () {
    test('kanji alone are left, and said to be', () {
      final result = romanize('千本桜');
      expect(result.text, '千本桜');
      expect(result.converted, isFalse);
      expect(result.unread, (start: 0, end: 3));
      expect(result.isComplete, isFalse);
    });

    test('the first run of them is what is pointed at', () {
      expect(romanize('夜に駆ける').unread, (start: 0, end: 1));
      final tail = romanize('ゆめ千本桜');
      expect(tail.text, 'Yume 千本桜');
      expect(tail.unread, (start: 5, end: 8));
    });

    test('a character outside the first plane counts as two', () {
      // The offsets are UTF-16, because that is what a text selection uses.
      final result = romanize('𠮷野家');
      expect(result.text, '𠮷野家');
      expect(result.unread, (start: 0, end: 4));
    });

    test('Hangul is not read either', () {
      final result = romanize('방탄소년단');
      expect(result.text, '방탄소년단');
      expect(result.converted, isFalse);
      expect(result.unread, (start: 0, end: 5));
    });

    test('a fully read title says so', () {
      final result = romanize('ぴのきおぴー');
      expect(result.isComplete, isTrue);
      expect(result.unread, isNull);
    });

    test('kana with no reading is flagged, not dropped', () {
      // An iteration mark: rare, and not something to guess at.
      final result = romanize('こゝろ');
      expect(result.text, contains('ゝ'));
      expect(result.isComplete, isFalse);
    });
  });

  group('needsReading', () {
    test('is true while kanji, Hangul or unread kana are left', () {
      expect(needsReading('夜 ni 駆 keru'), isTrue);
      expect(needsReading('방탄'), isTrue);
      expect(needsReading('ゝ'), isTrue);
    });

    test('is false once it is all letters, decoration included', () {
      expect(needsReading('Yoru ni Kakeru'), isFalse);
      expect(needsReading('Yume★'), isFalse);
      expect(needsReading(''), isFalse);
    });
  });

  group('whatever it is given', () {
    test('nothing in, nothing out', () {
      final result = romanize('');
      expect(result.text, '');
      expect(result.converted, isFalse);
      expect(result.unread, isNull);
      expect(r('   '), '');
    });

    test('doing it twice changes nothing', () {
      for (final title in [
        'ぴのきおぴー',
        '夜に駆ける',
        '君の名は。',
        'ハロー、プラネット。',
        '☆ゆめ☆',
        'Hello',
      ]) {
        final once = r(title);
        expect(r(once), once, reason: title);
      }
    });

    test('a long run does not go wrong', () {
      final long = 'あいうえお' * 2000;
      expect(r(long).length, 'Aiueo'.length * 2000);
    });
  });
}
