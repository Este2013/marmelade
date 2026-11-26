import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/control/client_setup.dart';
import 'package:marmelade/services/control/connect_snippets.dart';
import 'package:marmelade_control/marmelade_control.dart';
import 'package:path/path.dart' as p;

/// Connecting clients for the person, in a fake home folder: nothing here
/// touches the real Claude or Codex configuration.
void main() {
  late Directory home;
  late Map<String, String> env;
  const adapter = r'C:\Program Files\marmelade\marmelade_mcp.exe';

  setUp(() async {
    home = await Directory.systemTemp.createTemp('marmelade-setup-');
    env = {
      'USERPROFILE': home.path,
      'APPDATA': p.join(home.path, 'AppData', 'Roaming'),
      'LOCALAPPDATA': p.join(home.path, 'AppData', 'Local'),
      'PATH': '',
    };
  });

  tearDown(() => home.delete(recursive: true));

  File touch(String path) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('');

  group('Claude Code', () {
    test('found on PATH first, else installed, else inside Claude Desktop',
        () async {
      final setup = ClientSetup(environment: env);
      expect(await setup.findClaudeCode(), isNull);

      // The copy Claude Desktop bundles: newest of the versions wins.
      final older = touch(p.join(env['APPDATA']!, 'Claude', 'claude-code', '2.1.0', 'a', 'claude.exe'));
      older.setLastModifiedSync(DateTime(2026, 1, 1));
      final newer = touch(p.join(env['APPDATA']!, 'Claude', 'claude-code', '2.1.330', 'b', 'claude.exe'));
      expect(await setup.findClaudeCode(), newer.path);

      final npm = touch(p.join(env['APPDATA']!, 'npm', 'claude.cmd'));
      expect(await setup.findClaudeCode(), npm.path);

      final native = touch(p.join(home.path, '.local', 'bin', 'claude.exe'));
      expect(await setup.findClaudeCode(), native.path);

      final bin = Directory(p.join(home.path, 'bin'))..createSync();
      final onPath = touch(p.join(bin.path, 'claude.exe'));
      final withPath = ClientSetup(environment: {...env, 'PATH': '${bin.path};C:\\nowhere'});
      expect(withPath.claudeOnPath(), onPath.path);
      expect(await withPath.findClaudeCode(), onPath.path);
    });

    test('not installed anywhere says so instead of failing to start', () async {
      final outcome = await ClientSetup(environment: env)
          .addToClaudeCode(adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(outcome.ok, isFalse);
      expect(outcome.problem, SetupProblem.notFound);
      expect(outcome.message, contains('not found'));
    });

    test('runs mcp add with the adapter, and replaces when asked', () async {
      final claude = touch(p.join(home.path, '.local', 'bin', 'claude.exe'));
      final runs = <List<String>>[];
      var exists = true;
      final setup = ClientSetup(
        environment: env,
        run: (exe, args) async {
          expect(exe, claude.path);
          runs.add(args);
          if (args[1] == 'remove') {
            exists = false;
            return ProcessResult(0, 0, 'Removed MCP server marmelade', '');
          }
          return exists
              ? ProcessResult(0, 1, '', 'MCP server marmelade already exists in user config')
              : ProcessResult(0, 0, 'Added stdio MCP server marmelade', '');
        },
      );

      final first = await setup.addToClaudeCode(adapterPath: adapter, instance: DiscoveryInfo.debug);
      expect(first.problem, SetupProblem.alreadyExists);
      expect(first.output, contains('already exists'));
      expect(runs.single, [
        'mcp', 'add', 'marmelade', '--scope', 'user', '--', //
        adapter, '--instance', 'debug',
      ]);

      final second = await setup.addToClaudeCode(
          adapterPath: adapter, instance: DiscoveryInfo.debug, replace: true);
      expect(second.ok, isTrue);
      expect(runs[1], ['mcp', 'remove', 'marmelade', '--scope', 'user']);
      expect(runs[2].take(3), ['mcp', 'add', 'marmelade']);
      expect(second.output, contains('Added'));
    });

    test('any other failure shows what Claude Code said', () async {
      touch(p.join(home.path, '.local', 'bin', 'claude.exe'));
      final outcome = await ClientSetup(
        environment: env,
        run: (_, _) async => ProcessResult(0, 2, '', 'error: something specific'),
      ).addToClaudeCode(adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(outcome.problem, SetupProblem.failed);
      expect(outcome.message, contains('exit code 2'));
      expect(outcome.output, 'error: something specific');
    });
  });

  group('Claude Desktop', () {
    String config() => p.join(env['APPDATA']!, 'Claude', 'claude_desktop_config.json');

    test('refuses while it runs, because it would write its copy back', () async {
      File(config())
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"preferences": {}}');
      final outcome = await ClientSetup(environment: env, claudeDesktopRunning: () async => true)
          .addToClaudeDesktop(adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(outcome.problem, SetupProblem.clientRunning);
      expect(File(config()).readAsStringSync(), '{"preferences": {}}');
    });

    test('merges into what is there, keeps a backup, keeps other servers', () async {
      const before = {
        'globalShortcut': 'Ctrl+Space',
        'preferences': {'theme': 'dark'},
        'mcpServers': {
          'other': {'command': 'other.exe'},
        },
      };
      File(config())
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(before));

      final outcome = await ClientSetup(environment: env, claudeDesktopRunning: () async => false)
          .addToClaudeDesktop(adapterPath: adapter, instance: DiscoveryInfo.debug);
      expect(outcome.ok, isTrue, reason: outcome.message);

      final after = jsonDecode(File(config()).readAsStringSync()) as Map;
      expect(after['globalShortcut'], 'Ctrl+Space');
      expect(after['preferences'], {'theme': 'dark'});
      expect(after['mcpServers'], {
        'other': {'command': 'other.exe'},
        'marmelade': {
          'command': adapter,
          'args': ['--instance', 'debug'],
        },
      });
      expect(jsonDecode(File('${config()}.marmelade-backup').readAsStringSync()), before);
    });

    test('a broken config is left alone', () async {
      File(config())
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{ not json');
      final outcome = await ClientSetup(environment: env, claudeDesktopRunning: () async => false)
          .addToClaudeDesktop(adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(outcome.problem, SetupProblem.failed);
      expect(File(config()).readAsStringSync(), '{ not json');
    });

    test('no config yet: one is made with just marmelade in it', () async {
      final outcome = await ClientSetup(environment: env, claudeDesktopRunning: () async => false)
          .addToClaudeDesktop(adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(outcome.ok, isTrue);
      expect(jsonDecode(File(config()).readAsStringSync()), {
        'mcpServers': {
          'marmelade': {'command': adapter},
        },
      });
    });
  });

  test('opening a config that does not exist yet makes an empty one', () async {
    final setup = ClientSetup(environment: env);
    final codex = await setup.configFileFor(McpClient.codex);
    expect(codex!.path, p.join(home.path, '.codex', 'config.toml'));
    expect(codex.readAsStringSync(), '');

    final desktop = await setup.configFileFor(McpClient.claudeDesktop);
    expect(jsonDecode(desktop!.readAsStringSync()), {});

    // An existing one is left exactly as it is.
    codex.writeAsStringSync('[mcp_servers.other]\n');
    await setup.configFileFor(McpClient.codex);
    expect(codex.readAsStringSync(), '[mcp_servers.other]\n');

    expect(await setup.configFileFor(McpClient.claudeCode), isNull);
  });

  test('the Claude Code snippet names the found executable when PATH would not', () {
    const bundled = r'C:\Users\x\AppData\Roaming\Claude\claude-code\2.1.330\abc\claude.exe';
    final snippet = connectSnippet(McpClient.claudeCode,
        adapterPath: adapter, instance: DiscoveryInfo.release, claudeExecutable: bundled);
    expect(snippet.text, '& "$bundled" mcp add marmelade --scope user -- "$adapter"');
  });
}
