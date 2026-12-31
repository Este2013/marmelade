@TestOn('windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/services/updates/windows_update_installer.dart';
import 'package:marmelade/services/updates/windows_update_script.dart';
import 'package:path/path.dart' as p;

/// The updater script itself, run by the real PowerShell on folders made up for
/// the test.
///
/// The app is stood in for by a copy of a small Windows program: `where.exe`
/// ends at once with an error, like a version that cannot start. For one that
/// does start, the `ok-` file it would write is there beforehand.
void main() {
  late Directory root;
  late Directory install;
  late Directory payload;
  late Directory state;
  late File database;
  late File snapshot;

  final system32 = p.join(Platform.environment['SystemRoot']!, 'System32');

  setUp(() async {
    // A space and an accent, because people's folders have them.
    root = await Directory.systemTemp.createTemp('mm upd é');
    install = await Directory(p.join(root.path, 'My apps')).create();
    payload = await Directory(p.join(root.path, 'payload')).create();
    state = await Directory(p.join(root.path, 'state')).create();
    database = File(p.join(root.path, 'marmelade.db'));
    snapshot = File(p.join(root.path, 'before.db'));

    for (final (folder, version) in [(install, 'old'), (payload, 'new')]) {
      await File(p.join(system32, 'where.exe'))
          .copy(p.join(folder.path, 'marmelade.exe'));
      await Directory(p.join(folder.path, 'data')).create();
      await File(p.join(folder.path, 'data', 'app.so')).writeAsString(version);
      await File(p.join(folder.path, 'plugin.dll')).writeAsString(version);
    }
    await File(p.join(payload.path, 'added.dll')).writeAsString('new');
    // Something of the person's, in the folder they unpacked the app into.
    await File(p.join(install.path, 'holiday.txt')).writeAsString('mine');

    await database.writeAsString('changed by the new version');
    await snapshot.writeAsString('library');
  });

  tearDown(() async {
    // Windows holds on to a program for a moment after it has run.
    for (var attempt = 1; ; attempt++) {
      try {
        await root.delete(recursive: true);
        return;
      } on FileSystemException {
        if (attempt == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });

  // Long enough for a busy computer to start a program; ending sooner ends the
  // wait.
  Future<int> run({int exitTimeout = 30, int health = 60, String? uninstallKey}) async {
    final script = await File(p.join(state.path, 'apply.ps1'))
        .writeAsString(applyUpdateScript);
    final result = await Process.run(
      'powershell.exe',
      [
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-File', script.path,
        ...WindowsUpdateInstaller.applyArguments(
          // No process has this one: they are multiples of four.
          appPid: 999999,
          install: install.path,
          payload: payload.path,
          version: '1.1.0',
          state: state.path,
          database: database.path,
          snapshot: snapshot.path,
        ),
        // Never the real one, of whoever runs the tests.
        '-UninstallKey', uninstallKey ?? r'HKCU:\Software\marmelade_test_none',
        '-ExitTimeoutSeconds', '$exitTimeout',
        '-HealthTimeoutSeconds', '$health',
      ],
      workingDirectory: state.path,
    );
    expect('${result.stderr}', isEmpty);
    return result.exitCode;
  }

  Future<String> installed(String name) =>
      File(p.joinAll([install.path, ...name.split('/')])).readAsString();

  Future<void> expectOldVersion() async {
    expect(await installed('data/app.so'), 'old');
    expect(await installed('plugin.dll'), 'old');
    expect(await File(p.join(install.path, 'added.dll')).exists(), isFalse);
    expect(await installed('holiday.txt'), 'mine');
  }

  test('a version that starts replaces the old one, and nothing else', () async {
    await File(p.join(state.path, 'ok-1.1.0')).writeAsString('');
    expect(await run(), 0);

    expect(await installed('data/app.so'), 'new');
    expect(await installed('plugin.dll'), 'new');
    expect(await installed('added.dll'), 'new');
    expect(await installed('holiday.txt'), 'mine');
    expect(await database.readAsString(), 'changed by the new version');
    expect(await Directory(p.join(install.path, '.marmelade_update')).exists(), isFalse);
    expect(await UpdateAftermath.takeFailure(state), isNull);
  });

  group('the version Windows shows for an installed copy', () {
    const key = r'HKCU\Software\marmelade_test';

    Future<String> shownAfterUpdating({required String installedIn}) async {
      addTearDown(() => Process.run('reg.exe', ['delete', key, '/f']));
      for (final (name, value) in [('InstallLocation', installedIn), ('DisplayVersion', '1.0.0')]) {
        final added = await Process.run('reg.exe', ['add', key, '/v', name, '/d', value, '/f']);
        expect(added.exitCode, 0);
      }
      await File(p.join(state.path, 'ok-1.1.0')).writeAsString('');
      expect(await run(uninstallKey: key.replaceFirst('HKCU', 'HKCU:')), 0);
      final shown = await Process.run('reg.exe', ['query', key, '/v', 'DisplayVersion']);
      return '${shown.stdout}'.trim().split(' ').last;
    }

    // The installer writes the folder with a backslash at the end.
    test('follows its update', () async {
      expect(await shownAfterUpdating(installedIn: '${install.path}/'.replaceAll('/', r'\')), '1.1.0');
    });

    test('is left alone by an update of another copy', () async {
      expect(await shownAfterUpdating(installedIn: r'C:\elsewhere'), '1.0.0');
    });
  });

  test('a version that does not start is undone, and the library with it', () async {
    expect(await run(), 6);

    await expectOldVersion();
    expect(await database.readAsString(), 'library');
    expect(await File('${database.path}.from-1.1.0').readAsString(),
        'changed by the new version');
    expect(await UpdateAftermath.takeFailure(state), contains('put back'));
    expect(await UpdateAftermath.takeFailure(state), isNull, reason: 'said once');
  });

  test('a file that cannot be replaced undoes the ones before it', () async {
    // Sorted after everything else, so the others have been swapped by then.
    await File(p.join(install.path, 'zzz.dll')).writeAsString('old');
    await File(p.join(payload.path, 'zzz.dll')).writeAsString('new');
    final holder = await _hold(p.join(install.path, 'zzz.dll'));
    addTearDown(holder.kill);

    expect(await run(), 4);
    holder.kill();
    await holder.exitCode;

    await expectOldVersion();
    expect(await installed('zzz.dll'), 'old');
    expect(await database.readAsString(), 'changed by the new version',
        reason: 'the new version never ran, so the library is not touched');
  });

  test('an app that does not close is left alone', () async {
    final holder = await _hold(p.join(install.path, 'marmelade.exe'));
    addTearDown(holder.kill);

    expect(await run(exitTimeout: 1), 2);
    holder.kill();
    await holder.exitCode;

    await expectOldVersion();
    expect(await UpdateAftermath.takeFailure(state), contains('did not close'));
  });

  test('the copy of the library is whole, and knows its format', () async {
    final db = MarmeladeDatabase.memory();
    addTearDown(db.close);
    await SettingsRepository(db).set('a', 'b');
    final copy = p.join(root.path, 'copy.db');
    await db.copyTo(copy);

    final opened = await MarmeladeDatabase.open(copy);
    final version = await opened.customSelect('PRAGMA user_version').getSingle();
    final value = await SettingsRepository(opened).get('a', '');
    await opened.close();
    expect(version.data.values.single, db.schemaVersion);
    expect(value, 'b');
  });

  test('cleaning up keeps a download that is still to be installed', () async {
    for (final name in ['1.0.0', '1.1.0', '1.2.0']) {
      await Directory(p.join(state.path, name)).create();
    }
    await File(p.join(state.path, 'ok-1.1.0')).writeAsString('');
    await Directory(p.join(install.path, '.marmelade_update')).create();

    await UpdateAftermath.cleanUp(state,
        current: '1.1.0', installFolder: install.path);

    expect([await for (final e in state.list()) p.basename(e.path)], ['1.2.0']);
    expect(await Directory(p.join(install.path, '.marmelade_update')).exists(), isFalse);
    expect(await installed('holiday.txt'), 'mine');
  });
}

/// Another program with [path] open, sharing it with nobody.
Future<Process> _hold(String path) async {
  final process = await Process.start('powershell.exe', [
    '-NoProfile', '-Command',
    "\$f = [IO.File]::Open('${path.replaceAll("'", "''")}', 'Open', 'Read', 'None'); "
        "Write-Output 'held'; Start-Sleep 60",
  ]);
  await process.stdout.transform(utf8.decoder).firstWhere((s) => s.contains('held'));
  return process;
}
