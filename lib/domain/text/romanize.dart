/// A best-effort romanisation of Japanese, for suggesting an alias.
///
/// What it is for: a release titled `ぴのきおぴー` on the sleeve is found by
/// someone typing `pinokiopii`, but only if somebody wrote that down as an alias.
/// This does the typing for the part of Japanese that can be done mechanically
/// -- kana, which is a syllabary with fixed readings -- and leaves the rest as it
/// found it.
///
/// **Kanji are not read.** A kanji's reading depends on the word around it, so
/// reading one takes a dictionary, and a plausible wrong reading is worse than
/// none: it looks finished. They are kept in place, spaced off from the kana
/// around them, and reported through [Romanized.unread] so a caller can point
/// at them. (Windows has a Japanese reading engine, but it only answers when the
/// Japanese language pack is installed; on a machine without it, it returns an
/// empty list.)
///
/// **The conventions**, which are choices and not the only ones:
///
/// * ASCII only, with long vowels doubled -- `ou`, `uu`, `oo`, `ei` -- the way
///   word processors, WanaKana and most fan romanisations do it. Macrons would be
///   more correct, but nobody types them, and a search key nobody can type finds
///   nothing.
/// * No apostrophe after ん: `shinya`, not `shin'ya`. The matcher turns
///   punctuation into a word break, which would split what somebody typed as one
///   word. This is a key for finding things, not a transcription for print.
/// * Hepburn spelling: `shi`, `chi`, `tsu`, `fu`, `ji`.
/// * The particles は, へ and を read `wa`, `e` and `o`, as they are said. を is
///   always a particle. は, へ and の are taken for one after a kanji, a katakana
///   word, a Latin word or a space -- and へ at the very end of a hiragana word
///   too -- because that is where a title has them: `君は`, `空へ`, `あなたへ`,
///   `ミクの`. の reads the same wherever it is; it is set apart so that
///   `ミクのうた` comes out as `Miku no Uta` and not `Mikunouta`. A particle is
///   set off with spaces, which is what makes `君の名は` come out as a title
///   and not as a word.
/// * Each romanised word is capitalised, except a lone particle.
/// * Anything it has no rule for -- `★`, `♪`, `†`, a bracket, a script it does not
///   know -- is left exactly as it was. Those are decoration, and decoration is
///   part of the title.
library;

/// What [romanize] made of some text.
class Romanized {
  const Romanized({required this.text, required this.converted, this.unread});

  /// The text, with each kana read out in Latin letters.
  final String text;

  /// Whether any kana was read. Text with none in it has nothing to offer here,
  /// however it is dressed: `ＲＥＯＬ` only changes width.
  final bool converted;

  /// The first run of characters it could not read, as UTF-16 offsets into
  /// [text] -- so they go straight into a text selection. Null when it read
  /// everything.
  final ({int start, int end})? unread;

  bool get isComplete => unread == null;
}

/// Reads the kana in [source] as Latin letters, leaving the rest alone.
///
/// ```
/// romanize('ぴのきおぴー').text        == 'Pinokiopii'
/// romanize('ハロー、プラネット。').text == 'Haroo, Puranetto.'
/// romanize('君の名は。').text          == '君 no 名 wa.'   // kanji kept
/// ```
Romanized romanize(String source) {
  final cps = _fold(source);
  final tokens = <_Token>[];
  var converted = false;

  var i = 0;
  while (i < cps.length) {
    final cp = cps[i];
    var j = i + 1;

    if (_isKana(cp)) {
      while (j < cps.length && _isKana(cps[j])) {
        j++;
      }
      final read = _readKana(cps, i, j);
      converted = converted || read.any((t) => t.kind == _Kind.roman);
      tokens.addAll(read);
    } else if (_isHan(cp) || _isHangul(cp)) {
      while (j < cps.length && (_isHan(cps[j]) || _isHangul(cps[j]))) {
        j++;
      }
      tokens.add(_Token(_Kind.han, _slice(cps, i, j)));
    } else if (_isLatin(cp)) {
      while (j < cps.length && _isLatin(cps[j])) {
        j++;
      }
      tokens.add(_Token(_Kind.latin, _slice(cps, i, j)));
    } else if (_isSpace(cp)) {
      tokens.add(const _Token(_Kind.space, ' '));
    } else {
      tokens.add(_Token(_Kind.symbol, String.fromCharCode(cp)));
    }
    i = j;
  }

  final text = _tidy(_join(tokens));
  return Romanized(text: text, converted: converted, unread: _firstUnread(text));
}

/// Whether [text] still has characters that need reading by a person: kanji,
/// Hangul, or kana nothing turned into letters.
///
/// Used on what is in an alias field, so it can say what is left to do.
bool needsReading(String text) => _firstUnread(text) != null;

// --------------------------------------------------------------------- tokens

enum _Kind { roman, han, latin, space, symbol }

class _Token {
  const _Token(this.kind, this.text, {this.particle = false, this.kata = false});

  final _Kind kind;
  final String text;

  /// Read as a particle, so it stands apart from the words either side.
  final bool particle;

  /// Began in katakana, which is what tells a new word from a hiragana ending
  /// that follows a kanji.
  final bool kata;

  bool get isWord =>
      kind == _Kind.roman || kind == _Kind.han || kind == _Kind.latin;
}

String _slice(List<int> cps, int start, int end) =>
    String.fromCharCodes(cps.sublist(start, end));

/// Joins tokens into a string: spaces where the script changes, capitals where a
/// word begins.
String _join(List<_Token> tokens) {
  final out = StringBuffer();
  _Token? prev;
  var firstWord = true;

  for (final token in tokens) {
    var text = token.text;

    if (token.kind == _Kind.roman) {
      var upper = !token.particle;
      if (upper && prev != null && prev.isWord && !prev.particle) {
        // A hiragana ending after a kanji or a Latin word -- 駆ける, 夜に -- is
        // part of what came before it. A katakana word is a new one.
        upper = token.kata;
      }
      // "no", "ni", "wa" between words stay small: Kimi no Na wa, not No Na Wa.
      if (upper && !firstWord && _smallWords.contains(text)) upper = false;
      if (upper) text = text[0].toUpperCase() + text.substring(1);
    }

    final apart = prev != null &&
        prev.isWord &&
        token.isWord &&
        (prev.kind != token.kind || prev.particle || token.particle);
    if (apart) out.write(' ');

    out.write(text);
    prev = token;
    if (token.isWord) firstWord = false;
  }
  return out.toString();
}

/// Words that are not capitalised in the middle of a title.
const _smallWords = {
  'no', 'ni', 'wa', 'e', 'o', 'to', 'ga', 'de', 'mo', 'ya', 'ka', //
};

String _tidy(String text) {
  return text
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      // "？！" is two marks, not two sentences.
      .replaceAllMapped(RegExp(r'([!?]) (?=[!?])'), (m) => m[1]!);
}

/// The first run of unreadable characters in [text], as UTF-16 offsets.
({int start, int end})? _firstUnread(String text) {
  var offset = 0;
  int? start;
  for (final rune in text.runes) {
    final unread = _isHan(rune) || _isHangul(rune) || _isKana(rune);
    final width = rune > 0xFFFF ? 2 : 1;
    if (unread) {
      start ??= offset;
    } else if (start != null) {
      return (start: start, end: offset);
    }
    offset += width;
  }
  return start == null ? null : (start: start, end: offset);
}

// ------------------------------------------------------------- folding widths

/// Evens out how the text was typed, before anything is read.
///
/// Japanese tag editors emit full-width Latin, half-width katakana and
/// punctuation that carries its own spacing. All of it is brought to one form
/// here, so the rest only has to know one.
List<int> _fold(String source) {
  final out = <int>[];

  for (final rune in source.runes) {
    // A mark that voices the letter before it: か + ゛ is が. Tags written on a
    // Mac come decomposed this way.
    if (out.isNotEmpty) {
      final voiced = rune == 0x3099 || rune == 0x309B || rune == 0xFF9E;
      final semi = rune == 0x309A || rune == 0x309C || rune == 0xFF9F;
      final joined = voiced
          ? _voiced[out.last]
          : semi
              ? _semiVoiced[out.last]
              : null;
      if (joined != null) {
        out[out.length - 1] = joined;
        continue;
      }
    }

    if (rune >= 0xFF66 && rune <= 0xFF9D) {
      // Half-width katakana, in the same order as _halfwidthOrder.
      out.add(_halfwidthOrder.codeUnitAt(rune - 0xFF66));
    } else if (_wideWithSpace.contains(rune)) {
      // ！？：；， carry no space in Japanese typography and want one here.
      out
        ..add(rune - 0xFEE0)
        ..add(0x20);
    } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
      out.add(rune - 0xFEE0); // full-width ASCII onto its ASCII twin
    } else {
      switch (rune) {
        case 0x3000: // ideographic space
          out.add(0x20);
        case 0x30FB: // ・ separates words
        case 0xFF65:
          out.add(0x20);
        case 0x3001: // 、
        case 0xFF64:
          out
            ..add(0x2C)
            ..add(0x20);
        case 0x3002: // 。
        case 0xFF61:
          out
            ..add(0x2E)
            ..add(0x20);
        case 0x301C: // 〜
          out.add(0x7E);
        case 0xFF62: // ｢
          out.add(0x300C);
        case 0xFF63: // ｣
          out.add(0x300D);
        default:
          out.add(rune);
      }
    }
  }
  return out;
}

/// Full-width forms that take a space after them once they are ASCII.
const _wideWithSpace = {0xFF01, 0xFF0C, 0xFF1A, 0xFF1B, 0xFF1F};

/// The full-width katakana for U+FF66 to U+FF9D, in order. Half-width forms are
/// looked up by position rather than typed out, because the glyphs are too
/// alike to proofread.
const _halfwidthOrder =
    'ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノ'
    'ハヒフヘホマミムメモヤユヨラリルレロワン';

const _voicedFrom = 'かきくけこさしすせそたちつてとはひふへほう'
    'カキクケコサシスセソタチツテトハヒフヘホウ';
const _voicedTo = 'がぎぐげござじずぜぞだぢづでどばびぶべぼゔ'
    'ガギグゲゴザジズゼゾダヂヅデドバビブベボヴ';
const _semiFrom = 'はひふへほハヒフヘホ';
const _semiTo = 'ぱぴぷぺぽパピプペポ';

final Map<int, int> _voiced = _pairs(_voicedFrom, _voicedTo);
final Map<int, int> _semiVoiced = _pairs(_semiFrom, _semiTo);

Map<int, int> _pairs(String from, String to) {
  assert(from.length == to.length);
  return {
    for (var i = 0; i < from.length; i++) from.codeUnitAt(i): to.codeUnitAt(i),
  };
}

// ------------------------------------------------------------ character kinds

bool _isHiragana(int c) =>
    (c >= 0x3041 && c <= 0x3096) || c == 0x309D || c == 0x309E;

/// Katakana, including the prolonged sound mark that hiragana borrows.
bool _isKatakana(int c) =>
    (c >= 0x30A1 && c <= 0x30FA) || (c >= 0x30FC && c <= 0x30FE);

bool _isKana(int c) => _isHiragana(c) || _isKatakana(c);

bool _isHan(int c) =>
    (c >= 0x3400 && c <= 0x4DBF) ||
    (c >= 0x4E00 && c <= 0x9FFF) ||
    (c >= 0xF900 && c <= 0xFAFF) ||
    (c >= 0x20000 && c <= 0x2FA1F) ||
    c == 0x3005 || // 々
    c == 0x3006 || // 〆
    c == 0x3007; // 〇

bool _isHangul(int c) =>
    (c >= 0xAC00 && c <= 0xD7AF) ||
    (c >= 0x1100 && c <= 0x11FF) ||
    (c >= 0x3130 && c <= 0x318F);

/// Latin letters and digits, accented ones included.
bool _isLatin(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7);

bool _isSpace(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0 || c == 0x200B;

bool _isWordChar(int c) =>
    _isKana(c) || _isHan(c) || _isHangul(c) || _isLatin(c);

// --------------------------------------------------------------------- reading

/// Whether the hiragana at [i] is a particle rather than part of a word.
bool _isParticle(List<int> cps, int i) {
  final c = cps[i];
  if (c == 0x3092) return true; // を
  if (c != 0x306F && c != 0x3078 && c != 0x306E) return false; // は, へ, の
  if (i == 0) return false;

  // After anything but hiragana it stands alone: 君は, ミクは, 空へ, 39は, ミクの.
  if (!_isHiragana(cps[i - 1])) return true;

  // After hiragana there is no telling は from the end of a word -- ははは --
  // but a へ that ends the title is the particle: あなたへ.
  if (c == 0x3078) {
    return i + 1 >= cps.length || !_isWordChar(cps[i + 1]);
  }
  return false;
}

/// Reads a run of kana. The run is `cps[start, end)`; the characters around it
/// are consulted only to tell a particle from the middle of a word.
List<_Token> _readKana(List<int> cps, int start, int end) {
  final tokens = <_Token>[];
  final word = StringBuffer();
  var wordIsKatakana = false;
  var inWord = false;
  var doubled = false; // a っ waiting for the consonant it doubles
  String? last; // the syllable just written, for the vowel a ー lengthens

  void flush() {
    if (word.isNotEmpty) {
      tokens.add(_Token(_Kind.roman, word.toString(), kata: wordIsKatakana));
    }
    word.clear();
    inWord = false;
    doubled = false;
    last = null;
  }

  var i = start;
  while (i < end) {
    final raw = cps[i];
    final hiragana = _isHiragana(raw);
    // Hiragana is read through the katakana table: one table, not two.
    final c = hiragana ? raw + 0x60 : raw;
    final ch = String.fromCharCode(c);

    if (c == 0x30C3) {
      // ッ
      doubled = true;
      i++;
      continue;
    }

    if (c == 0x30FC) {
      // ー repeats the vowel before it.
      final vowel = last == null ? null : last![last!.length - 1];
      word.write(vowel != null && 'aiueo'.contains(vowel) ? vowel : '-');
      inWord = true;
      i++;
      continue;
    }

    if (hiragana && _isParticle(cps, i)) {
      flush();
      final reading = switch (raw) {
        0x306F => 'wa', // は
        0x3078 => 'e', // へ
        0x306E => 'no', // の
        _ => 'o', // を
      };
      tokens.add(_Token(_Kind.roman, reading, particle: true));
      i++;
      continue;
    }

    final base = _syllables[ch];
    if (base == null) {
      // Kana-shaped, but with no reading: an iteration mark, say. Left as it is.
      flush();
      tokens.add(_Token(_Kind.han, String.fromCharCode(raw)));
      i++;
      continue;
    }

    var syllable = base;
    var used = 1;
    if (i + 1 < end) {
      final next = cps[i + 1];
      final nextC = _isHiragana(next) ? next + 0x60 : next;
      final joined = _joined[ch + String.fromCharCode(nextC)];
      if (joined != null) {
        syllable = joined;
        used = 2;
      }
    }

    if (doubled) {
      syllable = _double(syllable);
      doubled = false;
    }
    if (!inWord) {
      wordIsKatakana = !hiragana;
      inWord = true;
    }
    word.write(syllable);
    last = syllable;
    i += used;
  }
  flush();
  return tokens;
}

/// The syllable with its consonant doubled, as a っ asks for: `kk`, `tt`,
/// `ssh`, `tts`, and `tch` for `ch`. Nothing is doubled before a vowel or ん.
String _double(String syllable) {
  if (syllable.startsWith('ch')) return 't$syllable';
  return 'aiueon-'.contains(syllable[0]) ? syllable : '${syllable[0]}$syllable';
}

/// Kana by katakana letter. Hiragana is folded onto these before the lookup.
const _syllables = <String, String>{
  // The small forms read as their vowel when nothing joins them.
  'ア': 'a', 'イ': 'i', 'ウ': 'u', 'エ': 'e', 'オ': 'o', //
  'ァ': 'a', 'ィ': 'i', 'ゥ': 'u', 'ェ': 'e', 'ォ': 'o',
  'カ': 'ka', 'キ': 'ki', 'ク': 'ku', 'ケ': 'ke', 'コ': 'ko',
  'ヵ': 'ka', 'ヶ': 'ke',
  'ガ': 'ga', 'ギ': 'gi', 'グ': 'gu', 'ゲ': 'ge', 'ゴ': 'go',
  'サ': 'sa', 'シ': 'shi', 'ス': 'su', 'セ': 'se', 'ソ': 'so',
  'ザ': 'za', 'ジ': 'ji', 'ズ': 'zu', 'ゼ': 'ze', 'ゾ': 'zo',
  'タ': 'ta', 'チ': 'chi', 'ツ': 'tsu', 'テ': 'te', 'ト': 'to',
  'ダ': 'da', 'ヂ': 'ji', 'ヅ': 'zu', 'デ': 'de', 'ド': 'do',
  'ナ': 'na', 'ニ': 'ni', 'ヌ': 'nu', 'ネ': 'ne', 'ノ': 'no',
  'ハ': 'ha', 'ヒ': 'hi', 'フ': 'fu', 'ヘ': 'he', 'ホ': 'ho',
  'バ': 'ba', 'ビ': 'bi', 'ブ': 'bu', 'ベ': 'be', 'ボ': 'bo',
  'パ': 'pa', 'ピ': 'pi', 'プ': 'pu', 'ペ': 'pe', 'ポ': 'po',
  'マ': 'ma', 'ミ': 'mi', 'ム': 'mu', 'メ': 'me', 'モ': 'mo',
  'ヤ': 'ya', 'ユ': 'yu', 'ヨ': 'yo', 'ャ': 'ya', 'ュ': 'yu', 'ョ': 'yo',
  'ラ': 'ra', 'リ': 'ri', 'ル': 'ru', 'レ': 're', 'ロ': 'ro',
  'ワ': 'wa', 'ヮ': 'wa', 'ヰ': 'i', 'ヱ': 'e', 'ヲ': 'o',
  'ン': 'n',
  'ヴ': 'vu', 'ヷ': 'va', 'ヸ': 'vi', 'ヹ': 've', 'ヺ': 'vo',
};

/// Two kana that read as one sound: the contracted `きゃ` and the sounds that
/// only loanwords need. Anything not listed is two syllables.
const _joined = <String, String>{
  'キャ': 'kya', 'キュ': 'kyu', 'キョ': 'kyo', //
  'ギャ': 'gya', 'ギュ': 'gyu', 'ギョ': 'gyo',
  'シャ': 'sha', 'シュ': 'shu', 'ショ': 'sho',
  'ジャ': 'ja', 'ジュ': 'ju', 'ジョ': 'jo',
  'ヂャ': 'ja', 'ヂュ': 'ju', 'ヂョ': 'jo',
  'チャ': 'cha', 'チュ': 'chu', 'チョ': 'cho',
  'ニャ': 'nya', 'ニュ': 'nyu', 'ニョ': 'nyo',
  'ヒャ': 'hya', 'ヒュ': 'hyu', 'ヒョ': 'hyo',
  'ビャ': 'bya', 'ビュ': 'byu', 'ビョ': 'byo',
  'ピャ': 'pya', 'ピュ': 'pyu', 'ピョ': 'pyo',
  'ミャ': 'mya', 'ミュ': 'myu', 'ミョ': 'myo',
  'リャ': 'rya', 'リュ': 'ryu', 'リョ': 'ryo',
  'イェ': 'ye',
  'ウァ': 'wa', 'ウィ': 'wi', 'ウェ': 'we', 'ウォ': 'wo',
  'ヴァ': 'va', 'ヴィ': 'vi', 'ヴェ': 've', 'ヴォ': 'vo', 'ヴュ': 'vyu',
  'クァ': 'kwa', 'クィ': 'kwi', 'クェ': 'kwe', 'クォ': 'kwo',
  'グァ': 'gwa', 'グィ': 'gwi', 'グェ': 'gwe', 'グォ': 'gwo',
  'シェ': 'she', 'ジェ': 'je', 'チェ': 'che',
  'スィ': 'si', 'ズィ': 'zi',
  'ツァ': 'tsa', 'ツィ': 'tsi', 'ツェ': 'tse', 'ツォ': 'tso',
  'ティ': 'ti', 'テュ': 'tyu', 'ディ': 'di', 'デュ': 'dyu',
  'トゥ': 'tu', 'ドゥ': 'du',
  'ファ': 'fa', 'フィ': 'fi', 'フェ': 'fe', 'フォ': 'fo', 'フュ': 'fyu',
};
