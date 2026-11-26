import 'dart:math' as math;

import 'package:drift/drift.dart' show Variable;

import '../../core/logging/app_log.dart';
import '../db/database.dart';
import '../db/sqlite_diagnostics.dart';

/// The other search rows whose text is built from one artist: the artists they
/// are linked to as a character or as the person playing one, and the
/// franchises they belong to. See [SearchIndexer.neighboursOfArtist].
typedef ArtistNeighbours = ({Set<int> artists, Set<int> copyrights});

/// Keeps the two full-text indexes in step with the catalog.
///
/// The indexes are maintained from Dart rather than by SQL triggers. Triggers
/// across eight source tables would be hard to reason about and harder to
/// debug, and the app needs a repair path anyway - a search index that can only
/// be rebuilt by reimporting the library is not a repair path.
///
/// Two indexes, because one cannot do the job:
///   * `search_tokens` (unicode61, diacritics folded) gives ranked word and
///     prefix matching for Latin scripts.
///   * `search_trigrams` gives substring matching, which is the only thing
///     that works for CJK - unicode61 treats a run of Japanese as one token,
///     so a substring of it could never match.
class SearchIndexer {
  SearchIndexer(this.db);

  final MarmeladeDatabase db;

  /// Rebuilds the whole index from the catalog.
  ///
  /// Written as bulk `INSERT ... SELECT` statements, so a full rebuild of a
  /// large library is a handful of queries rather than one per row. Cheap
  /// enough to run after a scan instead of tracking fine-grained deltas.
  ///
  /// If the FTS5 tables' own on-disk structure has been corrupted -- an
  /// unclean shutdown mid-write is the usual cause -- clearing and
  /// reinserting their rows cannot fix that, since the rows were never the
  /// broken part. This recreates the tables from scratch and retries once
  /// before giving up, so an otherwise-healthy library recovers on its own
  /// the next time anything calls this (a manual rebuild, or the one every
  /// scan ends with) instead of failing the same way forever.
  Future<void> rebuildAll() => _recoveringFromCorruption(_rebuildAllOnce);

  Future<void> _rebuildAllOnce() async {
    await db.transaction(() async {
      await db.customStatement('DELETE FROM $ftsTokenTable');
      if (db.trigramSearchAvailable) {
        await db.customStatement('DELETE FROM $ftsTrigramTable');
      }

      await _indexArtists();
      await _indexAlbums();
      await _indexTracks();
      await _indexTags();
      await _indexPlaylists();
      await _indexCopyrights();
    });
  }

  /// Re-indexes a single entity after an edit.
  Future<void> reindexEntity(SearchEntity entity, int id) =>
      _recoveringFromCorruption(() => _reindexEntityOnce(entity, id));

  Future<void> _reindexEntityOnce(SearchEntity entity, int id) async {
    await db.transaction(() async {
      await _remove(entity, id);
      switch (entity) {
        case SearchEntity.artist:
          await _indexArtists(onlyId: id);
        case SearchEntity.album:
          await _indexAlbums(where: 'al.id = ?', variables: [id]);
        case SearchEntity.track:
          await _indexTracks(where: 't.id = ?', variables: [id]);
        case SearchEntity.tag:
          await _indexTags(onlyId: id);
        case SearchEntity.playlist:
          await _indexPlaylists(onlyId: id);
        case SearchEntity.copyright:
          await _indexCopyrights(onlyId: id);
      }
    });
  }

  /// Drops an entity from both indexes.
  Future<void> removeEntity(SearchEntity entity, int id) =>
      _recoveringFromCorruption(() => db.transaction(() => _remove(entity, id)));

  /// The other rows whose text carries an artist's name or kind: the franchise
  /// a character belongs to (it lists the names of its characters), the people
  /// who play a character, and the characters a person plays.
  ///
  /// Read *before* an artist is deleted or merged away, because the links that
  /// say who they were go with it; [reindexNeighbours] refreshes them once it is
  /// gone.
  Future<ArtistNeighbours> neighboursOfArtist(int artistId) async {
    final franchises = await db.customSelect(
      'SELECT copyright_id AS id FROM artists '
      'WHERE id = ?1 AND copyright_id IS NOT NULL',
      variables: [Variable(artistId)],
    ).get();
    final linked = await db.customSelect(
      'SELECT actor_id AS id FROM character_voices WHERE character_id = ?1 '
      'UNION '
      'SELECT character_id AS id FROM character_voices WHERE actor_id = ?1',
      variables: [Variable(artistId)],
    ).get();
    return (
      artists: {for (final row in linked) row.read<int>('id')},
      copyrights: {for (final row in franchises) row.read<int>('id')},
    );
  }

  /// Re-indexes the tracks [ids], however many there are, in a few statements.
  ///
  /// For the edits that change what a great many tracks say at once. Calling
  /// [reindexEntity] for each is a transaction and two scans of an index per
  /// track -- the entity columns of an FTS5 table are not indexed, so a delete
  /// by entity reads the whole table -- which for a few thousand songs is long
  /// enough to see.
  Future<void> reindexTracks(Iterable<int> ids) async {
    final all = ids.toSet().toList();
    // Well under the number of parameters one statement may carry.
    const chunk = 500;
    for (var start = 0; start < all.length; start += chunk) {
      final part = all.sublist(start, math.min(start + chunk, all.length));
      await _recoveringFromCorruption(
        () => db.transaction(
          () => _reindexTracksWhere('t.id IN (${_marks(part.length)})', part),
        ),
      );
    }
  }

  /// Re-indexes everything whose text carries the name of one of [artistIds]:
  /// the tracks they are credited on and the albums they are the album artist
  /// of.
  ///
  /// A track's search text names everyone credited on it and an album's names
  /// its album artist, so renaming an artist, merging two into one or splitting
  /// one in two changes all of it. Read *after* the change, so the credits it
  /// moved are the ones found.
  Future<void> reindexWorkOf(Iterable<int> artistIds) async {
    final ids = artistIds.toSet().toList();
    if (ids.isEmpty) return;
    final marks = _marks(ids.length);
    await _recoveringFromCorruption(
      () => db.transaction(() async {
        await _reindexTracksWhere(
          't.id IN (SELECT tc.track_id FROM track_credits tc '
          'WHERE tc.artist_id IN ($marks))',
          ids,
        );
        await _reindexAlbumsWhere('al.album_artist_id IN ($marks)', ids);
      }),
    );
  }

  /// Re-indexes the tracks on [albumId], whose text carries its title.
  Future<void> reindexTracksOfAlbum(int albumId) => _recoveringFromCorruption(
        () => db.transaction(
          () => _reindexTracksWhere('t.album_id = ?', [albumId]),
        ),
      );

  /// `?, ?, ?` for [count] parameters.
  static String _marks(int count) => List.filled(count, '?').join(', ');

  /// Re-indexes the tracks that [condition] (written against the alias `t`)
  /// picks out: one delete and one insert per index, however many there are.
  Future<void> _reindexTracksWhere(
    String condition,
    List<Object?> variables,
  ) async {
    await _removeWhere(
      SearchEntity.track,
      'SELECT CAST(t.id AS TEXT) FROM tracks t WHERE $condition',
      variables,
    );
    await _indexTracks(where: condition, variables: variables);
  }

  /// The same for albums, written against the alias `al`.
  Future<void> _reindexAlbumsWhere(
    String condition,
    List<Object?> variables,
  ) async {
    await _removeWhere(
      SearchEntity.album,
      'SELECT CAST(al.id AS TEXT) FROM albums al WHERE $condition',
      variables,
    );
    await _indexAlbums(where: condition, variables: variables);
  }

  /// Re-indexes the rows [neighboursOfArtist] found.
  Future<void> reindexNeighbours(ArtistNeighbours neighbours) async {
    for (final id in neighbours.artists) {
      await reindexEntity(SearchEntity.artist, id);
    }
    for (final id in neighbours.copyrights) {
      await reindexEntity(SearchEntity.copyright, id);
    }
  }

  /// Re-indexes what is built from an artist that was renamed or changed kind,
  /// alongside [reindexEntity] for the artist itself.
  Future<void> reindexArtistNeighbours(int artistId) async =>
      reindexNeighbours(await neighboursOfArtist(artistId));

  /// Runs [action]; if it fails with `SQLITE_CORRUPT`, recreates both FTS5
  /// tables and falls back to a full rebuild rather than retrying [action]
  /// itself.
  ///
  /// A reset empties both tables completely, so retrying a targeted write
  /// like [reindexEntity] afterwards would leave the index with just that
  /// one entity in it -- worse than corrupt, since it would look healthy.
  /// Only a full rebuild puts the catalog back in a state anything can trust.
  Future<void> _recoveringFromCorruption(Future<void> Function() action) async {
    try {
      await action();
    } catch (error, stack) {
      if (!isDatabaseCorruption(error)) rethrow;

      AppLog.instance.error(
        'search index corrupted, recreating its tables from scratch',
        tag: 'search',
        error: error,
        stack: stack,
        fields: describeDatabaseError(error),
      );
      await db.resetSearchIndexes();
      await _rebuildAllOnce();
      AppLog.instance.info(
        'search index recovered after corruption',
        tag: 'search',
      );
    }
  }

  Future<void> _remove(SearchEntity entity, int id) async {
    await db.customStatement(
      'DELETE FROM $ftsTokenTable WHERE entity_type = ? AND entity_id = ?',
      [entity.key, '$id'],
    );
    if (db.trigramSearchAvailable) {
      await db.customStatement(
        'DELETE FROM $ftsTrigramTable WHERE entity_type = ? AND entity_id = ?',
        [entity.key, '$id'],
      );
    }
  }

  /// Drops from both indexes the entities of one kind whose ids [ids] selects
  /// (as text, which is how the indexes hold them).
  Future<void> _removeWhere(
    SearchEntity entity,
    String ids,
    List<Object?> variables,
  ) async {
    await db.customStatement(
      'DELETE FROM $ftsTokenTable '
      'WHERE entity_type = ? AND entity_id IN ($ids)',
      [entity.key, ...variables],
    );
    if (db.trigramSearchAvailable) {
      await db.customStatement(
        'DELETE FROM $ftsTrigramTable '
        'WHERE entity_type = ? AND entity_id IN ($ids)',
        [entity.key, ...variables],
      );
    }
  }

  /// How many rows each index holds, for the debug view.
  Future<({int tokens, int trigrams})> counts() async {
    final tokens = await db
        .customSelect('SELECT COUNT(*) AS c FROM $ftsTokenTable')
        .getSingle();
    var trigrams = 0;
    if (db.trigramSearchAvailable) {
      final row = await db
          .customSelect('SELECT COUNT(*) AS c FROM $ftsTrigramTable')
          .getSingle();
      trigrams = row.read<int>('c');
    }
    return (tokens: tokens.read<int>('c'), trigrams: trigrams);
  }

  // ------------------------------------------------------------------ writers

  /// Runs one projection into both indexes.
  ///
  /// [select] must name its columns `entity_type`, `entity_id`, `title`,
  /// `aliases` and `secondary`. It is used as a subquery twice - once as-is
  /// for the token index, once with the columns concatenated for the trigram
  /// index - which keeps the two indexes derived from a single definition
  /// instead of two that could drift apart.
  Future<void> _insert({
    required String select,
    List<Object?> variables = const [],
  }) async {
    await db.customStatement(
      'INSERT INTO $ftsTokenTable '
      '(entity_type, entity_id, title, aliases, secondary) '
      'SELECT entity_type, entity_id, title, aliases, secondary '
      'FROM ($select)',
      variables,
    );
    if (!db.trigramSearchAvailable) return;
    await db.customStatement(
      'INSERT INTO $ftsTrigramTable (entity_type, entity_id, haystack) '
      "SELECT entity_type, entity_id, "
      "TRIM(title || ' ' || aliases || ' ' || secondary) "
      'FROM ($select)',
      variables,
    );
  }

  Future<void> _indexArtists({int? onlyId}) async {
    final filter = onlyId == null ? '' : 'WHERE a.id = ?';
    await _insert(
      select: '''
        SELECT '${SearchEntity.artist.key}' AS entity_type,
          CAST(a.id AS TEXT) AS entity_id,
          a.name AS title,
          COALESCE((SELECT group_concat(al.alias, ' ')
                      FROM artist_aliases al WHERE al.artist_id = a.id), '')
            AS aliases,
          TRIM(COALESCE(a.disambiguation, '') || ' ' ||
               COALESCE((SELECT group_concat(g.name, ' ')
                           FROM artist_tags at
                           JOIN tags g ON g.id = at.tag_id
                          WHERE at.artist_id = a.id), '') || ' ' ||
               -- A character is findable by the franchise it belongs to and by
               -- who voices it; whoever voices one is findable by the characters
               -- they play. So "Madoka" finds Aoi Yuki, and "Aoi Yuki" finds
               -- Madoka, without anybody typing either into a tag.
               COALESCE((SELECT c.name FROM copyrights c
                          WHERE c.id = a.copyright_id
                            AND a.kind = 'character'), '') || ' ' ||
               COALESCE((SELECT group_concat(v.name, ' ')
                           FROM character_voices cv
                           JOIN artists v ON v.id = cv.actor_id
                          WHERE cv.character_id = a.id
                            AND a.kind = 'character'), '') || ' ' ||
               COALESCE((SELECT group_concat(ch.name, ' ')
                           FROM character_voices cv
                           JOIN artists ch ON ch.id = cv.character_id
                          WHERE cv.actor_id = a.id
                            AND ch.kind = 'character'), '')) AS secondary
        FROM artists a $filter
      ''',
      variables: onlyId == null ? const [] : [onlyId],
    );
  }

  Future<void> _indexCopyrights({int? onlyId}) async {
    final filter = onlyId == null ? '' : 'WHERE c.id = ?';
    await _insert(
      select: '''
        SELECT '${SearchEntity.copyright.key}' AS entity_type,
          CAST(c.id AS TEXT) AS entity_id,
          c.name AS title,
          COALESCE((SELECT group_concat(ca.alias, ' ')
                      FROM copyright_aliases ca WHERE ca.copyright_id = c.id),
                   '') AS aliases,
          -- Findable by who is in it, so "Madoka" finds the franchise as well
          -- as the character.
          COALESCE((SELECT group_concat(ch.name, ' ')
                      FROM artists ch
                     WHERE ch.copyright_id = c.id AND ch.kind = 'character'),
                   '') AS secondary
        FROM copyrights c $filter
      ''',
      variables: onlyId == null ? const [] : [onlyId],
    );
  }

  /// [where] is a condition written against the alias `al`, with [variables]
  /// for its placeholders; none indexes every album.
  Future<void> _indexAlbums({
    String? where,
    List<Object?> variables = const [],
  }) async {
    final filter = where == null ? '' : 'WHERE $where';
    await _insert(
      select: '''
        SELECT '${SearchEntity.album.key}' AS entity_type,
          CAST(al.id AS TEXT) AS entity_id,
          al.title AS title,
          COALESCE((SELECT group_concat(aa.alias, ' ')
                      FROM album_aliases aa WHERE aa.album_id = al.id), '')
            AS aliases,
          COALESCE((SELECT ar.name FROM artists ar
                     WHERE ar.id = al.album_artist_id), '') AS secondary
        FROM albums al $filter
      ''',
      variables: variables,
    );
  }

  /// [where] is a condition written against the alias `t`, with [variables]
  /// for its placeholders; none indexes every track.
  Future<void> _indexTracks({
    String? where,
    List<Object?> variables = const [],
  }) async {
    final filter = where == null ? '' : 'WHERE $where';
    // A track is findable by its own title, its aliases, every artist credited
    // on it, and its album - which is what makes "every artist mention is one
    // click away" hold without extra work in the UI.
    await _insert(
      select: '''
        SELECT '${SearchEntity.track.key}' AS entity_type,
          CAST(t.id AS TEXT) AS entity_id,
          t.title AS title,
          COALESCE((SELECT group_concat(ta.alias, ' ')
                      FROM track_aliases ta WHERE ta.track_id = t.id), '')
            AS aliases,
          TRIM(
            COALESCE((SELECT group_concat(DISTINCT ar.name)
                        FROM track_credits tc
                        JOIN artists ar ON ar.id = tc.artist_id
                       WHERE tc.track_id = t.id), '')
            || ' ' || COALESCE(alb.title, '')
          ) AS secondary
        FROM tracks t
        LEFT JOIN albums alb ON alb.id = t.album_id
        $filter
      ''',
      variables: variables,
    );
  }

  Future<void> _indexTags({int? onlyId}) async {
    final filter = onlyId == null ? '' : 'WHERE tg.id = ?';
    await _insert(
      select: '''
        SELECT '${SearchEntity.tag.key}' AS entity_type,
          CAST(tg.id AS TEXT) AS entity_id,
          tg.name AS title,
          COALESCE((SELECT group_concat(al.alias, ' ')
                      FROM tag_aliases al WHERE al.tag_id = tg.id), '')
            AS aliases,
          COALESCE((SELECT c.name FROM tag_categories c
                     WHERE c.id = tg.category_id), '') AS secondary
        FROM tags tg $filter
      ''',
      variables: onlyId == null ? const [] : [onlyId],
    );
  }

  Future<void> _indexPlaylists({int? onlyId}) async {
    final filter = onlyId == null ? '' : 'WHERE pl.id = ?';
    await _insert(
      select: '''
        SELECT '${SearchEntity.playlist.key}' AS entity_type,
          CAST(pl.id AS TEXT) AS entity_id,
          pl.name AS title,
          '' AS aliases,
          COALESCE(pl.description, '') AS secondary
        FROM playlists pl $filter
      ''',
      variables: onlyId == null ? const [] : [onlyId],
    );
  }
}
