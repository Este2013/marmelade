import 'package:drift/drift.dart';

import '../../core/logging/app_log.dart';
import '../db/database.dart';
import 'settings_repository.dart';

/// What the library still lists but can no longer play.
///
/// A file goes missing for two very different reasons and the database cannot
/// tell them apart: a drive is unplugged, or the music was deleted. So a scan
/// marks the file missing and keeps the row -- ratings, tags and play counts
/// survive a disconnected drive, which is the common case and the one where
/// throwing anything away would be unforgivable.
///
/// The cost of that caution is a library quietly filling with songs that do
/// not play. This is the other half: say plainly how much of it there is, and
/// offer the two honest answers -- put it out of sight until the drive is
/// back, or accept that it is gone and remove it.
class MissingFilesRepository {
  MissingFilesRepository(this.db) : _settings = SettingsRepository(db);

  final MarmeladeDatabase db;
  final SettingsRepository _settings;

  /// A track counts as missing when it has files and none of them are here. One
  /// that was taken off this device is not: it is where it was left.
  /// [ignored] are left out: songs somebody has heard about and chosen to leave.
  static String _missingTracks([Set<int> ignored = const {}]) => '''
    SELECT t.id FROM tracks t
     WHERE EXISTS (SELECT 1 FROM media_files mf WHERE mf.track_id = t.id)
       AND NOT EXISTS (SELECT 1 FROM media_files mf
                        WHERE mf.track_id = t.id AND mf.status IN ('present', 'away'))
       ${_notIgnored('t.id', ignored)}
  ''';

  // Ids are integers read from our own table, so they are written into the
  // statement rather than bound: a library can have thousands of them, which is
  // more variables than SQLite allows in one statement.
  static String _notIgnored(String column, Set<int> ignored) =>
      ignored.isEmpty ? '' : 'AND $column NOT IN (${ignored.join(',')})';

  static String _summary(Set<int> ignored, int ignoredCount) => '''
    SELECT
      (SELECT COUNT(*) FROM (${_missingTracks(ignored)})) AS tracks,
      (SELECT COUNT(*) FROM media_files WHERE status = 'missing')
        AS files,
      (SELECT COUNT(*) FROM albums al
        WHERE EXISTS (SELECT 1 FROM tracks t WHERE t.album_id = al.id
                       ${_notIgnored('t.id', ignored)})
          AND NOT EXISTS (
            SELECT 1 FROM tracks t
             WHERE t.album_id = al.id
               AND EXISTS (SELECT 1 FROM media_files mf
                            WHERE mf.track_id = t.id
                              AND mf.status IN ('present', 'away')))) AS albums,
      $ignoredCount AS ignored
  ''';

  static MissingSummary _summaryOf(QueryRow row) => MissingSummary(
        tracks: row.read<int>('tracks'),
        albums: row.read<int>('albums'),
        files: row.read<int>('files'),
        ignored: row.read<int>('ignored'),
      );

  Set<ResultSetImplementation<dynamic, dynamic>> get _reads =>
      {db.tracks, db.mediaFiles, db.albums, db.settings};

  /// Watches how much is missing, so a warning can appear and disappear on its
  /// own as drives come and go.
  ///
  /// Only the outer query is what drift watches, and it is the same trick the
  /// empty albums use: the answer depends on the ignored list, which changes the
  /// statement, so it is re-asked each time rather than being one fixed stream.
  Stream<MissingSummary> watch() {
    return db
        .customSelect('SELECT COUNT(*) AS n FROM tracks', readsFrom: _reads)
        .watch()
        .asyncMap((_) => summary());
  }

  /// How much is missing right now, once -- for the check made when the app
  /// starts, which has no use for a stream that would keep a query open.
  Future<MissingSummary> summary() async {
    final ignored = await _ignoredStillMissing();
    return _summaryOf(
      await db
          .customSelect(_summary(ignored, ignored.length), readsFrom: _reads)
          .getSingle(),
    );
  }

  // ------------------------------------------------------------------ ignoring

  Future<Set<int>> _storedIgnored() async {
    final stored = await _settings.get<List<dynamic>>(
      SettingKeys.ignoredMissingTracks,
      const [],
    );
    return {
      for (final one in stored)
        if (one is int) one,
    };
  }

  Future<Set<int>> _allMissingIds() async => {
        for (final row in await db
            .customSelect(_missingTracks(), readsFrom: _reads)
            .get())
          row.read<int>('id'),
      };

  /// The ignored songs that are still missing -- one that has its file back is
  /// not being ignored any more, whatever is stored.
  Future<Set<int>> _ignoredStillMissing() async {
    final stored = await _storedIgnored();
    if (stored.isEmpty) return stored;
    return stored.intersection(await _allMissingIds());
  }

  /// Puts every song that is missing right now aside: the warning goes, the
  /// songs stay listed. Returns the ones newly put aside, for an Undo.
  ///
  /// Kept by id and only for as long as they stay missing. Anything that goes
  /// missing later is not covered -- the answer was about these.
  Future<List<int>> ignoreAll() async {
    final missing = await _allMissingIds();
    final already = await _ignoredStillMissing();
    await _write(already.union(missing));
    return (missing.difference(already)).toList()..sort();
  }

  /// Takes some songs back out of the ignored ones.
  Future<void> stopIgnoring(Iterable<int> trackIds) async {
    await _write((await _storedIgnored())..removeAll(trackIds));
  }

  /// Takes every song back out of the ignored ones.
  Future<void> stopIgnoringAll() => _write(const {});

  /// Forgets ignored songs that have their files back, or are gone, so one that
  /// goes missing again is a warning again.
  Future<void> pruneIgnored() async {
    final stored = await _storedIgnored();
    if (stored.isEmpty) return;
    final kept = stored.intersection(await _allMissingIds());
    if (kept.length != stored.length) await _write(kept);
  }

  Future<void> _write(Set<int> ids) => _settings.set<List<int>>(
        SettingKeys.ignoredMissingTracks,
        ids.toList()..sort(),
      );

  /// The tracks themselves, for a list worth looking at before deciding.
  ///
  /// Capped: the decision is the same whether it is eighty songs or eight
  /// thousand, and a dialog that tries to render eight thousand rows helps
  /// nobody.
  Future<List<MissingTrack>> list({int limit = 200}) async {
    final ignored = await _ignoredStillMissing();
    final rows = await db.customSelect(
      '''
      SELECT t.id AS id, t.title AS title, al.title AS album,
             (SELECT mf.relative_path FROM media_files mf
               WHERE mf.track_id = t.id ORDER BY mf.id LIMIT 1) AS path
        FROM tracks t
        LEFT JOIN albums al ON al.id = t.album_id
       WHERE t.id IN (${_missingTracks(ignored)})
       ORDER BY name_order(al.sort_title, al.title), name_order(t.sort_title, t.title), t.title
       LIMIT ?1
      ''',
      variables: [Variable(limit)],
      readsFrom: {db.tracks, db.albums, db.mediaFiles},
    ).get();

    return [
      for (final row in rows)
        MissingTrack(
          id: row.read<int>('id'),
          title: row.read<String>('title'),
          album: row.readNullable<String>('album'),
          path: row.readNullable<String>('path'),
        ),
    ];
  }

  /// Removes every track whose files are all gone, and the albums that empties.
  ///
  /// Deliberately not "delete anything marked missing": the unit is the
  /// track, because a song held as both FLAC and MP3 with one of the two
  /// still present has not gone anywhere.
  ///
  /// Artists are left alone even when nothing of theirs remains. An artist row
  /// carries links, aliases, a picture and tags that somebody chose by hand,
  /// none of which came from the files, and none of which is helped by being
  /// deleted along with them.
  Future<MissingRemoved> removeMissing() async {
    // What is on screen is what goes: songs somebody chose to ignore are not
    // part of "all of them", and are not removed behind that choice.
    final ignored = await _ignoredStillMissing();
    return db.transaction(() async {
      final ids = (await db.customSelect(_missingTracks(ignored), readsFrom: {
        db.tracks,
        db.mediaFiles,
      }).get())
          .map((row) => row.read<int>('id'))
          .toList();

      if (ids.isEmpty) return const MissingRemoved(tracks: 0, albums: 0);

      final list = ids.join(',');
      // The file rows go first and by hand: the foreign key nulls them out
      // rather than removing them, which would leave rows pointing at
      // nothing for a later scan to puzzle over.
      //
      // customUpdate rather than customStatement so drift is told which
      // tables changed. A plain statement writes the rows and announces
      // nothing, which leaves every open stream showing the library as it was
      // -- the warning would sit there naming songs that had just been
      // deleted.
      await db.customUpdate(
        'DELETE FROM media_files WHERE track_id IN ($list)',
        updates: {db.mediaFiles},
        updateKind: UpdateKind.delete,
      );
      await db.customUpdate(
        'DELETE FROM tracks WHERE id IN ($list)',
        updates: {db.tracks},
        updateKind: UpdateKind.delete,
      );

      // An album with nothing left in it is not a record any more.
      final albums = await db.customUpdate(
        'DELETE FROM albums WHERE NOT EXISTS '
        '(SELECT 1 FROM tracks t WHERE t.album_id = albums.id)',
        updates: {db.albums},
        updateKind: UpdateKind.delete,
      );

      AppLog.instance.warn('removed tracks whose files are gone', tag: 'library', fields: {
        'tracks': ids.length,
        'albums': albums,
      });
      return MissingRemoved(tracks: ids.length, albums: albums);
    });
  }
}

/// How much of the library has lost its files.
class MissingSummary {
  const MissingSummary({
    required this.tracks,
    required this.albums,
    required this.files,
    this.ignored = 0,
  });

  static const none = MissingSummary(tracks: 0, albums: 0, files: 0);

  /// Tracks with no playable file left.
  final int tracks;

  /// Albums where that is true of every track.
  final int albums;

  /// Individual files, which can outnumber the tracks.
  final int files;

  /// More songs that are missing but were put aside. Not counted above: ignoring
  /// is how somebody says they have heard.
  final int ignored;

  bool get any => tracks > 0;
}

/// One song that cannot be played.
class MissingTrack {
  const MissingTrack({
    required this.id,
    required this.title,
    this.album,
    this.path,
  });

  final int id;
  final String title;
  final String? album;

  /// Where the file used to be, which is usually what identifies it.
  final String? path;
}

/// What removing them did.
class MissingRemoved {
  const MissingRemoved({required this.tracks, required this.albums});

  final int tracks;
  final int albums;
}
