import 'dart:io';

import 'package:drift/drift.dart' show UpdateKind, Variable;
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';
import '../db/database.dart';
import 'song_file.dart';

/// Deletes the files at these paths, asking whoever has to be asked. What it
/// could not delete is simply still there.
typedef FileDeleter = Future<void> Function(List<String> paths);

/// How taking songs off this device went.
typedef SongsRemoved = ({int songs, int kept, int bytes});

/// Makes room on this device: the files go, and the songs stay in the library
/// as being on another one.
class SongRemover {
  const SongRemover({required this.db, required this.delete});

  final MarmeladeDatabase db;
  final FileDeleter delete;

  /// Whether nothing is lost with a file that has this sound, when the other
  /// device keeps [theirs].
  static bool isCoveredBy(
    SongFile theirs, {
    required String? quickKey,
    required bool lossless,
    required int? bitrate,
  }) {
    if (quickKey != null && quickKey == theirs.quickKey) return true;
    if (theirs.lossless) return true;
    return !lossless && bitrate != null && (theirs.bitrate ?? 0) >= bitrate;
  }

  /// Takes the songs in [elsewhere] off this device. For each it holds the file
  /// the other device has just been seen to have.
  Future<SongsRemoved> remove(Map<int, SongFile> elsewhere) async {
    final files = <int, List<({int id, int folder, String path, int bytes})>>{};
    final lesser = <int>{};
    for (final ids in _slices(elsewhere.keys.toList(), 500)) {
      final rows = await db.customSelect(
        'SELECT mf.*, lf.path AS folder_path FROM media_files mf '
        'JOIN library_folders lf ON lf.id = mf.folder_id '
        "WHERE mf.status = 'present' AND mf.track_id IN (${ids.join(',')})",
      ).get();
      for (final row in rows) {
        final track = row.read<int>('track_id');
        // A song can be here twice. Each of them has to be covered.
        if (!isCoveredBy(
          elsewhere[track]!,
          quickKey: row.readNullable<String>('quick_key'),
          lossless: row.read<bool>('lossless'),
          bitrate: row.readNullable<int>('bitrate'),
        )) {
          lesser.add(track);
        }
        files.putIfAbsent(track, () => []).add((
          id: row.read<int>('id'),
          folder: row.read<int>('folder_id'),
          path: p.joinAll([row.read<String>('folder_path'), ...row.read<String>('relative_path').split(RegExp(r'[/\\]'))]),
          bytes: row.read<int>('size_bytes'),
        ));
      }
    }
    lesser.forEach(files.remove);
    final all = [for (final list in files.values) ...list];

    // Said before it is done: when the app stops halfway, the next scan finds
    // the files that are left and takes them back. The other way round they
    // would be missing.
    await _mark([for (final file in all) file.id], 'away');
    try {
      await delete([for (final file in all) file.path]);
    } catch (error, stack) {
      AppLog.instance.warn('songs could not be deleted', tag: 'nearby', error: error, stack: stack);
    }
    final left = {
      for (final file in all)
        if (await File(file.path).exists()) file.id,
    };
    await _mark([...left], 'present');
    for (final folder in {for (final file in all) file.folder}) {
      await countFiles(db, folder);
    }

    final gone = [
      for (final list in files.values)
        if (!list.any((file) => left.contains(file.id))) list,
    ];
    AppLog.instance.info('songs taken off this device', tag: 'nearby', fields: {
      'songs': gone.length,
      'left': left.length,
      'lesser': lesser.length,
    });
    return (
      songs: gone.length,
      kept: elsewhere.length - gone.length,
      bytes: gone.expand((list) => list).fold(0, (sum, file) => sum + file.bytes),
    );
  }

  Future<void> _mark(List<int> ids, String status) async {
    for (final slice in _slices(ids, 500)) {
      await db.customUpdate(
        'UPDATE media_files SET status = ?1 WHERE id IN (${slice.join(',')})',
        variables: [Variable(status)],
        updates: {db.mediaFiles},
        updateKind: UpdateKind.update,
      );
    }
  }

  static Iterable<List<int>> _slices(List<int> ids, int size) sync* {
    for (var i = 0; i < ids.length; i += size) {
      yield ids.sublist(i, i + size > ids.length ? ids.length : i + size);
    }
  }
}

/// Sets the number of files Settings shows for a folder, which otherwise only a
/// scan does.
Future<void> countFiles(MarmeladeDatabase db, int folderId) => db.customUpdate(
      'UPDATE library_folders SET tracked_file_count = '
      "(SELECT COUNT(*) FROM media_files WHERE folder_id = ?1 AND status = 'present') WHERE id = ?1",
      variables: [Variable(folderId)],
      updates: {db.libraryFolders},
    );
