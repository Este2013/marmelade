import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Two copies of the app on one library, each a real process.
void main() {
  late Directory folder;
  late String program;
  late String vm;
  final started = <_Copy>[];

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('marmelade_one_');
    final sdk = p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', 'cache', 'dart-sdk', 'bin');
    final exe = Platform.isWindows ? '.exe' : '';
    vm = p.join(sdk, 'dartaotruntime$exe');
    // Compiled the way a release is. That leaves out what it finds unused,
    // which once was the very thing that held the lock.
    program = p.join(folder.path, 'one_library.aot');
    final made = await Process.run(p.join(sdk, 'dart$exe'), [
      'compile', 'aot-snapshot', '--packages=${p.join('.dart_tool', 'package_config.json')}',
      '-o', program, p.join('test', 'support', 'one_library.dart'),
    ]);
    expect(made.exitCode, 0, reason: '${made.stdout}${made.stderr}');
  });

  tearDown(() async {
    for (final copy in started) {
      copy.process.kill();
      await copy.process.exitCode;
    }
    started.clear();
  });

  tearDownAll(() async {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // Windows can still hold a file for a moment.
    }
  });

  Future<_Copy> start(String library, {bool window = false, int patience = 20000}) async {
    final copy = _Copy(await Process.start(
      vm,
      [program, p.join(folder.path, library), window ? 'window' : 'none', '$patience'],
    ));
    started.add(copy);
    return copy;
  }

  test('a second start brings up the open window and ends', () async {
    final first = await start('a');
    await first.says('settled');

    final second = await start('a', window: true);
    await second.says('brought up ${first.process.pid}');
    await second.says('not opened');
    expect(await second.process.exitCode, 0);
  });

  test('one that is closing is waited for', () async {
    final first = await start('b');
    await first.says('open');

    final second = await start('b');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(second.said, isEmpty);

    await first.process.stdin.close();
    await second.says('open');
    expect(second.said.first, startsWith('note: waited'));
  });

  test('a crash leaves nothing behind', () async {
    final first = await start('c');
    await first.says('open');
    first.process.kill(ProcessSignal.sigkill);
    await first.process.exitCode;

    await (await start('c', window: true)).says('open');
  });

  test('another library has nothing to do with it', () async {
    await (await start('d')).says('open');
    await (await start('e', window: true)).says('open');
  });

  test('one that never closes does not keep the app from starting', () async {
    final first = await start('f');
    await first.says('open');

    final second = await start('f', patience: 300);
    await second.says('open');
    expect(second.said.first, contains('${first.process.pid}) did not close'));
  });
}

class _Copy {
  _Copy(this.process) {
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      said.add(line);
      _more.add(null);
    });
  }

  final Process process;
  final said = <String>[];
  final _more = StreamController<void>.broadcast();

  Future<void> says(String line) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!said.contains(line)) {
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) fail('never said "$line", only $said');
      await _more.stream.first.timeout(left, onTimeout: () {});
    }
  }
}
