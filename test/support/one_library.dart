import 'dart:io';

import 'package:marmelade/core/os/one_at_a_time.dart';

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
  if (claimed) await stdin.drain<void>();
  exit(0);
}
