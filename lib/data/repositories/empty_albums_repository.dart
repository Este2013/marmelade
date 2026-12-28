import 'package:drift/drift.dart';

import '../../core/logging/app_log.dart';
import '../../domain/text/similarity.dart';
import '../db/database.dart';
import 'settings_repository.dart';

/// Albums with nothing in them, and the choices for what to do about it.
///
/// An album row is made when a scan meets a file that says it belongs to one,
/// and nothing takes it away again when the last of its songs leaves: a tag
/// edited so the song joins another release, a folder reorganised, a library
/// rebuilt from a bundle. What is left behind is a record of a release that no
/// longer has any music on it -- which is harmless, and which is also a grid tile
/// that opens onto nothing.
///
/// Some of those carry things somebody chose by hand -- an alternative title, a
/// tag, a picture -- so "empty" is not the same as "worthless", and the answers
/// on offer are three: leave it be, delete it, or fold what it carries into the
/// album it turned into.
class EmptyAlbumsRepository {
  EmptyAlbumsRepository(this.db) : _settings = SettingsRepository(db);

  final MarmeladeDatabase db;
  final SettingsRepository _settings;

  /// Every album with no tracks, with a count of what each one carries.
  ///
  /// "No tracks" and not "no playable tracks": an album whose songs have all
  /// lost their files is a different problem with a different answer -- the
  /// drive may come back -- and is counted with the missing files instead.
  static const _emptyAlbums = '''
    SELECT al.id AS id, al.title AS title, al.release_year AS year,
           al.description AS description, al.is_favorite AS favourite,
           al.is_various_artists AS various,
           ar.name AS artist_name, im.stored_path AS image_path,
           (SELECT COUNT(*) FROM album_aliases aa WHERE aa.album_id = al.id)
             AS aliases,
           (SELECT COUNT(*) FROM album_tags atg WHERE atg.album_id = al.id)
             AS tags,
           (SELECT COUNT(*) FROM home_items hi
             WHERE hi.kind = 'album' AND hi.ref_id = al.id) AS home_tiles
      FROM albums al
      LEFT JOIN artists ar ON ar.id = al.album_artist_id
      LEFT JOIN images im ON im.id = al.image_id
     WHERE NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album_id = al.id)
     ORDER BY COALESCE(al.sort_title, al.title) COLLATE NOCASE, al.id
  ''';

  /// Every table an answer depends on, so a stream built on any one query here
  /// is re-run when any of them changes -- including `settings`, which is where
  /// the albums somebody chose to ignore are kept.
  Set<ResultSetImplementation<dynamic, dynamic>> get _reads => {
        db.albums,
        db.tracks,
        db.artists,
        db.images,
        db.albumAliases,
        db.albumTags,
        db.homeItems,
        db.settings,
      };

  /// Watches the empty albums, so a list on screen shortens as they are dealt
  /// with and comes back when something empties another.
  ///
  /// Only the outer query is what drift watches: the rest runs inside the
  /// `asyncMap` as one-shot reads, where a `readsFrom` does nothing -- which is
  /// why [_reads] belongs on this one.
  Stream<EmptyAlbums> watch() {
    return db
        .customSelect('SELECT COUNT(*) AS n FROM albums', readsFrom: _reads)
        .watch()
        .asyncMap((_) => load());
  }

  /// The empty albums as they are right now, minus the ones put aside.
  Future<EmptyAlbums> load() async {
    final rows = await db.customSelect(_emptyAlbums, readsFrom: _reads).get();
    final ignored = await _ignoredIds();

    final shown = <EmptyAlbum>[];
    var hidden = 0;
    for (final row in rows) {
      final album = EmptyAlbum(
        id: row.read<int>('id'),
        title: row.read<String>('title'),
        artistName: row.readNullable<String>('artist_name'),
        isVariousArtists: row.read<bool>('various'),
        releaseYear: row.readNullable<int>('year'),
        imagePath: row.readNullable<String>('image_path'),
        hasDescription:
            (row.readNullable<String>('description') ?? '').trim().isNotEmpty,
        isFavorite: row.read<bool>('favourite'),
        aliases: row.read<int>('aliases'),
        tags: row.read<int>('tags'),
        homeTiles: row.read<int>('home_tiles'),
      );
      if (ignored.contains(album.id)) {
        hidden++;
      } else {
        shown.add(album);
      }
    }
    return EmptyAlbums(albums: shown, ignored: hidden);
  }

  // ------------------------------------------------------------------ ignoring

  Future<Set<int>> _ignoredIds() async {
    final stored = await _settings.get<List<dynamic>>(
      SettingKeys.ignoredEmptyAlbums,
      const [],
    );
    return {
      for (final one in stored)
        if (one is int) one,
    };
  }

  /// Puts an empty album aside: it stops being a warning, and stays an album.
  ///
  /// Kept by id and only for as long as it stays empty. An ignored album that
  /// gains a song is not ignored any more -- the answer was about being empty --
  /// and one that empties again later is worth hearing about a second time.
  /// Reading never changes what is stored, so what makes that true is [pruneIgnored],
  /// which runs whenever the list is written and when the app starts.
  Future<void> ignore(int albumId) async {
    final stillEmpty = await _emptyIds();
    final kept = (await _ignoredIds()).intersection(stillEmpty)..add(albumId);
    await _settings.set<List<int>>(
      SettingKeys.ignoredEmptyAlbums,
      kept.toList()..sort(),
    );
  }

  /// Puts several empty albums aside at once, in one write.
  ///
  /// The same rule as [ignore], applied to the lot: only albums that are still
  /// empty are kept, so a stale list on screen cannot ignore an album that has
  /// since gained a song.
  Future<void> ignoreAll(Iterable<int> albumIds) async {
    final stillEmpty = await _emptyIds();
    final kept = (await _ignoredIds()).intersection(stillEmpty)
      ..addAll(albumIds.where(stillEmpty.contains));
    await _settings.set<List<int>>(
      SettingKeys.ignoredEmptyAlbums,
      kept.toList()..sort(),
    );
  }

  /// Takes several albums back out of the ignored ones, leaving the rest.
  ///
  /// What undoing [ignoreAll] needs: [stopIgnoringAll] would also un-ignore
  /// albums put aside long before.
  Future<void> stopIgnoringMany(Iterable<int> albumIds) async {
    final kept = (await _ignoredIds())..removeAll(albumIds);
    await _settings.set<List<int>>(
      SettingKeys.ignoredEmptyAlbums,
      kept.toList()..sort(),
    );
  }

  /// Forgets the ignored albums that are no longer empty, or no longer there.
  ///
  /// Separate from reading because a read that writes -- from inside a stream
  /// that is watching the table it writes to -- is a loop waiting to happen.
  Future<void> pruneIgnored() async {
    final stored = await _ignoredIds();
    if (stored.isEmpty) return;
    final kept = stored.intersection(await _emptyIds());
    if (kept.length == stored.length) return;
    await _settings.set<List<int>>(
      SettingKeys.ignoredEmptyAlbums,
      kept.toList()..sort(),
    );
  }

  /// Takes an album back out of the ignored ones, so it is a warning again.
  Future<void> stopIgnoring(int albumId) async {
    final kept = await _ignoredIds();
    kept.remove(albumId);
    await _settings.set<List<int>>(
      SettingKeys.ignoredEmptyAlbums,
      kept.toList()..sort(),
    );
  }

  /// Takes every album back out of the ignored ones.
  Future<void> stopIgnoringAll() =>
      _settings.set<List<int>>(SettingKeys.ignoredEmptyAlbums, const []);

  Future<Set<int>> _emptyIds() async => {
        for (final row in await db.customSelect(
          'SELECT al.id AS id FROM albums al WHERE NOT EXISTS '
          '(SELECT 1 FROM tracks t WHERE t.album_id = al.id)',
          readsFrom: {db.albums, db.tracks},
        ).get())
          row.read<int>('id'),
      };

  // --------------------------------------------------------------- suggestions

  /// The albums most likely to be what an empty one turned into, best first.
  ///
  /// Judged by name alone -- the album's title and its other titles against
  /// each candidate's title and other titles -- with a little extra for sharing
  /// an album artist or a year. Only albums that have songs in them are offered:
  /// folding one empty album into another leaves an empty album.
  ///
  /// Nothing under [minScore] is offered at all. A short list that says "none
  /// of these look right" is more use than six that are all wrong.
  Future<List<AlbumMatch>> suggestMerges(
    int albumId, {
    int limit = 6,
    double minScore = 0.3,
  }) async {
    final own = await db.customSelect(
      'SELECT name_key, album_artist_id, release_year FROM albums WHERE id = ?1',
      variables: [Variable(albumId)],
      readsFrom: {db.albums},
    ).getSingleOrNull();
    if (own == null) return const [];

    final ownKeys = {
      own.read<String>('name_key'),
      ...await _aliasKeysOf(albumId),
    }..remove('');
    if (ownKeys.isEmpty) return const [];
    final ownArtist = own.readNullable<int>('album_artist_id');
    final ownYear = own.readNullable<int>('release_year');

    final candidates = await db.customSelect(
      '''
      SELECT al.id AS id, al.title AS title, al.name_key AS name_key,
             al.album_artist_id AS artist_id, al.release_year AS year,
             ar.name AS artist_name, im.stored_path AS image_path,
             (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id)
               AS track_count
        FROM albums al
        LEFT JOIN artists ar ON ar.id = al.album_artist_id
        LEFT JOIN v_album_artwork va ON va.album_id = al.id
        LEFT JOIN images im ON im.id = va.image_id
       WHERE al.id <> ?1
         AND EXISTS (SELECT 1 FROM tracks t WHERE t.album_id = al.id)
      ''',
      variables: [Variable(albumId)],
      readsFrom: {db.albums, db.tracks, db.artists, db.images},
    ).get();
    if (candidates.isEmpty) return const [];

    // Every alias at once rather than one query per candidate: a library has
    // thousands of albums and a few hundred aliases.
    final aliasKeys = <int, List<String>>{};
    for (final row in await db.customSelect(
      'SELECT album_id, alias_key FROM album_aliases',
      readsFrom: {db.albumAliases},
    ).get()) {
      aliasKeys
          .putIfAbsent(row.read<int>('album_id'), () => [])
          .add(row.read<String>('alias_key'));
    }

    final matches = <AlbumMatch>[];
    for (final row in candidates) {
      final id = row.read<int>('id');
      var score = 0.0;
      for (final theirs in {
        row.read<String>('name_key'),
        ...?aliasKeys[id],
      }) {
        for (final mine in ownKeys) {
          final one = keySimilarity(mine, theirs);
          if (one > score) score = one;
        }
      }
      // Only a tie-breaker: the same artist or year makes a candidate likelier,
      // but never makes one out of a name that has nothing in common.
      if (score > 0) {
        if (ownArtist != null && ownArtist == row.readNullable<int>('artist_id')) {
          score += 0.1;
        }
        if (ownYear != null && ownYear == row.readNullable<int>('year')) {
          score += 0.03;
        }
        if (score > 1) score = 1;
      }
      if (score < minScore) continue;

      matches.add(AlbumMatch(
        id: id,
        title: row.read<String>('title'),
        artistName: row.readNullable<String>('artist_name'),
        releaseYear: row.readNullable<int>('year'),
        trackCount: row.read<int>('track_count'),
        imagePath: row.readNullable<String>('image_path'),
        score: score,
      ));
    }

    matches.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byTracks = b.trackCount.compareTo(a.trackCount);
      if (byTracks != 0) return byTracks;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    AppLog.instance.debug('merge suggestions for an empty album', tag: 'library', fields: {
      'album': albumId,
      'candidates': candidates.length,
      'suggested': matches.length,
    });
    return matches.take(limit).toList();
  }

  Future<List<String>> _aliasKeysOf(int albumId) async => [
        for (final row in await db.customSelect(
          'SELECT alias_key FROM album_aliases WHERE album_id = ?1',
          variables: [Variable(albumId)],
          readsFrom: {db.albumAliases},
        ).get())
          row.read<String>('alias_key'),
      ];
}

/// The empty albums that are still a warning, and how many were put aside.
class EmptyAlbums {
  const EmptyAlbums({required this.albums, this.ignored = 0});

  static const none = EmptyAlbums(albums: []);

  final List<EmptyAlbum> albums;

  /// How many more there are that somebody chose to ignore.
  final int ignored;
}

/// An album with no songs in it, and what it still carries.
class EmptyAlbum {
  const EmptyAlbum({
    required this.id,
    required this.title,
    this.artistName,
    this.isVariousArtists = false,
    this.releaseYear,
    this.imagePath,
    this.hasDescription = false,
    this.isFavorite = false,
    this.aliases = 0,
    this.tags = 0,
    this.homeTiles = 0,
  });

  final int id;
  final String title;
  final String? artistName;
  final bool isVariousArtists;
  final int? releaseYear;

  /// A picture of its own, if somebody gave it one.
  final String? imagePath;
  final bool hasDescription;
  final bool isFavorite;

  /// Other titles it is known by.
  final int aliases;
  final int tags;

  /// Tiles on the home page that point at it.
  final int homeTiles;

  /// Whether it carries anything somebody could have chosen, which is what
  /// decides if deleting it costs anything.
  ///
  /// Its title, artist and year do not count: they came from the files it no
  /// longer has, and a record of what an album used to be is not worth keeping
  /// once nothing is on it.
  bool get carriesData =>
      aliases > 0 ||
      tags > 0 ||
      imagePath != null ||
      hasDescription ||
      isFavorite ||
      homeTiles > 0;
}

/// An album offered as the one an empty album turned into.
class AlbumMatch {
  const AlbumMatch({
    required this.id,
    required this.title,
    required this.trackCount,
    required this.score,
    this.artistName,
    this.releaseYear,
    this.imagePath,
  });

  final int id;
  final String title;
  final String? artistName;
  final int? releaseYear;
  final int trackCount;
  final String? imagePath;

  /// How alike the names are, from 0 to 1.
  final double score;
}
