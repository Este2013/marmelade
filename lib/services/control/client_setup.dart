import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:marmelade_control/marmelade_control.dart';
import 'package:path/path.dart' as p;

import 'connect_snippets.dart';

/// Why a setup step did not do what was asked.
enum SetupProblem {
  /// The client's program could not be found on this computer.
  notFound,

  /// The client already has a server called marmelade.
  alreadyExists,

  /// The client is running, and would undo the change.
  clientRunning,

  /// Something else; the message and output say what.
  failed,
}

/// What a setup step did, in words for the settings page.
class SetupOutcome {
  const SetupOutcome.done(this.message, {this.output})
      : ok = true,
        problem = null;

  const SetupOutcome.problem(SetupProblem this.problem, this.message,
      {this.output})
      : ok = false;

  final bool ok;
  final SetupProblem? problem;
  final String message;

  /// What the client's own tool printed, when one was run.
  final String? output;
}

typedef RunProcess = Future<ProcessResult> Function(
    String executable, List<String> arguments);

/// Connects MCP clients to the adapter for the person, rather than leaving
/// them to paste snippets: runs Claude Code's own `mcp add`, merges the entry
/// into Claude Desktop's config, opens Codex's config.
///
/// Every outside thing it touches -- the environment, running a program,
/// asking whether Claude Desktop is open -- is passed in, so a test can drive
/// all of it in a temporary folder.
class ClientSetup {
  ClientSetup({
    Map<String, String>? environment,
    RunProcess? run,
    Future<bool> Function()? claudeDesktopRunning,
  })  : _env = environment ?? Platform.environment,
        _run = run ?? _runForReal,
        _desktopRunning = claudeDesktopRunning ?? _isClaudeDesktopRunning;

  final Map<String, String> _env;
  final RunProcess _run;
  final Future<bool> Function() _desktopRunning;

  static Future<ProcessResult> _runForReal(String exe, List<String> args) =>
      Process.run(exe, args,
              // A .cmd shim (npm's) only runs through the shell.
              runInShell: exe.toLowerCase().endsWith('.cmd'),
              stdoutEncoding: utf8,
              stderrEncoding: utf8)
          .timeout(const Duration(seconds: 60));

  /// Claude Desktop's windows, not Claude Code: the CLI is also claude.exe,
  /// and the copy Claude Desktop bundles lives under a `claude-code` folder.
  static Future<bool> _isClaudeDesktopRunning() async {
    try {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r"@(Get-Process -Name claude -ErrorAction SilentlyContinue | "
            r"Where-Object { $_.Path -and $_.Path -notlike '*\claude-code\*' }).Count",
      ]).timeout(const Duration(seconds: 10));
      return (int.tryParse('${result.stdout}'.trim()) ?? 0) > 0;
    } catch (_) {
      // Unknown is treated as not running: the page still says to quit it.
      return false;
    }
  }

  List<String> _adapterArgs(String instance) =>
      instance == DiscoveryInfo.release ? const [] : ['--instance', instance];

  // ------------------------------------------------------------ Claude Code

  /// The Claude Code to run, or null. Looked for where each installer puts
  /// it: on PATH, the native installer's folder, npm's, and last the copy
  /// Claude Desktop carries for its Code tab (versioned, newest wins).
  Future<String?> findClaudeCode() async {
    final onPath = claudeOnPath();
    if (onPath != null) return onPath;
    final home = _env['USERPROFILE'];
    final appData = _env['APPDATA'];
    for (final candidate in [
      if (home != null) p.join(home, '.local', 'bin', 'claude.exe'),
      if (appData != null) p.join(appData, 'npm', 'claude.cmd'),
    ]) {
      if (await File(candidate).exists()) return candidate;
    }
    if (appData == null) return null;
    final bundled = Directory(p.join(appData, 'Claude', 'claude-code'));
    if (!await bundled.exists()) return null;
    File? newest;
    await for (final entity in bundled.list(recursive: true)) {
      if (entity is File &&
          p.basename(entity.path).toLowerCase() == 'claude.exe' &&
          (newest == null ||
              entity.lastModifiedSync().isAfter(newest.lastModifiedSync()))) {
        newest = entity;
      }
    }
    return newest?.path;
  }

  /// `claude` as a terminal would find it, or null.
  String? claudeOnPath() {
    final dirs = (_env['PATH'] ?? _env['Path'] ?? '').split(';');
    for (final dir in dirs) {
      if (dir.trim().isEmpty) continue;
      for (final name in const ['claude.exe', 'claude.cmd']) {
        final candidate = p.join(dir.trim(), name);
        if (File(candidate).existsSync()) return candidate;
      }
    }
    return null;
  }

  /// Runs `claude mcp add` for the person. With [replace], removes an
  /// existing marmelade entry first.
  Future<SetupOutcome> addToClaudeCode({
    required String adapterPath,
    required String instance,
    bool replace = false,
  }) async {
    final claude = await findClaudeCode();
    if (claude == null) {
      return const SetupOutcome.problem(
        SetupProblem.notFound,
        'Claude Code was not found on this computer: not on PATH, not where '
        'its installer or npm puts it, and not inside Claude Desktop. Install '
        'it, or run the command from a terminal where claude works.',
      );
    }
    final printed = StringBuffer();
    try {
      if (replace) {
        final removed = await _run(
            claude, ['mcp', 'remove', mcpServerName, '--scope', 'user']);
        printed.write(_printed(removed));
      }
      final added = await _run(claude, [
        'mcp', 'add', mcpServerName, '--scope', 'user', '--', //
        adapterPath, ..._adapterArgs(instance),
      ]);
      printed.write(_printed(added));
      final output = printed.toString().trim();
      if (added.exitCode == 0) {
        return SetupOutcome.done(
          'Added to Claude Code. Start a new Claude Code session to use it.',
          output: output,
        );
      }
      if (output.toLowerCase().contains('already exists')) {
        return SetupOutcome.problem(
          SetupProblem.alreadyExists,
          'Claude Code already has a server called $mcpServerName. Replace it '
          'with this one?',
          output: output,
        );
      }
      return SetupOutcome.problem(
        SetupProblem.failed,
        'Claude Code could not add it (exit code ${added.exitCode}). Its own '
        'words are below; running the command yourself in PowerShell shows the '
        'same thing and may say more.',
        output: output,
      );
    } on TimeoutException {
      return SetupOutcome.problem(SetupProblem.failed,
          'Claude Code did not finish within a minute.',
          output: printed.toString().trim());
    } on ProcessException catch (e) {
      return SetupOutcome.problem(
          SetupProblem.failed, 'Could not start $claude: ${e.message}');
    }
  }

  static String _printed(ProcessResult result) {
    final said = [result.stdout, result.stderr]
        .map((o) => '$o'.trim())
        .where((o) => o.isNotEmpty);
    return '${said.join('\n')}\n';
  }

  // --------------------------------------------------------- Claude Desktop

  /// Claude Desktop's config file. The Store build keeps it where the
  /// classic one does, except when only its virtualised copy exists.
  String? claudeDesktopConfigPath() {
    final appData = _env['APPDATA'];
    if (appData == null) return null;
    final roaming = p.join(appData, 'Claude', 'claude_desktop_config.json');
    if (File(roaming).existsSync()) return roaming;
    final local = _env['LOCALAPPDATA'];
    if (local != null) {
      final packages = Directory(p.join(local, 'Packages'));
      if (packages.existsSync()) {
        for (final package in packages.listSync().whereType<Directory>()) {
          if (!p.basename(package.path).startsWith('Claude_')) continue;
          final virtual = p.join(package.path, 'LocalCache', 'Roaming', 'Claude',
              'claude_desktop_config.json');
          if (File(virtual).existsSync()) return virtual;
        }
      }
    }
    return roaming;
  }

  /// Puts marmelade into Claude Desktop's config, keeping everything else in
  /// it, after a backup. Refuses while Claude Desktop runs: it would write its
  /// own copy back over the change, which is exactly what happens to a
  /// snippet pasted in while it is open.
  Future<SetupOutcome> addToClaudeDesktop({
    required String adapterPath,
    required String instance,
  }) async {
    final path = claudeDesktopConfigPath();
    if (path == null) {
      return const SetupOutcome.problem(
          SetupProblem.notFound, 'Cannot find %APPDATA%.');
    }
    if (await _desktopRunning()) {
      return const SetupOutcome.problem(
        SetupProblem.clientRunning,
        'Claude Desktop is running. Quit it completely -- right-click its icon '
        'in the taskbar\'s tray and choose Quit -- then press Add again. While '
        'it runs it writes its own copy of the file back, and the change would '
        'be lost.',
      );
    }
    final file = File(path);
    Map<String, Object?> config;
    try {
      final text = await file.exists() ? await file.readAsString() : '';
      final decoded = text.trim().isEmpty ? <String, Object?>{} : jsonDecode(text);
      if (decoded is! Map<String, Object?>) throw const FormatException();
      config = decoded;
    } on FormatException {
      return SetupOutcome.problem(
        SetupProblem.failed,
        'Claude Desktop\'s config is not valid JSON, so it was left alone: $path',
      );
    }
    final servers = config['mcpServers'];
    config['mcpServers'] = {
      if (servers is Map) ...servers,
      mcpServerName: {
        'command': adapterPath,
        if (_adapterArgs(instance).isNotEmpty) 'args': _adapterArgs(instance),
      },
    };
    try {
      await file.parent.create(recursive: true);
      if (await file.exists()) await file.copy('$path.marmelade-backup');
      final temp = File('$path.marmelade-tmp');
      await temp.writeAsString(
          const JsonEncoder.withIndent('  ').convert(config),
          flush: true);
      await temp.rename(path);
    } on FileSystemException catch (e) {
      return SetupOutcome.problem(
          SetupProblem.failed, 'Could not write $path: ${e.message}');
    }
    return SetupOutcome.done(
      'Added to Claude Desktop. Start it again; marmelade\'s tools are in the '
      'chat box\'s tools menu. (The previous file is kept beside it as '
      '${p.basename(path)}.marmelade-backup.)',
    );
  }

  // ------------------------------------------------------------------ Codex

  /// Codex's config: shared by the Codex CLI and ChatGPT desktop's Codex.
  String? codexConfigPath() {
    final home = _env['CODEX_HOME'] ?? _env['USERPROFILE'];
    if (home == null) return null;
    return _env['CODEX_HOME'] != null
        ? p.join(home, 'config.toml')
        : p.join(home, '.codex', 'config.toml');
  }

  /// The config file for [client], made empty if it does not exist yet so
  /// there is something to open and paste into. Null when there is nowhere
  /// to put one.
  Future<File?> configFileFor(McpClient client) async {
    final path = switch (client) {
      McpClient.claudeDesktop => claudeDesktopConfigPath(),
      McpClient.codex => codexConfigPath(),
      McpClient.claudeCode => null,
    };
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) {
      await file.parent.create(recursive: true);
      await file.writeAsString(client == McpClient.claudeDesktop ? '{}\n' : '');
    }
    return file;
  }
}
