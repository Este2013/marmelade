import '../../domain/duplicates.dart';
import '../db/database.dart';
import 'edit_repository.dart';
import 'settings_repository.dart';
import 'snapshot_repository.dart';

/// Songs that are in the library more than once, and folding them into one.
class DuplicatesRepository {
  DuplicatesRepository({required this.db, required this.edits, required this.snapshots})
      : _settings = SettingsRepository(db);

  final MarmeladeDatabase db;
  final EditRepository edits;
  final SnapshotRepository snapshots;
  final SettingsRepository _settings;

  Future<List<DuplicateGroup>> find() async {
    // Both lists in one go: asked for song by song, a large library would take
    // as many queries as it has songs.
    final artists = <int, List<String>>{};
    for (final row in await db.customSelect('''
      SELECT tc.track_id AS id, a.name AS name
        FROM track_credits tc JOIN artists a ON a.id = tc.artist_id
       WHERE tc.role = 'mainArtist'
       ORDER BY tc.track_id, tc.sort_order, tc.id
    ''').get()) {
      artists.putIfAbsent(row.read<int>('id'), () => []).add(row.read<String>('name'));
    }
    final files = <int, List<({String path, bool lossless, String? codec, int? bitrate})>>{};
    for (final row in await db.customSelect('''
      SELECT mf.track_id AS id, lf.path || '/' || mf.relative_path AS path,
             mf.lossless AS lossless, mf.codec AS codec, mf.bitrate AS bitrate
        FROM media_files mf JOIN library_folders lf ON lf.id = mf.folder_id
       WHERE mf.track_id IS NOT NULL AND mf.status = 'present'
       ORDER BY mf.lossless DESC, COALESCE(mf.bitrate, 0) DESC
    ''').get()) {
      files.putIfAbsent(row.read<int>('id'), () => []).add((
        path: row.read<String>('path'),
        lossless: row.read<bool>('lossless'),
        codec: row.readNullable<String>('codec'),
        bitrate: row.readNullable<int>('bitrate'),
      ));
    }
    final songs = [
      for (final row in await db.customSelect('''
        SELECT t.id AS id, t.title AS title, t.album_id AS album_id,
               alb.title AS album_title, t.disc_no AS disc_no,
               t.track_no AS track_no,
               COALESCE(t.release_year, alb.release_year) AS year,
               COALESCE(t.duration_ms, 0) AS duration_ms,
               im.stored_path AS image_path
          FROM tracks t
          LEFT JOIN albums alb ON alb.id = t.album_id
          LEFT JOIN v_track_artwork vt ON vt.track_id = t.id
          LEFT JOIN images im ON im.id = vt.image_id
         ORDER BY t.id
      ''').get())
        // One with no file left to play is the missing files' business.
        if (files[row.read<int>('id')] case final own?)
          DuplicateCandidate(
            id: row.read<int>('id'),
            title: row.read<String>('title'),
            artists: artists[row.read<int>('id')] ?? const [],
            albumId: row.readNullable<int>('album_id'),
            albumTitle: row.readNullable<String>('album_title'),
            discNo: row.readNullable<int>('disc_no'),
            trackNo: row.readNullable<int>('track_no'),
            year: row.readNullable<int>('year'),
            durationMs: row.read<int>('duration_ms'),
            lossless: own.first.lossless,
            codec: own.first.codec,
            bitrate: own.first.bitrate,
            imagePath: row.readNullable<String>('image_path'),
            files: [for (final file in own) file.path],
          ),
    ];
    return findDuplicates(songs, apart: {...await _apart(), ...await _versions()});
  }

  /// Puts the songs together, and returns what undoes it. Null when one of
  /// them has gone in the meantime.
  Future<Snapshot?> merge({required int keep, required Iterable<int> others}) async {
    final before = await snapshots.capture(SnapshotKind.tracks, [keep, ...others]);
    return await edits.mergeTracks(intoId: keep, fromIds: others) ? before : null;
  }

  Future<void> undo(Snapshot before) => snapshots.restore(before);

  /// Remembers that these are different songs.
  Future<void> tellApart(Iterable<int> ids) async {
    final all = ids.toList();
    await _settings.set(SettingKeys.notDuplicates, [
      ...{
        ...await _apart(),
        for (final a in all)
          for (final b in all)
            if (a < b) duplicatePair(a, b),
      },
    ]);
  }

  Future<Set<String>> _apart() async => {
        for (final pair in await _settings.get<List<dynamic>>(SettingKeys.notDuplicates, const []))
          '$pair',
      };

  /// Songs somebody already filed as versions of one another.
  Future<Set<String>> _versions() async => {
        for (final row in await db.customSelect('''
          SELECT a.track_id AS a, b.track_id AS b
            FROM version_group_tracks a
            JOIN version_group_tracks b
              ON b.group_id = a.group_id AND b.track_id > a.track_id
        ''').get())
          duplicatePair(row.read<int>('a'), row.read<int>('b')),
      };
}
