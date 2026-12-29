import 'package:path/path.dart' as p;

import '../db/database.dart';
import '../transfer/library_exporter.dart';
import '../transfer/transfer_bundle.dart';
import 'song_file.dart';

/// Reads what this device has, to compare with another one or to send from.
class SnapshotReader {
  const SnapshotReader({required this.db, required this.exporter});

  final MarmeladeDatabase db;
  final LibraryExporter exporter;

  Future<LibrarySnapshot> read(TransferOrigin origin) async {
    final bundle = await exporter.buildBundle(origin: origin, includeHome: false);
    final rows = await db.customSelect(
      // The file the song plays from comes first, where one was picked.
      'SELECT mf.*, lf.path AS folder_path FROM media_files mf '
      'JOIN library_folders lf ON lf.id = mf.folder_id '
      'JOIN tracks t ON t.id = mf.track_id '
      "WHERE mf.status = 'present' "
      'ORDER BY mf.track_id, mf.id = t.preferred_file_id DESC, mf.lossless DESC, mf.id',
      readsFrom: {db.mediaFiles, db.libraryFolders, db.tracks},
    ).get();

    final files = <int, SongFile>{};
    for (final row in rows) {
      final relative = row.read<String>('relative_path').replaceAll('\\', '/');
      files.putIfAbsent(
        row.read<int>('track_id'),
        () => SongFile(
          relativePath: relative,
          sizeBytes: row.read<int>('size_bytes'),
          quickKey: row.readNullable<String>('quick_key'),
          contentKey: row.readNullable<String>('content_key'),
          codec: row.readNullable<String>('codec'),
          bitrate: row.readNullable<int>('bitrate'),
          sampleRate: row.readNullable<int>('sample_rate'),
          channels: row.readNullable<int>('channels'),
          bitDepth: row.readNullable<int>('bit_depth'),
          lossless: row.read<bool>('lossless'),
          durationMs: row.readNullable<int>('duration_ms'),
          replayGainDb: row.readNullable<double>('replay_gain_db'),
          replayGainPeak: row.readNullable<double>('replay_gain_peak'),
          localPath: p.joinAll([row.read<String>('folder_path'), ...relative.split('/')]),
        ),
      );
    }
    return LibrarySnapshot(bundle: bundle, files: files);
  }
}
