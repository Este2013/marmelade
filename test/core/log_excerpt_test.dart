import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/core/logging/log_excerpt.dart';

void main() {
  group('withoutPrivateDetails', () {
    test('takes out paths, whatever is in them, and keeps the file type', () {
      for (final (line, expected) in [
        (r'scan  {folder=C:\Users\sam\Music, trigger=manual}', 'scan  {folder=<path>, trigger=manual}'),
        ("Cannot open file, path = '/storage/7983-09F3/My Music/It's, a song.mp3' (OS Error)",
            "Cannot open file, path = '<path>.mp3' (OS Error)"),
        ('file:///data/user/0/dev.este2013.marmelade/files/logs', 'file://<path>'),
        (r'reading \\nas\music\A B.flac', 'reading <path>.flac'),
        ('{path=/storage/emulated/0/Music/a.ogg}', '{path=<path>.ogg}'),
      ]) {
        expect(withoutPrivateDetails(line), expected);
      }
    });

    test('takes out titles and names, and keeps numbers', () {
      expect(
        withoutPrivateDetails(
          'playing  {trackId=12, title=Love, Actually, track=7, ms=30}',
        ),
        'playing  {trackId=12, title=<removed>, track=7, ms=30}',
      );
      expect(withoutPrivateDetails('playing  {title=10000, ms=30}'), 'playing  {title=<removed>, ms=30}');
      expect(
        withoutPrivateDetails('hello Sam-PC, mail sam@example.com', names: ['sam-pc', 'x', null]),
        'hello <name>, mail <email>',
      );
    });

    test('leaves addresses on the web and stack frames alone', () {
      const text = 'at kr.o(r8-map-id) https://example.com/data/x\n'
          '#0 main (package:marmelade/main.dart:12:3)';
      expect(withoutPrivateDetails(text), text);
    });
  });

  group('logExcerpt', () {
    const ok = '12-29 01:41:59.135  INFO   fine';
    const bad = '12-29 01:42:00.000  ERROR  broke';
    const stack = '    #0 somewhere';

    test('puts what went wrong first, with its stack', () {
      expect(
        logExcerpt(current: [ok, bad, stack, ok], tail: 1),
        'Problems:\n$bad\n$stack\nLast lines:\n$ok',
      );
    });

    test('brings the errors of the session before', () {
      expect(
        logExcerpt(current: [ok], previous: [ok, bad, stack]),
        'Errors in the session before:\n$bad\n$stack\nLast lines:\n$ok',
      );
    });

    test('is empty without a log', () => expect(logExcerpt(current: const []), ''));
  });
}
