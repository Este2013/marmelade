import 'dart:async';
import 'dart:convert';

import 'package:marmelade_control/marmelade_control.dart';

import 'api_client.dart';
import 'tools.dart';

/// The MCP protocol versions this server speaks. Everything it uses --
/// tools/list and tools/call with text content -- means the same in each.
const supportedProtocolVersions = [
  '2025-11-25',
  '2025-06-18',
  '2025-03-26',
  '2024-11-05',
];

const serverVersion = '1.0.0';

/// A minimal MCP server over JSON-RPC 2.0: initialize, ping, tools/list and
/// tools/call. Transport-free -- [handle] takes one decoded message and
/// returns the response, or null for a notification -- so the stdio loop in
/// bin/ is a few lines and the tests need no process.
class McpServer {
  McpServer(this.api, {List<Tool>? only}) : _tools = only ?? tools;

  final ApiClient api;
  final List<Tool> _tools;

  /// One line of input, as read from stdin. Returns the line to write back,
  /// or null when there is nothing to say.
  Future<String?> handleLine(String line) async {
    if (line.trim().isEmpty) return null;
    Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return jsonEncode(_error(null, -32700, 'Parse error'));
    }
    if (message is List) {
      // Batches were dropped from the protocol, but answering one costs
      // nothing.
      final replies = [
        for (final m in message)
          ?await handle(m),
      ];
      return replies.isEmpty ? null : jsonEncode(replies);
    }
    final reply = await handle(message);
    return reply == null ? null : jsonEncode(reply);
  }

  Future<Map<String, Object?>?> handle(Object? message) async {
    if (message is! Map || message['jsonrpc'] != '2.0') {
      return _error(null, -32600, 'Invalid request');
    }
    final id = message['id'];
    final method = message['method'];
    final params = message['params'] is Map
        ? Map<String, Object?>.from(message['params'] as Map)
        : const <String, Object?>{};
    // A notification: never answered, whatever it is.
    if (id == null) return null;
    if (method is! String) return _error(id, -32600, 'Invalid request');

    switch (method) {
      case 'initialize':
        return _result(id, _initialize(params));
      case 'ping':
        return _result(id, const {});
      case 'tools/list':
        final (available, catalogue) = await _available();
        return _result(id, {
          'tools': [for (final tool in available) tool.toJson(catalogue: catalogue)],
        });
      case 'tools/call':
        return _result(id, (await _call(params)).toJson());
      default:
        return _error(id, -32601, 'Method not found: $method');
    }
  }

  Map<String, Object?> _initialize(Map<String, Object?> params) {
    final asked = params['protocolVersion'];
    final client = params['clientInfo'];
    if (client is Map && client['name'] is String) {
      final version = client['version'];
      api.clientName =
          version is String ? '${client['name']}/$version' : '${client['name']}';
    }
    return {
      'protocolVersion': supportedProtocolVersions.contains(asked)
          ? asked
          : supportedProtocolVersions.first,
      'capabilities': {
        'tools': {'listChanged': false},
      },
      'serverInfo': {
        'name': 'marmelade',
        'title': 'marmelade music library',
        'version': serverVersion,
      },
      'instructions': serverInstructions,
    };
  }

  /// The tools the running app can serve. With the app not running, all of
  /// them: a client lists tools once at startup, and marmelade being closed
  /// right then should not hide them for the whole session.
  Future<(List<Tool>, List<OperationInfo>?)> _available() async {
    try {
      final info = InfoDto.fromJson(await api.get('/info') as Map<String, Object?>);
      final catalogue = info.capabilities.contains(Capabilities.edits)
          ? [
              for (final op in ((await api.get('/operations') as Map)['operations'] as List?) ?? const [])
                ?OperationInfo.tryParse(op),
            ]
          : const <OperationInfo>[];
      final names = {for (final op in catalogue) op.name};
      return (
        [
          for (final tool in _tools)
            if (info.capabilities.contains(tool.capability) && tool.requiredOps.every(names.contains)) tool,
        ],
        catalogue,
      );
    } catch (_) {
      return (_tools, null);
    }
  }

  Future<ToolResult> _call(Map<String, Object?> params) async {
    final name = params['name'];
    final tool = _tools.where((t) => t.name == name).firstOrNull;
    if (tool == null) {
      return ToolResult('There is no tool called ${jsonEncode(name)}.',
          isError: true);
    }
    final args = params['arguments'] is Map
        ? Map<String, Object?>.from(params['arguments'] as Map)
        : const <String, Object?>{};
    try {
      return await tool.run(api, args);
    } on ToolInputError catch (e) {
      return ToolResult(e.message, isError: true);
    } on ApiFailure catch (e) {
      return ToolResult(e.message, isError: true);
    } catch (e) {
      return ToolResult('The marmelade adapter failed: $e', isError: true);
    }
  }

  static Map<String, Object?> _result(Object? id, Object? result) =>
      {'jsonrpc': '2.0', 'id': id, 'result': result};

  static Map<String, Object?> _error(Object? id, int code, String message) => {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': message},
      };
}
