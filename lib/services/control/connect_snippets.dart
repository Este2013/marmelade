import 'dart:convert';
import 'dart:io';

import 'package:marmelade_control/marmelade_control.dart';
import 'package:path/path.dart' as p;

/// The MCP clients the settings page has a ready-made snippet for.
enum McpClient {
  claudeDesktop('Claude Desktop'),
  claudeCode('Claude Code'),
  codex('Codex / ChatGPT desktop');

  const McpClient(this.label);

  final String label;
}

/// The MCP adapter's file name, shipped beside marmelade.exe.
const mcpAdapterFileName = 'marmelade_mcp.exe';

/// Where this build's adapter would be: beside the running executable.
String defaultMcpAdapterPath() =>
    p.join(p.dirname(Platform.resolvedExecutable), mcpAdapterFileName);

/// The server name the snippets register: what the client calls the tools'
/// source.
const mcpServerName = 'marmelade';

/// One client's snippet and where it goes.
typedef ConnectSnippet = ({String text, String where, String language});

/// Builds the snippet for [client], pointing at the adapter at [adapterPath]
/// and, for a debug build, at the debug instance's discovery file.
///
/// [claudeExecutable] is the Claude Code to name in its command when `claude`
/// is not on PATH -- the copy bundled with Claude Desktop, say. Null means
/// plain `claude`.
ConnectSnippet connectSnippet(
  McpClient client, {
  required String adapterPath,
  required String instance,
  String? claudeExecutable,
}) {
  final args = instance == DiscoveryInfo.release
      ? const <String>[]
      : ['--instance', instance];
  switch (client) {
    case McpClient.claudeDesktop:
      final text = const JsonEncoder.withIndent('  ').convert({
        'mcpServers': {
          mcpServerName: {
            'command': adapterPath,
            if (args.isNotEmpty) 'args': args,
          },
        },
      });
      return (
        text: text,
        language: 'json',
        where: 'Quit Claude Desktop completely first (its tray icon > Quit): '
            'while it runs it keeps its own copy of this file and writes it '
            'back, dropping what was added. Then merge this into '
            'claude_desktop_config.json (keep any servers already there), save, '
            'and start Claude Desktop again. Add to Claude Desktop does all of '
            'that but the quitting.',
      );
    case McpClient.claudeCode:
      String quote(String path) => path.contains(' ') ? '"$path"' : path;
      // PowerShell needs the call operator to run a quoted path.
      final claude =
          claudeExecutable == null ? 'claude' : '& "$claudeExecutable"';
      return (
        text: '$claude mcp add $mcpServerName --scope user -- '
            '${quote(adapterPath)}${args.isEmpty ? '' : ' ${args.join(' ')}'}',
        language: 'shell',
        where: 'Run does this for you; or run it once in PowerShell. '
            '--scope user makes marmelade available in every project. Start a '
            'new Claude Code session afterwards.',
      );
    case McpClient.codex:
      // A TOML literal string: single quotes keep the backslashes of a
      // Windows path as they are.
      final lines = [
        '[mcp_servers.$mcpServerName]',
        "command = '$adapterPath'",
        if (args.isNotEmpty)
          'args = [${args.map((a) => '"$a"').join(', ')}]',
      ];
      return (
        text: lines.join('\n'),
        language: 'toml',
        where: 'Add this to config.toml in your .codex folder (shared by the '
            'Codex CLI and ChatGPT desktop\'s Codex) -- Open config.toml opens '
            'it -- then restart Codex or ChatGPT.',
      );
  }
}
