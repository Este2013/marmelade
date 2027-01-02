import 'dart:io';

import 'package:marmelade/core/os/one_at_a_time.dart';

List<int> _filler = const [];

/// Claims the library in the folder given, as a start of the app does, and
/// says what came of it. Holds it until its input ends.
///
/// A program of its own, because a lock only keeps out other processes.
/// `window` as the second argument: whoever has the library shows a window.
Future<void> main(List<String> args) async {
  final claimed = await OneAtATime.claim(
    Directory(args[0]),
    bringUp: (pid) {
      if (args[1] != 'window') return false;
      stdout.writeln('brought up $pid');
      return true;
    },
    patience: Duration(milliseconds: int.parse(args[2])),
    pause: const Duration(milliseconds: 50),
    note: (note) => stdout.writeln('note: $note'),
  );
  stdout.writeln(claimed ? 'open' : 'not opened');
  if (claimed) {
    // Enough for everything that is no longer referred to to be cleared away,
    // as happens in the app sooner or later.
    for (var i = 0; i < 400; i++) {
      _filler = List.filled(100000, i);
      if (i % 20 == 0) await Future<void>.delayed(Duration.zero);
    }
    stdout.writeln(_filler.isEmpty ? '' : 'settled');
    await stdin.drain<void>();
  }
  exit(0);
}
