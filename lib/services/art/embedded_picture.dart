import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Variable;
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';
import '../../data/db/database.dart';
import '../../data/metadata/tag_reader.dart';
import '../../data/metadata/track_metadata.dart';

/// A picture found inside a music file, and which file it came from.
class FoundPicture {
  const FoundPicture({required this.bytes, required this.fileName});

  final Uint8List bytes;
  final String fileName;
}

/// None of the music files could be opened, so whether there is a picture in
/// them is not known.
class MusicFilesUnreadable implements Exception {
  const MusicFilesUnreadable();
}

/// Reads the cover stored inside an album's or a song's own music files.
///
/// For when the picture in use is not the one in the files -- a folder's
/// stray image taken for a cover, a picture set by hand and regretted -- and
/// the one in the files is the right one. A scan never replaces a picture
/// something already has, so this is the way back to it.
class EmbeddedPictureReader {
  EmbeddedPictureReader(this.db, {Future<List<EmbeddedPicture>> Function(String path)? read})
      : _read = read ?? _readInIsolate;

  final MarmeladeDatabase db;
  final Future<List<EmbeddedPicture>> Function(String path) _read;

  /// How many of an album's files are opened looking for one. Each is a full
  /// read of its tags, pictures and all, and an album whose first few files
  /// carry no cover is unlikely to have one in the eleventh.
  static const maxFilesTried = 6;

  /// The cover inside the first of [albumId]'s files that has one, in running
  /// order. Null when none of them does. Throws [MusicFilesUnreadable] when none
  /// can be read.
  Future<FoundPicture?> forAlbum(int albumId) => _firstIn(
        '''
        SELECT lf.path AS folder_path, mf.relative_path AS relative_path
        FROM tracks t
        JOIN media_files mf ON mf.track_id = t.id
        JOIN library_folders lf ON lf.id = mf.folder_id
        WHERE t.album_id = ?1 AND mf.status = 'present'
        ORDER BY COALESCE(t.disc_no, 1), COALESCE(t.track_no, 0), t.id, mf.id
        LIMIT $maxFilesTried
        ''',
        albumId,
      );

  /// The cover inside [trackId]'s own file -- the one it plays from first.
  Future<FoundPicture?> forTrack(int trackId) => _firstIn(
        '''
        SELECT lf.path AS folder_path, mf.relative_path AS relative_path
        FROM tracks t
        JOIN media_files mf ON mf.track_id = t.id
        JOIN library_folders lf ON lf.id = mf.folder_id
        WHERE t.id = ?1 AND mf.status = 'present'
        ORDER BY CASE WHEN t.preferred_file_id = mf.id THEN 0 ELSE 1 END, mf.id
        LIMIT $maxFilesTried
        ''',
        trackId,
      );

  Future<FoundPicture?> _firstIn(String sql, int id) async {
    final rows = await db.customSelect(sql, variables: [Variable(id)]).get();
    var read = 0;
    for (final row in rows) {
      final path = p.join(row.read<String>('folder_path'), row.read<String>('relative_path'));
      final List<EmbeddedPicture> pictures;
      try {
        pictures = await _read(path);
        read++;
      } catch (error) {
        AppLog.instance.warn('no picture read from a music file',
            tag: 'artwork', error: error, fields: {'path': path});
        continue;
      }
      if (pictures.isEmpty) continue;
      // A declared front cover over whatever happened to come first, as the
      // scan chooses.
      final picture = pictures.firstWhere(
        (pic) => pic.role == ImageRole.front,
        orElse: () => pictures.first,
      );
      return FoundPicture(bytes: picture.bytes, fileName: p.basename(path));
    }
    if (read == 0) throw const MusicFilesUnreadable();
    return null;
  }

  /// Off the UI isolate: a cover can be megabytes inside a file that has to
  /// be parsed whole to reach it.
  static Future<List<EmbeddedPicture>> _readInIsolate(String path) => Isolate.run(
        () => const TagReader().read(File(path), includePictures: true).pictures,
      );
}
