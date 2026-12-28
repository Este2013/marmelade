import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';
import '../../domain/version.dart';
import 'update_download.dart';
import 'update_installer.dart';
import 'windows_update_script.dart';

/// Replaces an unpacked Windows build with a newer one.
///
/// Everything up to [install] happens in [updates], so giving up at any point
/// leaves the installed app as it was. See `applyUpdateScript` for the rest.
class WindowsUpdateInstaller implements UpdateInstaller {
  WindowsUpdateInstaller({
    required this.updates,
    required this.backups,
    required this.databasePath,
    required this.copyLibrary,
    required this.closeApp,
    String? executable,
  }) : executable = executable ?? Platform.resolvedExecutable;

  final Directory updates;
  final Directory backups;
  final String databasePath;

  /// Writes a copy of the library to a path.
  final Future<void> Function(String path) copyLibrary;

  /// Closes the app the way its close button does, so the library is closed
  /// before the files are replaced.
  final Future<void> Function() closeApp;

  final String executable;

  Directory get _install => File(executable).parent;

  AppVersion? _version;
  Directory? _payload;

  /// What a build cannot run without.
  static const _required = [
    'marmelade.exe',
    'flutter_windows.dll',
    'data/app.so',
    'data/icudtl.dat',
    'data/flutter_assets/AssetManifest.bin',
  ];

  /// What a build keeps in its `data` folder, which is replaced whole.
  static const _dataContents = {'app.so', 'icudtl.dat', 'flutter_assets'};

  @override
  bool get closesApp => true;

  @override
  Future<String?> blocker(int downloadSize) async {
    if (executable.contains(r'\build\windows\')) {
      return 'This is a build from the source folder, which the next build '
          'would overwrite.';
    }

    final data = Directory(p.join(_install.path, 'data'));
    if (await data.exists()) {
      await for (final entry in data.list()) {
        if (!_dataContents.contains(p.basename(entry.path))) {
          return 'Marmelade’s “data” folder holds something that is not '
              'Marmelade’s (${p.basename(entry.path)}), and updating would '
              'replace that folder.';
        }
      }
    }

    final probe = File(p.join(_install.path, '.marmelade_write_test'));
    try {
      await probe.writeAsString('');
      await probe.delete();
    } on FileSystemException {
      return 'Marmelade is in a folder this account cannot change '
          '(${_install.path}).';
    }

    try {
      final script = await _writeScript('check.ps1', updateProbeScript);
      final result = await Process.run(
        _powershell,
        [..._scriptArguments(script.path), '-Exe', executable],
      );
      final answer = RegExp(r'copies=(\d+) free=(\d+)').firstMatch('${result.stdout}');
      if (answer == null) {
        return 'This computer does not allow the script that replaces '
            'Marmelade’s files.';
      }
      if (int.parse(answer.group(1)!) > 1) {
        return 'Marmelade is open more than once. Close the others first.';
      }
      // The download, unpacked, comes to about two and a half times its size,
      // and is there twice for a moment.
      if (int.parse(answer.group(2)!) < downloadSize * 6) {
        return 'There is not enough free space on the drive Marmelade is on.';
      }
    } on ProcessException {
      return 'This computer does not allow the script that replaces '
          'Marmelade’s files.';
    }
    return null;
  }

  @override
  Future<void> prepare(File package, AppVersion version) async {
    final payload = Directory(p.join(package.parent.path, 'unpacked'));
    if (await payload.exists()) await payload.delete(recursive: true);
    await payload.create(recursive: true);

    // Windows has come with this tar since 2018, and it reads zip files. It
    // refuses entries that would land outside the folder it unpacks into.
    final unpacked = await Process.run(
      p.join(_system32, 'tar.exe'),
      ['-xf', package.path, '-C', payload.path],
    );
    if (unpacked.exitCode != 0) {
      throw UpdateException(
          'The update could not be unpacked. ${unpacked.stderr}'.trim());
    }

    for (final name in _required) {
      final file = File(p.joinAll([payload.path, ...name.split('/')]));
      if (!await file.exists() || await file.length() == 0) {
        throw UpdateException('The update is incomplete: $name is missing.');
      }
    }

    // Proves the new build starts on this computer while the old one is still
    // in place: a missing runtime or an antivirus shows up here.
    final trial = await Process.start(
      p.join(payload.path, 'marmelade.exe'),
      const ['--self-test'],
      workingDirectory: payload.path,
    );
    final said = Future.wait([
      trial.stdout.transform(systemEncoding.decoder).join(),
      trial.stderr.transform(systemEncoding.decoder).join(),
    ]);
    final code = await trial.exitCode.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        trial.kill();
        return -1;
      },
    );
    if (code != 0) {
      AppLog.instance.error(
        'the new version failed its self-test',
        tag: 'updates',
        fields: {'version': '$version', 'code': code, 'output': await said},
      );
      throw UpdateException(
          'Version $version does not start on this computer, so it was not '
          'installed.');
    }

    _payload = payload;
    _version = version;
  }

  @override
  Future<InstallOutcome> install() async {
    final snapshot = await _backUpLibrary();
    final log = File(p.join(updates.path, 'update.log'));
    if (await log.exists()) await log.delete();
    for (final stale in ['failed.json', 'ok-$_version']) {
      final file = File(p.join(updates.path, stale));
      if (await file.exists()) await file.delete();
    }

    final script = await _writeScript('apply.ps1', applyUpdateScript);
    // Not detached: PowerShell needs the console a detached process does not
    // get, and dies without a word. This one outlives the app all the same.
    //
    // Its folder is [updates] because a child otherwise starts in the app's
    // own, and a folder somebody is in cannot be renamed.
    await Process.start(
      _powershell,
      [
        ..._scriptArguments(script.path),
        ...applyArguments(
          appPid: pid,
          install: _install.path,
          payload: _payload!.path,
          version: '$_version',
          state: updates.path,
          database: databasePath,
          snapshot: snapshot.path,
        ),
      ],
      workingDirectory: updates.path,
    );

    // It writes to its log before it does anything else. Closing without that
    // proof could end with no app and no update.
    for (var i = 0; i < 100; i++) {
      if (await log.exists()) {
        AppLog.instance.info(
          'handing over to the updater',
          tag: 'updates',
          fields: {'version': '$_version', 'install': _install.path},
        );
        await closeApp();
        return InstallOutcome.handedOver;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const UpdateException(
        'The updater did not start, so nothing was changed.');
  }

  /// Copies the library, keeping this copy and the one before it.
  Future<File> _backUpLibrary() async {
    await backups.create(recursive: true);
    final copy = File(p.join(backups.path, 'before-$_version.db'));
    if (await copy.exists()) await copy.delete();
    try {
      await copyLibrary(copy.path);
    } catch (error) {
      AppLog.instance.error('could not copy the library',
          tag: 'updates', error: error);
      throw const UpdateException(
          'Your library could not be backed up first, so nothing was changed.');
    }

    final all = [
      await for (final entry in backups.list())
        if (entry is File && p.basename(entry.path).startsWith('before-')) entry,
    ];
    final ages = {for (final file in all) file: await file.lastModified()};
    all.sort((a, b) => ages[b]!.compareTo(ages[a]!));
    for (final file in all.skip(2)) {
      await file.delete();
    }
    return copy;
  }

  Future<File> _writeScript(String name, String body) async {
    await updates.create(recursive: true);
    return File(p.join(updates.path, name)).writeAsString(body);
  }

  static String get _system32 =>
      p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32');

  static String get _powershell =>
      p.join(_system32, 'WindowsPowerShell', 'v1.0', 'powershell.exe');

  static List<String> _scriptArguments(String script) => [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script,
      ];

  @visibleForTesting
  static List<String> applyArguments({
    required int appPid,
    required String install,
    required String payload,
    required String version,
    required String state,
    required String database,
    required String snapshot,
  }) =>
      [
        '-OldPid', '$appPid',
        '-Install', install,
        '-Payload', payload,
        '-Version', version,
        '-State', state,
        '-Database', database,
        '-Snapshot', snapshot,
      ];
}

/// What an update left for the next start to read.
abstract final class UpdateAftermath {
  /// Tells the waiting updater that [version] works. Until it hears that, it
  /// is ready to put the previous version back.
  static Future<void> confirm(Directory updates, String version) =>
      File(p.join(updates.path, 'ok-$version')).writeAsString('');

  /// Why the last update was undone, once, or null.
  static Future<String?> takeFailure(Directory updates) async {
    final file = File(p.join(updates.path, 'failed.json'));
    if (!await file.exists()) return null;
    try {
      final report = jsonDecode(await file.readAsString());
      return report is Map ? report['reason'] as String? : null;
    } on FormatException {
      return 'The update did not finish.';
    } finally {
      await file.delete();
    }
  }

  /// Clears away what is no longer needed, and what the updater could not
  /// delete itself. A download newer than [current] stays: it was not
  /// installed yet, and need not be fetched twice.
  ///
  /// Not on the start that ends an update: the previous version is still
  /// needed until that one is known to work.
  static Future<void> cleanUp(
    Directory updates, {
    required String current,
    String? installFolder,
  }) async {
    final running = AppVersion.tryParse(current);
    bool needed(String name) {
      if (name == 'update.log' || name == 'failed.json') return true;
      final version = AppVersion.tryParse(name);
      return version != null && running != null && version > running;
    }

    final leftovers = [
      if (await updates.exists())
        await for (final entry in updates.list())
          if (!needed(p.basename(entry.path))) entry,
      if (installFolder != null)
        Directory(p.join(installFolder, '.marmelade_update')),
    ];
    for (final entry in leftovers) {
      try {
        if (await entry.exists()) await entry.delete(recursive: true);
      } on FileSystemException {
        // Still in use. The next start tries again.
      }
    }
  }
}
