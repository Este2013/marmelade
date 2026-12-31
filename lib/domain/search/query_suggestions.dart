import 'smart_query.dart';
import '../../l10n/tr.dart';

/// The word the caret is in, and where it sits in the text.
///
/// Suggestions replace this and nothing else. Replacing the whole query would
/// throw away the clauses someone already wrote; replacing "the last word"
/// would be wrong the moment they go back to fix something in the middle.
class QueryToken {
  const QueryToken({
    required this.start,
    required this.end,
    required this.text,
  });

  final int start;
  final int end;
  final String text;

  bool get isEmpty => text.isEmpty;

  /// Whether this token negates, and how it was spelled -- `-` or `not:`,
  /// kept verbatim so a suggestion doesn't silently swap one for the other.
  bool get isNegated => negationPrefix.isNotEmpty;

  String get negationPrefix {
    if (text.startsWith('-') && text.length > 1) return '-';
    if (text.toLowerCase().startsWith('not:') && text.length > 4) {
      return 'not:';
    }
    return '';
  }

  /// The token without its negation prefix.
  String get body => text.substring(negationPrefix.length);
}

/// What should be offered where the caret is.
enum SuggestionKind {
  /// Nothing typed yet in this word: offer the fields.
  fields,

  /// A partial field name: offer the fields that match.
  matchingFields,

  /// A field and a separator: offer names for it.
  names,

  /// A field that takes a number: offer comparators.
  comparators,

  /// A field that takes an age: offer spans.
  ages,

  /// `is:` and a separator: offer flags.
  flags,

  /// A bare word, or a regex already being typed. Nothing to suggest.
  none,
}

/// What to suggest, and for what.
class SuggestionRequest {
  const SuggestionRequest({
    required this.kind,
    required this.token,
    this.field,
    this.partial = '',
    this.separator = ':',
  });

  final SuggestionKind kind;
  final QueryToken token;

  /// The field whose values are wanted, when [kind] needs one.
  final QueryField? field;

  /// What has been typed of the value so far.
  final String partial;

  /// The separator the field was written with -- `:` for contains/regex,
  /// `=` for exact. Kept so a suggestion completes in the mode already being
  /// typed instead of silently switching it to contains.
  final String separator;
}

/// Reads the token at [caret] out of [text].
///
/// Words are separated by spaces, and a quoted run counts as one word so that
/// `album:"Comic and` is still being typed rather than three tokens.
QueryToken tokenAt(String text, int caret) {
  final at = caret.clamp(0, text.length);

  // Scanned forward from the start rather than backwards from the caret.
  // Whether a space is inside quotes depends on every quote before it, and
  // walking backwards can only see the ones it has already passed -- which put
  // the caret in the middle of `album:"Comic and Cosmic"` in the wrong word.
  var start = 0;
  var inQuotes = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '"') inQuotes = !inQuotes;
    if (char != ' ' || inQuotes) continue;

    if (i >= at) {
      return QueryToken(start: start, end: i, text: text.substring(start, i));
    }
    start = i + 1;
  }

  return QueryToken(
    start: start,
    end: text.length,
    text: text.substring(start),
  );
}

/// Finds a leading `field:` or `field=` in [body], the same way the parser
/// does -- checked against every known field's own keyword rather than by
/// scanning for the first separator, so `AD:HOUSE` still reads as a bare
/// word instead of a field named "ad".
(QueryField, String, String)? _splitField(String body) {
  for (final field in QueryField.values) {
    if (body.length <= field.keyword.length) continue;
    if (body.substring(0, field.keyword.length).toLowerCase() !=
        field.keyword) {
      continue;
    }
    final sep = body[field.keyword.length];
    if (sep != ':' && sep != '=') continue;
    return (field, sep, body.substring(field.keyword.length + 1));
  }
  return null;
}

/// Works out what to offer at [caret].
SuggestionRequest suggestionAt(String text, int caret) {
  final token = tokenAt(text, caret);
  final body = token.body;

  final split = _splitField(body);
  if (split == null) {
    // A separator that didn't match any known field -- "AD:HOUSE" is an
    // album, not a field named "ad" -- is a bare word with nothing to
    // suggest, not a partial field name to complete.
    if (body.contains(':') || body.contains('=')) {
      return SuggestionRequest(
        kind: SuggestionKind.none,
        token: token,
        partial: body,
      );
    }
    return SuggestionRequest(
      kind:
          body.isEmpty ? SuggestionKind.fields : SuggestionKind.matchingFields,
      token: token,
      partial: body,
    );
  }

  final (field, separator, value) = split;

  // A regex already under way: it is typed freely, not picked from a list.
  if (separator == ':' && value.startsWith('r"')) {
    return SuggestionRequest(
      kind: SuggestionKind.none,
      token: token,
      field: field,
      partial: value,
      separator: separator,
    );
  }

  return SuggestionRequest(
    kind: switch (field) {
      _ when field.isFlag => SuggestionKind.flags,
      _ when field.isName => SuggestionKind.names,
      _ when field.isAge => SuggestionKind.ages,
      _ => SuggestionKind.comparators,
    },
    token: token,
    field: field,
    partial: value,
    separator: separator,
  );
}

/// One thing that can be offered.
class Suggestion {
  const Suggestion({
    required this.insert,
    required this.label,
    this.detail,
    this.continues = false,
  });

  /// The text this puts in place of the token.
  final String insert;

  final String label;

  /// A second line: what a field means, how many tracks a tag has.
  final String? detail;

  /// True when accepting it leaves the caret in the same word, because more is
  /// expected -- picking `artist:` means a name comes next.
  final bool continues;
}

/// The fields, with a word about each.
///
/// Described rather than just listed: a query language is only usable if the
/// thing offering it also says what the options mean.
List<({QueryField field, String detail})> get fieldSuggestions => [
  (field: QueryField.artist, detail: tr('Anyone credited on the track')),
  (field: QueryField.album, detail: tr('The release it is on')),
  (field: QueryField.title, detail: tr('The track\'s own title')),
  (field: QueryField.tag, detail: tr('A tag, including inherited ones')),
  (
    field: QueryField.copyright,
    detail: tr('The franchise it belongs to, by any route'),
  ),
  (field: QueryField.character, detail: tr('A fictional character credited on it')),
  (field: QueryField.voiced, detail: tr('Sung as a character they play')),
  (field: QueryField.releaseYear, detail: tr('Year, or a range')),
  (field: QueryField.rating, detail: tr('Stars, 1 to 5')),
  (field: QueryField.playCount, detail: tr('How many times played')),
  (field: QueryField.added, detail: tr('How long ago it was added')),
  (field: QueryField.played, detail: tr('How long ago it was played')),
  (field: QueryField.flag, detail: tr('A flag, like Favourite or Single')),
];

/// The keywords offered alongside fields -- worth discovering the same way a
/// field is, since neither reads from the library like a value suggestion
/// does.
List<({String keyword, String detail, bool continues})> get keywordSuggestions => [
  (
    keyword: 'not:',
    detail: tr('Excludes what follows, the same as a leading -'),
    continues: true,
  ),
  (keyword: 'OR', detail: tr('Matches this or the next clause'), continues: false),
];

/// The spans offered for an age field.
List<({String value, String label})> get ageSuggestions => [
  (value: '<7d', label: tr('in the last week')),
  (value: '<30d', label: tr('in the last month')),
  (value: '<3m', label: tr('in the last 3 months')),
  (value: '<1y', label: tr('in the last year')),
  (value: '>1y', label: tr('over a year ago')),
];

/// The comparators offered for a number field.
List<({String value, String label})> get comparatorSuggestions => [
  (value: '>=', label: tr('at least')),
  (value: '<=', label: tr('at most')),
  (value: '>', label: tr('more than')),
  (value: '<', label: tr('less than')),
];

/// The flags offered for `is:`, with a word about each.
List<({QueryFlag flag, String detail})> get flagSuggestions => [
  (flag: QueryFlag.favourite, detail: tr('Favourited')),
  (flag: QueryFlag.rated, detail: tr('Has a rating')),
  (flag: QueryFlag.verified, detail: tr('Verified')),
  (flag: QueryFlag.variousArtists, detail: tr('On a various-artists release')),
  (flag: QueryFlag.lossless, detail: tr('Has a lossless file')),
  (flag: QueryFlag.missing, detail: tr('Missing its file')),
  (flag: QueryFlag.single, detail: tr('No album, or alone on its album')),
  (flag: QueryFlag.ep, detail: tr('An EP')),
  (flag: QueryFlag.live, detail: tr('A live release')),
  (flag: QueryFlag.compilation, detail: tr('A compilation')),
  (flag: QueryFlag.soundtrack, detail: tr('A soundtrack')),
  (flag: QueryFlag.demo, detail: tr('A demo')),
  (flag: QueryFlag.mixtape, detail: tr('A mixtape')),
];

/// The field and keyword suggestions matching what has been typed.
List<Suggestion> suggestFields(String partial) {
  final typed = partial.toLowerCase();
  return [
    for (final entry in fieldSuggestions)
      if (entry.field.keyword.startsWith(typed))
        Suggestion(
          insert: '${entry.field.keyword}:',
          label: '${entry.field.keyword}:',
          detail: entry.detail,
          // A field alone matches nothing; the value is the point.
          continues: true,
        ),
    for (final entry in keywordSuggestions)
      if (entry.keyword.toLowerCase().startsWith(typed))
        Suggestion(
          insert: entry.keyword,
          label: entry.keyword,
          detail: entry.detail,
          continues: entry.continues,
        ),
  ];
}

/// Replaces [token] in [text] with [insert], and says where the caret goes.
///
/// A space is added after a completed suggestion so the next word can be typed
/// straight away, and withheld after one that expects more in the same word.
({String text, int caret}) applySuggestion(
  String text,
  QueryToken token,
  Suggestion suggestion,
) {
  final prefix = token.negationPrefix;
  final replacement =
      '$prefix${suggestion.insert}${suggestion.continues ? '' : ' '}';
  final next = text.replaceRange(token.start, token.end, replacement);
  return (text: next, caret: token.start + replacement.length);
}

/// Wraps a value in quotes when it needs them.
///
/// A name with a space in it is one value, and without quotes the parser would
/// read the rest of it as separate search words -- `artist:Earth, Wind` would
/// look for artists called "Earth," and then anything matching "Wind".
String quoteIfNeeded(String value) =>
    value.contains(' ') ? '"$value"' : value;
