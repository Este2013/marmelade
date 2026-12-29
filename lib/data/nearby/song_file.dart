import '../transfer/transfer_bundle.dart';

/// The one file of a song that can be sent to another device: where it was in
/// its library folder, how big it is, and what is known about its sound, so the
/// device that receives it does not have to read the file to find out.
class SongFile {
  const SongFile({
    required this.relativePath,
    required this.sizeBytes,
    this.quickKey,
    this.contentKey,
    this.codec,
    this.bitrate,
    this.sampleRate,
    this.channels,
    this.bitDepth,
    this.lossless = false,
    this.durationMs,
    this.replayGainDb,
    this.replayGainPeak,
    this.localPath,
  });

  /// With forward slashes, whichever system it came from.
  final String relativePath;
  final int sizeBytes;
  final String? quickKey;
  final String? contentKey;
  final String? codec;
  final int? bitrate;
  final int? sampleRate;
  final int? channels;
  final int? bitDepth;
  final bool lossless;
  final int? durationMs;
  final double? replayGainDb;
  final double? replayGainPeak;

  /// Where it is on this device. Never sent.
  final String? localPath;

  String get fileName => relativePath.split('/').last;

  static SongFile? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final path = json['path'];
    final size = json['size'];
    if (path is! String || path.isEmpty || size is! int || size <= 0) return null;
    T? read<T>(String key) => json[key] is T ? json[key] as T : null;
    return SongFile(
      relativePath: path,
      sizeBytes: size,
      quickKey: read('quickKey'),
      contentKey: read('contentKey'),
      codec: read('codec'),
      bitrate: read('bitrate'),
      sampleRate: read('sampleRate'),
      channels: read('channels'),
      bitDepth: read('bitDepth'),
      lossless: json['lossless'] == true,
      durationMs: read('durationMs'),
      replayGainDb: read<num>('replayGainDb')?.toDouble(),
      replayGainPeak: read<num>('replayGainPeak')?.toDouble(),
    );
  }

  Map<String, Object?> toJson() => {
        'path': relativePath,
        'size': sizeBytes,
        'quickKey': ?quickKey,
        'contentKey': ?contentKey,
        'codec': ?codec,
        'bitrate': ?bitrate,
        'sampleRate': ?sampleRate,
        'channels': ?channels,
        'bitDepth': ?bitDepth,
        if (lossless) 'lossless': true,
        'durationMs': ?durationMs,
        'replayGainDb': ?replayGainDb,
        'replayGainPeak': ?replayGainPeak,
      };
}

/// What a device has: everything it knows, and which of its songs it has a file
/// of right now.
class LibrarySnapshot {
  const LibrarySnapshot({required this.bundle, required this.files});

  final TransferBundle bundle;

  /// By the bundle's track id. A song that is not in here is known, and cannot
  /// be played or sent.
  final Map<int, SongFile> files;

  factory LibrarySnapshot.fromJson(Map<String, Object?> json) {
    final bundle = json['bundle'];
    final files = json['files'];
    if (bundle is! Map<String, Object?>) throw const FormatException('no library');
    return LibrarySnapshot(
      bundle: TransferBundle.fromJson(bundle),
      files: {
        if (files is Map<String, Object?>)
          for (final MapEntry(:key, :value) in files.entries)
            if ((int.tryParse(key), SongFile.fromJson(value)) case (final id?, final file?)) id: file,
      },
    );
  }

  Map<String, Object?> toJson() => {
        'bundle': bundle.toJson(),
        'files': {for (final MapEntry(:key, :value) in files.entries) '$key': value.toJson()},
      };
}
