import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:marmelade_control/marmelade_control.dart';

/// A call that did not produce an answer, with what to tell the model.
class ApiFailure implements Exception {
  const ApiFailure(this.message, {this.code});

  /// Written for the model to relay or act on, not for a log.
  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Where marmelade keeps its data on Windows: the folder `path_provider`
/// hands the app, `%APPDATA%\<CompanyName>\<ProductName>`.
String defaultDataFolder() {
  final appData = Platform.environment['APPDATA'];
  if (appData == null || appData.isEmpty) {
    throw const ApiFailure('Cannot find %APPDATA%, so cannot find marmelade.');
  }
  return '$appData${Platform.pathSeparator}dev.este2013'
      '${Platform.pathSeparator}marmelade';
}

/// Talks to the running app. Reads the discovery file on every call, so a
/// restarted app (new port) or a regenerated token is picked up without
/// restarting the MCP client.
class ApiClient {
  ApiClient({
    required this.dataFolder,
    required this.instance,
    this.clientName = 'MCP client',
    this.timeout = const Duration(seconds: 20),
  });

  final String dataFolder;

  /// `release` or `debug`.
  final String instance;

  /// Sent in [clientHeader], so the app can list who is connected. Set from
  /// the MCP client's own `clientInfo` once it has said hello.
  String clientName;
  final Duration timeout;

  String get discoveryPath => [
        dataFolder,
        DiscoveryInfo.folder,
        DiscoveryInfo.fileName(instance),
      ].join(Platform.pathSeparator);

  static const notRunning =
      "marmelade isn't running, or its control API is switched off. Ask the "
      'user to start marmelade and turn on Settings > Connections > "Let apps '
      'control marmelade", then try again.';

  Future<DiscoveryInfo> _discover() async {
    final file = File(discoveryPath);
    if (!await file.exists()) throw const ApiFailure(notRunning, code: 'not_running');
    try {
      return DiscoveryInfo.fromJson(
          jsonDecode(await file.readAsString()) as Map<String, Object?>);
    } catch (_) {
      // Caught mid-rewrite, or left damaged by a crash. Either way there is
      // nothing to connect to with it.
      throw const ApiFailure(notRunning, code: 'not_running');
    }
  }

  Future<Object?> get(String path, [Map<String, String>? query]) =>
      _send('GET', path, query: query);

  Future<Object?> post(String path, [Map<String, Object?>? body]) =>
      _send('POST', path, body: body ?? const {});

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    final info = await _discover();
    final uri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: info.port,
      path: '$apiPrefix$path',
      queryParameters: query == null || query.isEmpty ? null : query,
    );
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await http.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${info.token}');
      request.headers.set(clientHeader, '$clientName via marmelade-mcp');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(timeout);
      final text = await response.transform(utf8.decoder).join().timeout(timeout);
      final Object? json = text.isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 200 && response.statusCode < 300) return json;

      final error = ErrorDto.tryParse(json);
      if (response.statusCode == 401) {
        throw const ApiFailure(
            'marmelade refused the token. It may have just been regenerated; '
            'try once more.',
            code: ErrorCodes.unauthorized);
      }
      // A change refused for its operations says which, and why, per
      // operation: the model can fix exactly those.
      final problems = [
        for (final p in (error?.details['ops'] as List?) ?? const [])
          if (p is Map) 'ops[${p['index']}] ${p['op']}: ${p['message']}',
      ];
      throw ApiFailure(
          [error?.message ?? 'marmelade answered ${response.statusCode}.', ...problems].join('\n'),
          code: error?.code);
    } on SocketException {
      throw const ApiFailure(notRunning, code: 'not_running');
    } on TimeoutException {
      throw const ApiFailure(
          'marmelade did not answer in time. It may be busy (a library scan, '
          'or a very large page); try again in a moment.',
          code: 'timeout');
    } on HttpException {
      throw const ApiFailure(notRunning, code: 'not_running');
    } finally {
      http.close(force: true);
    }
  }
}
