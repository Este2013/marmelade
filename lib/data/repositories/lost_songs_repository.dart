import '../../core/logging/app_log.dart';
import '../../domain/duplicates.dart';
import '../../domain/text/normalize.dart';
import '../db/database.dart';
import 'edit_repository.dart';
import 'settings_repository.dart';
import 'snapshot_repository.dart';

/// Songs that lost their file while the very same song is in the library again.
///
/// Taking a music folder out of the library and adding it again is how this
/// happens: the songs that were there stay behind with their hearts, plays and
/// playlists but no file, and the scan files the same music a second time. This
/// finds the two halves and puts them together.
class LostSongsRepository {
  LostSongsRepository({required this.db, required this.edits, required this.snapshots})
      : _settings = SettingsRepository(db);

  final MarmeladeDatabase db;
  final EditRepository edits;
  final SnapshotRepository snapshots;
  final SettingsRepository _settings;

  /// Watches what can be put together, so the warning goes once it is.
  Stream<List<LostSong>> watch() => db
      .customSelect('SELECT COUNT(*) AS n FROM tracks',
          readsFrom: {db.tracks, db.mediaFiles, db.albums, db.trackCredits, db.settings})
      .watch()
      .asyncMap((_) => find());

  /// The lost songs whose other half is here.
  Future<List<LostSong>> find() async {
    // Nearly always none, and then nothing else is read.
    final lost = {
      for (final row in await db.customSelect('''
        SELECT t.id AS id FROM tracks t
         WHERE NOT EXISTS (SELECT 1 FROM media_files mf
                            WHERE mf.track_id = t.id AND mf.status IN ('present', 'away'))
      ''').get())
        row.read<int>('id'),
    };
    if (lost.isEmpty) return const [];

    final artists = <int, List<String>>{};
    for (final row in await db.customSelect('''
      SELECT tc.track_id AS id, a.name AS name
        FROM track_credits tc JOIN artists a ON a.id = tc.artist_id
       WHERE tc.role = 'mainArtist'
    ''').get()) {
      artists.putIfAbsent(row.read<int>('id'), () => []).add(row.read<String>('name'));
    }
    final files = <int, Set<String>>{};
    for (final row in await db.customSelect('''
      SELECT track_id AS id, quick_key AS key, file_name AS name, size_bytes AS size
        FROM media_files WHERE track_id IS NOT NULL
    ''').get()) {
      files.putIfAbsent(row.read<int>('id'), () => {}).addAll([
        // The same sound, or the same file at another address: a memory card
        // is not mounted under the same name everywhere.
        if (row.readNullable<String>('key') case final key?) 'key $key',
        'file ${row.read<String>('name')} ${row.read<int>('size')}',
      ]);
    }

    final here = <_Song>[];
    final gone = <_Song>[];
    for (final row in await db.customSelect('''
      SELECT t.id AS id, t.title AS title, t.duration_ms AS duration_ms,
             t.disc_no AS disc_no, t.track_no AS track_no,
             t.is_verified AS verified, al.title AS album
        FROM tracks t LEFT JOIN albums al ON al.id = t.album_id
       ORDER BY t.id
    ''').get()) {
      final id = row.read<int>('id');
      (lost.contains(id) ? gone : here).add(_Song(
        id: id,
        title: row.read<String>('title'),
        album: row.readNullable<String>('album'),
        discNo: row.readNullable<int>('disc_no'),
        trackNo: row.readNullable<int>('track_no'),
        durationMs: row.readNullable<int>('duration_ms') ?? 0,
        verified: row.read<bool>('verified'),
        artists: artists[id] ?? const [],
        files: files[id] ?? const {},
      ));
    }

    final byFile = <String, List<_Song>>{};
    final byTitle = <String, List<_Song>>{};
    for (final song in here) {
      for (final file in song.files) {
        byFile.putIfAbsent(file, () => []).add(song);
      }
      byTitle.putIfAbsent(song.titleKey, () => []).add(song);
    }
    final apart = {
      for (final pair in await _settings.get<List<dynamic>>(SettingKeys.notDuplicates, const []))
        '$pair',
    };

    final found = <LostSong>[];
    void add(_Song song, _Song other) => found.add(LostSong(
          id: song.id,
          title: song.title,
          album: song.album,
          foundId: other.id,
          // What somebody corrected is what stays.
          keepFound: other.verified && !song.verified,
        ));

    final unmatched = <_Song>[];
    for (final song in gone) {
      _Song? best;
      var bestWorth = 0;
      for (final other in {
        for (final file in song.files) ...?byFile[file],
        ...?byTitle[song.titleKey],
      }) {
        if (apart.contains(duplicatePair(song.id, other.id))) continue;
        final worth = song.likeness(other);
        if (worth > bestWorth) (best, bestWorth) = (other, worth);
      }
      if (best == null) {
        unmatched.add(song);
      } else {
        add(song, best);
      }
    }
    if (unmatched.isEmpty) return found;

    // A title put right by hand is not the one the file came back with:
    // "Song" was "Artist - Song (Official Video)". Those are read the way the
    // search for duplicates does, and have to be exactly as long.
    final taken = {for (final song in found) song.foundId};
    final left = [
      for (final song in here)
        if (!taken.contains(song.id)) song,
    ];
    final byId = {for (final song in left) song.id: song};
    final groups = findDuplicates(
      [for (final song in [...unmatched, ...left]) song.candidate],
      apart: apart,
    );
    final lostById = {for (final song in unmatched) song.id: song};
    for (final group in groups) {
      for (final id in group.ids) {
        final song = lostById[id];
        if (song == null) continue;
        final others = [
          for (final other in group.ids)
            if (byId[other] case final match? when song.sameLength(match) && song.samePlace(match)) match,
        ];
        if (others.length == 1) add(song, others.single);
      }
    }
    return found;
  }

  /// Gives each of [songs] its file back. What was done with either half is
  /// kept. Returns what undoes it, and how many were done.
  Future<({int fixed, Snapshot before})> fix(
    List<LostSong> songs, {
    void Function(int done, int total)? onProgress,
  }) async {
    final before = await snapshots.capture(
      SnapshotKind.tracks,
      {for (final song in songs) ...[song.id, song.foundId]},
    );
    // A folder removed and added twice leaves two lost songs for one file.
    final byFound = <int, List<LostSong>>{};
    for (final song in songs) {
      byFound.putIfAbsent(song.foundId, () => []).add(song);
    }

    var fixed = 0;
    for (final MapEntry(key: found, value: lost) in byFound.entries) {
      final keep = lost.every((song) => song.keepFound)
          ? found
          : lost.firstWhere((song) => !song.keepFound).id;
      final done = await edits.mergeTracks(
        intoId: keep,
        fromIds: {found, for (final song in lost) song.id}..remove(keep),
        // Nobody corrected anything here: the song goes on following its file.
        verify: false,
      );
      if (done) fixed += lost.length;
      onProgress?.call(fixed, songs.length);
      // Lets the window go on painting.
      await Future<void>.delayed(Duration.zero);
    }
    AppLog.instance.info('lost songs put back together', tag: 'library', fields: {
      'songs': songs.length,
      'fixed': fixed,
    });
    return (fixed: fixed, before: before);
  }

  Future<void> undo(Snapshot before) => snapshots.restore(before);
}

/// A song without a file, and the one that has it.
class LostSong {
  const LostSong({
    required this.id,
    required this.title,
    required this.foundId,
    this.album,
    this.keepFound = false,
  });

  final int id;
  final String title;
  final String? album;
  final int foundId;

  /// The one with the file was corrected by hand, and this one never was.
  final bool keepFound;
}

class _Song {
  _Song({
    required this.id,
    required this.title,
    required this.album,
    required this.discNo,
    required this.trackNo,
    required this.durationMs,
    required this.verified,
    required this.artists,
    required this.files,
  })  : artistKeys = {for (final artist in artists) normalizeKey(artist)},
        titleKey = normalizeKey(title),
        albumKey = album == null ? null : normalizeKey(album);

  final int id;
  final String title;
  final String titleKey;
  final String? album;
  final String? albumKey;
  final int? discNo;
  final int? trackNo;
  final int durationMs;
  final bool verified;
  final List<String> artists;
  final Set<String> artistKeys;
  final Set<String> files;

  DuplicateCandidate get candidate => DuplicateCandidate(
        id: id,
        title: title,
        artists: artists,
        durationMs: durationMs,
        discNo: discNo,
        trackNo: trackNo,
      );

  /// The same file always comes out the same length.
  bool sameLength(_Song other) =>
      durationMs > 0 && other.durationMs > 0 && (durationMs - other.durationMs).abs() <= 100;

  /// Nothing says they are on two albums, or are two songs of one.
  bool samePlace(_Song other) =>
      (albumKey == null || other.albumKey == null || albumKey == other.albumKey) &&
      (trackNo == null ||
          other.trackNo == null ||
          (trackNo == other.trackNo && (discNo ?? 1) == (other.discNo ?? 1)));

  /// The album was given another name by hand, and the file came back under the
  /// one it carries: everything else is the same, and the copy is the later one.
  bool _albumRenamed(_Song other) =>
      other.id > id &&
      trackNo != null &&
      trackNo == other.trackNo &&
      (discNo ?? 1) == (other.discNo ?? 1) &&
      sameLength(other) &&
      artistKeys.any(other.artistKeys.contains);

  /// How sure it is that [other] is this song. 0 when it is not.
  ///
  /// Many are put together with one press, so this asks for more than the
  /// search for duplicates does.
  int likeness(_Song other) {
    if (files.any(other.files.contains)) return 4;
    if (titleKey != other.titleKey) return 0;
    if (!samePlace(other)) return _albumRenamed(other) ? 1 : 0;
    final sameAlbum = albumKey != null && albumKey == other.albumKey;
    // Who it is by may have been put right on one of them.
    if (!(sameAlbum && sameLength(other)) &&
        artistKeys.isNotEmpty &&
        other.artistKeys.isNotEmpty &&
        !artistKeys.any(other.artistKeys.contains)) {
      return 0;
    }
    if (durationMs <= 0 || other.durationMs <= 0) return 0;
    if ((durationMs - other.durationMs).abs() > 1000) return 0;
    return albumKey == other.albumKey ? 3 : 2;
  }
}
