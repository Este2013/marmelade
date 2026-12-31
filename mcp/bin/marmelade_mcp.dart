import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:marmelade_control/marmelade_control.dart';
import 'package:marmelade_mcp/marmelade_mcp.dart';

const _usage = '''
marmelade_mcp -- lets MCP clients use a running marmelade.

Started by an MCP client (Claude Desktop, Claude Code, Codex...), which talks
to it over stdin/stdout. Settings > Connections in marmelade has the snippet
for each client.

Options:
  --instance <release|debug>  Which marmelade to talk to (default: release).
  --data-dir <path>           marmelade's data folder, if not the usual one.
  --version                   Which marmelade this was made for.
  --help                      This text.
''';

Future<void> main(List<String> args) async {
  var instance = DiscoveryInfo.release;
  String? dataDir;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--instance' when i + 1 < args.length:
        instance = args[++i];
      case '--data-dir' when i + 1 < args.length:
        dataDir = args[++i];
      // Asked by marmelade itself, to tell whether the adapter fits it.
      case '--version':
        stdout.writeln('marmelade_mcp $builtForVersion');
        return;
      case '--help' || '-h':
        stderr.write(_usage);
        return;
      default:
        stderr.writeln('Unknown argument: ${args[i]}\n\n$_usage');
        exitCode = 64;
        return;
    }
  }

  final ApiClient api;
  try {
    api = ApiClient(dataFolder: dataDir ?? defaultDataFolder(), instance: instance);
  } on ApiFailure catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
    return;
  }
  final server = McpServer(
    api,
    notify: (message) => stdout.writeln(jsonEncode(message)),
  );

  // stdout carries protocol messages and nothing else; anything for a human
  // goes to stderr, which MCP clients keep as the server's log.
  stderr.writeln('marmelade_mcp $serverVersion: ${api.discoveryPath}');

  // Answered in order: a client may pipeline, and a reply overtaking an
  // earlier one is legal but needlessly confusing to read in a log.
  var pending = Future<void>.value();
  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    pending = pending.then((_) async {
      final reply = await server.handleLine(line);
      if (reply != null) stdout.writeln(reply);
    });
  }
  await pending;
  await stdout.flush();
}
