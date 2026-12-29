/// What of a log goes into a public bug report.
///
/// GitHub issues on this project can be read by anybody, and a log names files,
/// folders and sometimes songs. So what is offered for a report is an excerpt
/// with those taken out, which the person then reads and can still change.
library;

/// The start of a record: `12-29 01:41:59.135  INFO   ...`. A line without one
/// belongs to the record above it, an error or a stack.
final _recordStart = RegExp(r'^\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  ');

/// Where a path starts, up to where it ends. Paths hold spaces, commas and
/// apostrophes, so the end is the next field, the end of the fields, a closing
/// quote, or the end of the line -- rather too much than too little.
final _path = RegExp(
  r'''(?:(?<![A-Za-z])[A-Za-z]:[\\/]|\\\\|(?<![\w.])/(?:storage|data|sdcard|mnt|home|Users|Volumes|tmp|var|media)/)'''
  r'''.*?(?=, \w+[=:]|\}$|['"](?![\p{L}\p{N}])|$)''',
  unicode: true,
  multiLine: true,
);

final _extension = RegExp(r'\.[A-Za-z0-9]{2,5}$');

final _email = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+');

/// Fields that hold what is in the library, or a name somebody gave something.
final _privateField = RegExp(
  r'(?<=[{ ])(title|name|names|album|artist|artists|track|playlist|query|first|'
  r'picked|suggested|stored|machine|label|match)=(.*?)(?=, \w+=|\}$)',
  multiLine: true,
);

final _titleField = RegExp(r'^(title|names?|query)$');

/// [text] without paths, e-mail addresses, titles, and the names of the person
/// and their computer.
String withoutPrivateDetails(String text, {Iterable<String?> names = const []}) {
  var result = text
      .replaceAllMapped(
        _path,
        (match) => '<path>${_extension.stringMatch(match[0]!) ?? ''}',
      )
      .replaceAll(_email, '<email>')
      .replaceAllMapped(
        _privateField,
        // A number is an id or a count, and says nothing about anybody. Except
        // as a title: there are songs called 10000.
        (match) => num.tryParse(match[2]!) != null && !_titleField.hasMatch(match[1]!)
            ? match[0]!
            : '${match[1]}=<removed>',
      );
  for (final name in names) {
    // Two letters would turn up inside ordinary words.
    if (name == null || name.length < 3) continue;
    result = result.replaceAll(
      RegExp(RegExp.escape(name), caseSensitive: false),
      '<name>',
    );
  }
  return result;
}

/// The part of a log worth reading: what went wrong, then how it ended.
///
/// [previous] is the session before this one. Its errors come along, because
/// somebody reporting a crash has started the app again to do so.
String logExcerpt({
  required List<String> current,
  List<String> previous = const [],
  int problems = 12,
  int tail = 40,
}) {
  final now = _records(current);
  final before = _records(previous).where(_isError).toList();
  final wrong = now.where(_isProblem).toList();

  return [
    if (wrong.isNotEmpty) ...['Problems:', ..._last(wrong, problems)],
    if (before.isNotEmpty) ...['Errors in the session before:', ..._last(before, 4)],
    if (now.isNotEmpty) ...['Last lines:', ..._last(now, tail)],
  ].join('\n');
}

List<String> _records(List<String> lines) {
  final records = <String>[];
  for (final line in lines) {
    if (records.isEmpty || _recordStart.hasMatch(line)) {
      records.add(line);
    } else {
      records.last = '${records.last}\n$line';
    }
  }
  return records;
}

bool _isError(String record) => record.startsWith('ERROR', 20);

bool _isProblem(String record) => _isError(record) || record.startsWith('WARN', 20);

Iterable<T> _last<T>(List<T> items, int count) =>
    items.skip(items.length > count ? items.length - count : 0);
