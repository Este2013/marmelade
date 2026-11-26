import 'api_version.dart';

/// Where a running app says how to reach it.
///
/// One file per instance, under the app's data folder:
/// `<data>/control/<instance>.json`. A debug and a release build share that
/// data folder, so the instance name -- [DiscoveryInfo.release] or
/// [DiscoveryInfo.debug] -- is what keeps them from overwriting each other.
///
/// The file exists only while the server is listening: written when it
/// starts, deleted when it stops. A file left behind by a crash is told apart
/// by its [DiscoveryInfo.pid] no longer running, or by the port refusing.
final class DiscoveryInfo {
  const DiscoveryInfo({
    required this.port,
    required this.token,
    required this.pid,
    required this.instance,
    required this.appVersion,
    required this.startedAt,
    this.apiVersion = 1,
    this.apiRevision = 0,
  });

  static const release = 'release';
  static const debug = 'debug';

  /// The folder under the data folder that holds these files.
  static const folder = 'control';

  /// The file name for [instance].
  static String fileName(String instance) => '$instance.json';

  final int port;
  final String token;
  final int pid;
  final String instance;
  final String appVersion;
  final DateTime startedAt;
  final int apiVersion;
  final int apiRevision;

  /// The base URL. Always the literal loopback address: the server refuses
  /// any other Host, `localhost` included.
  Uri get baseUri => Uri.parse('http://127.0.0.1:$port$apiPrefix');

  Map<String, Object?> toJson() => {
        'port': port,
        'token': token,
        'pid': pid,
        'instance': instance,
        'appVersion': appVersion,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'api': {'version': apiVersion, 'revision': apiRevision},
      };

  static DiscoveryInfo fromJson(Map<String, Object?> json) {
    final api = json['api'];
    return DiscoveryInfo(
      port: json['port'] as int,
      token: json['token'] as String,
      pid: json['pid'] as int? ?? 0,
      instance: json['instance'] as String? ?? release,
      appVersion: json['appVersion'] as String? ?? '',
      startedAt: DateTime.tryParse(json['startedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      apiVersion: api is Map ? api['version'] as int? ?? 1 : 1,
      apiRevision: api is Map ? api['revision'] as int? ?? 0 : 0,
    );
  }
}
