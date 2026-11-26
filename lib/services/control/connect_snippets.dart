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
ConnectSnippet connectSnippet(
  McpClient client, {
  required String adapterPath,
  required String instance,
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
        where: 'In Claude Desktop: Settings > Developer > Edit Config, which '
            'opens claude_desktop_config.json. Merge this into it (keep any '
            'servers already there), save, and restart Claude Desktop.',
      );
    case McpClient.claudeCode:
      final quoted = adapterPath.contains(' ') ? '"$adapterPath"' : adapterPath;
      return (
        text: 'claude mcp add $mcpServerName --scope user -- '
            '$quoted${args.isEmpty ? '' : ' ${args.join(' ')}'}',
        language: 'shell',
        where: 'Run this once in a terminal. --scope user makes marmelade '
            'available in every project.',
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
        where: 'Add this to %USERPROFILE%\\.codex\\config.toml (shared by the '
            'Codex CLI and ChatGPT desktop\'s Codex), then restart it.',
      );
  }
}
