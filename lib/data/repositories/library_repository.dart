import 'package:drift/drift.dart';

import '../../domain/models/library_views.dart';
import '../db/database.dart';
import '../../l10n/tr.dart';

/// Reads the library for the screens that display it.
///
/// Queries are written by hand rather than composed from the generated query
/// builder, because these are the hot paths: an albums grid must be one query
/// for the whole grid, not one per card, and the artwork fallback chain has to
/// resolve inside SQL rather than by walking rows in Dart.
/// Splits a `group_concat` list joined on the unit separator.
List<String> _split(String joined) =>
    joined.isEmpty ? const [] : joined.split('');

/// What can be a favourite.
enum FavouriteKind {
  track('tracks'),
  album('albums'),
  artist('artists');

  const FavouriteKind(this.table);

  final String table;
}

class LibraryRepository {
  LibraryRepository(this.db);

  final MarmeladeDatabase db;

  /// Makes something a favourite, or not. Setting rather than toggling, so
  /// two clicks that land together -- or an app and a click -- agree on the
  /// outcome instead of cancelling each other out.
  Future<void> setFavourite(FavouriteKind kind, int id, bool on) =>
      db.customUpdate(
        'UPDATE ${kind.table} SET is_favorite = ?1 WHERE id = ?2',
        variables: [Variable(on), Variable(id)],
        updates: {_favouriteTable(kind)},
      );

  /// Takes artists out of the artists list, or puts them back. See
  /// [ArtistCard.isHidden].
  Future<void> setArtistsHidden(Iterable<int> ids, bool hidden) =>
      (db.update(db.artists)..where((a) => a.id.isIn(ids)))
          .write(ArtistsCompanion(isHidden: Value(hidden)));

  /// Whether it is a favourite, or null when there is no such thing.
  Future<bool?> isFavourite(FavouriteKind kind, int id) async {
    final row = await db
        .customSelect(
          'SELECT is_favorite AS f FROM ${kind.table} WHERE id = ?1',
          variables: [Variable(id)],
          readsFrom: {_favouriteTable(kind)},
        )
        .getSingleOrNull();
    return row == null ? null : row.read<int>('f') == 1;
  }

  TableInfo<Table, dynamic> _favouriteTable(FavouriteKind kind) =>
      switch (kind) {
        FavouriteKind.track => db.tracks,
        FavouriteKind.album => db.albums,
        FavouriteKind.artist => db.artists,
      };

  /// Album artwork joined through the fallback chain, as a path in the store.
  static const _albumArtJoin = '''
    LEFT JOIN v_album_artwork va ON va.album_id = al.id
    LEFT JOIN images ai ON ai.id = va.image_id
  ''';

  // ------------------------------------------------------------------ albums

  /// Watches the albums grid.
  ///
  /// [includeSingles] adds a synthetic entry for each track that belongs to no
  /// album, so loose singles are browsable rather than invisible. They are
  /// given negative ids to keep them distinguishable from real albums.
  ///
  /// [ids] restricts the result to those albums, which is how search hydrates
  /// its hits: the ranking decides which albums, this query decides what an
  /// album card contains. Two places deciding the latter would drift.
  Stream<List<AlbumCard>> watchAlbums({
    LibrarySort sort = LibrarySort.nameAscending,
    bool includeSingles = false,
    bool favouritesOnly = false,
    List<int>? ids,
    int? copyrightId,
  }) {
    if (ids != null && ids.isEmpty) return Stream.value(const []);
    final order = switch (sort) {
      LibrarySort.nameAscending => 'name_order(al.sort_title, al.title), al.title',
      LibrarySort.nameDescending => 'name_order(al.sort_title, al.title) DESC, al.title DESC',
      LibrarySort.recentlyAdded => 'al.created_at DESC',
      LibrarySort.releaseYear => 'al.release_year DESC, name_order(al.sort_title, al.title)',
      LibrarySort.trackCount => 'track_count DESC, name_order(al.sort_title, al.title)',
      LibrarySort.duration => 'total_ms DESC, name_order(al.sort_title, al.title)',
      LibrarySort.random => 'RANDOM()',
      _ => 'name_order(al.sort_title, al.title), al.title',
    };

    final filters = <String>[
      if (favouritesOnly) 'al.is_favorite = 1',
      // Interpolated rather than bound: the count varies per call, and these
      // are integers straight out of the database, never user text.
      if (ids != null) 'al.id IN (${ids.join(',')})',
      // A copyright's releases: the ones it was given, and the ones credited to
      // one of its characters -- a character's single belongs to its franchise
      // whether or not anybody filed it there. The view decides which.
      if (copyrightId != null)
        'EXISTS (SELECT 1 FROM v_album_copyrights va '
            'WHERE va.album_id = al.id AND va.copyright_id = $copyrightId)',
    ];
    final filter = filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}';

    return db.customSelect(
      '''
      SELECT
        al.id AS id,
        al.title AS title,
        al.release_year AS release_year,
        al.is_various_artists AS is_various_artists,
        al.is_favorite AS is_favorite,
        al.kind AS kind,
        name_order(al.sort_title, al.title) AS sort_key,
        al.created_at AS added_at,
        ar.id AS artist_id,
        ar.name AS artist_name,
        ai.stored_path AS image_path,
        COALESCE((SELECT group_concat(g.name, x'1F')
                    FROM album_tags at JOIN tags g ON g.id = at.tag_id
                   WHERE at.album_id = al.id), '') AS tags,
        (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id) AS track_count,
        (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id
          AND EXISTS (SELECT 1 FROM media_files mf
                       WHERE mf.track_id = t.id AND mf.status = 'present'))
          AS present_track_count,
        EXISTS (SELECT 1 FROM tracks t JOIN media_files mf ON mf.track_id = t.id
                 WHERE t.album_id = al.id AND mf.status = 'away') AS is_away,
        COALESCE((SELECT group_concat(aa.alias, x'1F') FROM album_aliases aa
                   WHERE aa.album_id = al.id), '')
          AS aliases,
        COALESCE((SELECT group_concat(aal.alias, x'1F') FROM artist_aliases aal
                   WHERE aal.artist_id = al.album_artist_id), '')
          AS artist_aliases,
        (SELECT COALESCE(SUM(t.duration_ms), 0) FROM tracks t
          WHERE t.album_id = al.id) AS total_ms
      FROM albums al
      LEFT JOIN artists ar ON ar.id = al.album_artist_id
      $_albumArtJoin
      $filter
      ORDER BY $order
      ''',
      // The alias tables are listed because the aliases above are selected
      // from them: leave them out and renaming an alias leaves the grid
      // filtering on the old one until something else happens to invalidate
      // the stream.
      readsFrom: {
        db.albums,
        db.albumAliases,
        db.artists,
        db.artistAliases,
        db.tracks,
        db.images,
        db.mediaFiles,
        db.albumTags,
        db.tags,
      },
    ).watch().asyncMap((rows) async {
      final albums = [
        for (final row in rows)
          AlbumCard(
            id: row.read<int>('id'),
            title: row.read<String>('title'),
            artistName: row.read<String?>('artist_name') ??
                (row.read<int>('is_various_artists') == 1
                    ? tr('Various Artists')
                    : tr('Unknown artist')),
            artistId: row.read<int?>('artist_id'),
            trackCount: row.read<int>('track_count'),
            imagePath: row.read<String?>('image_path'),
            releaseYear: row.read<int?>('release_year'),
            isVariousArtists: row.read<int>('is_various_artists') == 1,
            isFavorite: row.read<int>('is_favorite') == 1,
            totalDurationMs: row.read<int>('total_ms'),
            isMissing: row.read<int>('track_count') > 0 &&
                row.read<int>('present_track_count') == 0 &&
                !row.read<bool>('is_away'),
                isAway: row.read<int>('present_track_count') == 0 && row.read<bool>('is_away'),
            aliases: _split(row.read<String>('aliases')),
            artistAliases: _split(row.read<String>('artist_aliases')),
            kind: row.read<String>('kind'),
            tags: _split(row.read<String>('tags')),
            sortKey: row.read<String?>('sort_key'),
            addedAt: row.read<DateTime?>('added_at'),
          ),
      ];
      if (!includeSingles) return albums;
      return [...albums, ...await _singlesAsCards(sort)];
    });
  }

  /// Tracks with no album, presented as one-track album cards.
  Future<List<AlbumCard>> _singlesAsCards(LibrarySort sort) async {
    final rows = await db.customSelect(
      '''
      SELECT
        t.id AS id,
        t.title AS title,
        t.release_year AS release_year,
        t.is_favorite AS is_favorite,
        COALESCE(t.duration_ms, 0) AS total_ms,
        ti.stored_path AS image_path,
        (SELECT ar.id FROM track_credits tc
          JOIN artists ar ON ar.id = tc.artist_id
         WHERE tc.track_id = t.id AND tc.role = 'mainArtist'
         ORDER BY tc.sort_order LIMIT 1) AS artist_id,
        (SELECT ar.name FROM track_credits tc
          JOIN artists ar ON ar.id = tc.artist_id
         WHERE tc.track_id = t.id AND tc.role = 'mainArtist'
         ORDER BY tc.sort_order LIMIT 1) AS artist_name,
        COALESCE((SELECT group_concat(ta.alias, x'1F') FROM track_aliases ta
                   WHERE ta.track_id = t.id), '') AS aliases,
        COALESCE((SELECT group_concat(aal.alias, x'1F')
                    FROM track_credits tc
                    JOIN artist_aliases aal ON aal.artist_id = tc.artist_id
                   WHERE tc.track_id = t.id), '') AS artist_aliases
      FROM tracks t
      LEFT JOIN v_track_artwork vt ON vt.track_id = t.id
      LEFT JOIN images ti ON ti.id = vt.image_id
      WHERE t.album_id IS NULL
      ORDER BY name_order(t.sort_title, t.title), t.title
      ''',
    ).get();

    return [
      for (final row in rows)
        AlbumCard(
          // Negative ids mark synthetic single entries, so a tap can be routed
          // to the track rather than to a non-existent album.
          id: -row.read<int>('id'),
          title: row.read<String>('title'),
          artistName: row.read<String?>('artist_name') ?? tr('Unknown artist'),
          artistId: row.read<int?>('artist_id'),
          trackCount: 1,
          imagePath: row.read<String?>('image_path'),
          releaseYear: row.read<int?>('release_year'),
          isFavorite: row.read<int>('is_favorite') == 1,
          totalDurationMs: row.read<int>('total_ms'),
          aliases: _split(row.read<String>('aliases')),
          artistAliases: _split(row.read<String>('artist_aliases')),
          // A song with no album is a single as far as a filter is concerned.
          kind: 'single',
        ),
    ];
  }

  /// Loads one album card.
  Future<AlbumCard?> album(int albumId) async {
    final row = await db.customSelect(
      '''
      SELECT al.id AS id, al.title AS title, al.release_year AS release_year,
             al.is_various_artists AS is_various_artists,
             al.is_favorite AS is_favorite,
             ar.id AS artist_id, ar.name AS artist_name,
             ai.stored_path AS image_path,
             (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id)
               AS track_count,
             (SELECT COALESCE(SUM(t.duration_ms), 0) FROM tracks t
               WHERE t.album_id = al.id) AS total_ms
      FROM albums al
      LEFT JOIN artists ar ON ar.id = al.album_artist_id
      $_albumArtJoin
      WHERE al.id = ?
      ''',
      variables: [Variable(albumId)],
    ).getSingleOrNull();
    if (row == null) return null;

    return AlbumCard(
      id: row.read<int>('id'),
      title: row.read<String>('title'),
      artistName: row.read<String?>('artist_name') ??
          (row.read<int>('is_various_artists') == 1
              ? tr('Various Artists')
              : tr('Unknown artist')),
      artistId: row.read<int?>('artist_id'),
      trackCount: row.read<int>('track_count'),
      imagePath: row.read<String?>('image_path'),
      releaseYear: row.read<int?>('release_year'),
      isVariousArtists: row.read<int>('is_various_artists') == 1,
      isFavorite: row.read<int>('is_favorite') == 1,
      totalDurationMs: row.read<int>('total_ms'),
    );
  }

  // ------------------------------------------------------------------ tracks

  /// Watches every track, or the tracks of one album, artist or tag.
  Stream<List<TrackRow>> watchTracks({
    int? albumId,
    int? artistId,
    int? trackId,
    List<int>? trackIds,
    int? copyrightId,
    LibrarySort sort = LibrarySort.nameAscending,
    int? limit,
  }) {
    final where = <String>[];
    final variables = <Variable<Object>>[];

    if (trackId != null) {
      where.add('t.id = ?');
      variables.add(Variable(trackId));
    }
    if (trackIds != null) {
      // Interpolated rather than bound: the count varies per call, and these
      // are integers straight out of the database, never user text.
      if (trackIds.isEmpty) return Stream.value(const []);
      where.add('t.id IN (${trackIds.join(',')})');
    }
    if (albumId != null) {
      where.add('t.album_id = ?');
      variables.add(Variable(albumId));
    }
    if (artistId != null) {
      // Any credit counts, not just the main one, so an artist's page shows the
      // work they guested on too -- and the songs of the characters they play,
      // so that "all tracks" is all of them. The view decides which, and one way
      // only: a character's page does not get its voice's songs. The artists'
      // grid counts and a Home tile's Play read the same view.
      where.add('t.id IN (SELECT vt.track_id FROM v_artist_tracks vt '
          'WHERE vt.artist_id = ?)');
      variables.add(Variable(artistId));
    }
    if (copyrightId != null) {
      // By any of the three routes a song can belong to a franchise: its own
      // word, its album's, or a character credited on it.
      where.add('EXISTS (SELECT 1 FROM v_track_copyrights vc '
          'WHERE vc.track_id = t.id AND vc.copyright_id = ?)');
      variables.add(Variable(copyrightId));
    }

    final order = switch (sort) {
      LibrarySort.nameAscending => 'name_order(t.sort_title, t.title), t.title',
      LibrarySort.nameDescending => 'name_order(t.sort_title, t.title) DESC, t.title DESC',
      LibrarySort.recentlyAdded => 't.added_at DESC',
      LibrarySort.recentlyPlayed => 't.last_played_at DESC',
      LibrarySort.mostPlayed => 't.play_count DESC, name_order(t.sort_title, t.title)',
      LibrarySort.releaseYear => 't.release_year DESC, name_order(t.sort_title, t.title)',
      LibrarySort.duration => 't.duration_ms DESC',
      LibrarySort.random => 'RANDOM()',
      // Disc and track order. Tracks with no number sort last rather than
      // first, since a NULL track number means "unknown", not "track zero".
      LibrarySort.trackNumber =>
        'COALESCE(t.disc_no, 1), t.track_no IS NULL, t.track_no, t.title',
      // By release, then running order within it. Tracks belonging to no album
      // gather at the end rather than under a blank heading at the top.
      LibrarySort.albumThenTrack => 't.album_id IS NULL, name_order(alb.sort_title, alb.title), '
          'alb.title, COALESCE(t.disc_no, 1), t.track_no IS NULL, t.track_no, '
          't.title',
      _ => 'name_order(t.sort_title, t.title), t.title',
    };

    return db.customSelect(
      '''
      SELECT
        t.id AS id, t.title AS title, COALESCE(t.duration_ms, 0) AS duration_ms,
        t.album_id AS album_id, t.track_no AS track_no, t.disc_no AS disc_no,
        t.rating AS rating, t.is_favorite AS is_favorite,
        t.play_count AS play_count, name_order(t.sort_title, t.title) AS sort_key,
        t.added_at AS added_at, t.last_played_at AS last_played_at,
        -- The track's own year when it has one, else the album's: a
        -- compilation dates its tracks individually and most releases do not.
        COALESCE(t.release_year, alb.release_year) AS release_year,
        alb.title AS album_title,
        ti.stored_path AS image_path,
        (SELECT MAX(mf.lossless) FROM media_files mf WHERE mf.track_id = t.id)
          AS lossless,
        (SELECT COUNT(*) FROM media_files mf
          WHERE mf.track_id = t.id AND mf.status = 'present') AS present_files,
        EXISTS (SELECT 1 FROM media_files mf
                 WHERE mf.track_id = t.id AND mf.status = 'away') AS is_away
      FROM tracks t
      LEFT JOIN albums alb ON alb.id = t.album_id
      LEFT JOIN v_track_artwork vt ON vt.track_id = t.id
      LEFT JOIN images ti ON ti.id = vt.image_id
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY $order
      ${limit == null ? '' : 'LIMIT $limit'}
      ''',
      variables: variables,
      readsFrom: {
        db.tracks,
        db.albums,
        db.images,
        db.mediaFiles,
        db.trackCredits,
        // The copyright filter reads through a character's own franchise.
        db.artists,
        // And the artist filter through who plays whom: a voice made or taken
        // away changes whose page a song is on.
        db.characterVoices,
      },
    ).watch().asyncMap((rows) async {
      if (rows.isEmpty) return const <TrackRow>[];
      final ids = rows.map((r) => r.read<int>('id')).toList();
      final credits = await _creditsFor(ids);

      return [
        for (final row in rows)
          TrackRow(
            id: row.read<int>('id'),
            title: row.read<String>('title'),
            credits: credits[row.read<int>('id')] ?? const [],
            durationMs: row.read<int>('duration_ms'),
            albumId: row.read<int?>('album_id'),
            albumTitle: row.read<String?>('album_title'),
            trackNo: row.read<int?>('track_no'),
            discNo: row.read<int?>('disc_no'),
            imagePath: row.read<String?>('image_path'),
            rating: row.read<int?>('rating'),
            isFavorite: row.read<int>('is_favorite') == 1,
            playCount: row.read<int>('play_count'),
            releaseYear: row.read<int?>('release_year'),
            isMissing: row.read<int>('present_files') == 0 && !row.read<bool>('is_away'),
            isAway: row.read<int>('present_files') == 0 && row.read<bool>('is_away'),
            lossless: (row.read<int?>('lossless') ?? 0) == 1,
            sortKey: row.read<String?>('sort_key'),
            addedAt: row.read<DateTime?>('added_at'),
            lastPlayedAt: row.read<DateTime?>('last_played_at'),
          ),
      ];
    });
  }

  /// Loads the credits for many tracks in one query.
  ///
  /// One query for the whole page rather than one per row; a list of a thousand
  /// tracks would otherwise issue a thousand queries.
  /// Tracks for [trackIds], in exactly that order.
  ///
  /// Order matters and duplicates are kept: this serves playlists and queues,
  /// where a track appearing twice appears twice on purpose. A single `IN`
  /// query returns neither, so the rows are fetched once and then arranged.
  Future<List<TrackRow>> tracksByIds(List<int> trackIds) async {
    if (trackIds.isEmpty) return const [];

    final rows = await watchTracks(
      trackIds: trackIds.toSet().toList(),
      limit: trackIds.length,
    ).first;
    final byId = {for (final row in rows) row.id: row};
    return [
      for (final id in trackIds)
        if (byId[id] != null) byId[id]!,
    ];
  }

  Future<Map<int, List<TrackCreditRef>>> _creditsFor(List<int> trackIds) async {
    if (trackIds.isEmpty) return const {};
    final placeholders = List.filled(trackIds.length, '?').join(',');
    final rows = await db.customSelect(
      '''
      SELECT tc.track_id AS track_id, tc.role AS role,
             tc.credited_as AS credited_as,
             ar.id AS artist_id, ar.name AS name
      FROM track_credits tc
      JOIN artists ar ON ar.id = tc.artist_id
      WHERE tc.track_id IN ($placeholders)
      ORDER BY tc.track_id, tc.sort_order, tc.id
      ''',
      variables: [for (final id in trackIds) Variable(id)],
    ).get();

    final result = <int, List<TrackCreditRef>>{};
    for (final row in rows) {
      (result[row.read<int>('track_id')] ??= []).add(TrackCreditRef(
        artistId: row.read<int>('artist_id'),
        name: row.read<String>('name'),
        role: row.read<String>('role'),
        creditedAs: row.read<String?>('credited_as'),
      ));
    }
    return result;
  }

  // ----------------------------------------------------------------- artists

  /// Watches the artists and groups list.
  ///
  /// [ids] restricts the result, for the same reason as [watchAlbums].
  Stream<List<ArtistCard>> watchArtists({
    LibrarySort sort = LibrarySort.nameAscending,
    bool groupsOnly = false,
    bool withTracksOnly = true,
    List<int>? ids,
  }) {
    if (ids != null && ids.isEmpty) return Stream.value(const []);
    final filters = <String>[
      if (ids != null) 'a.id IN (${ids.join(',')})',
    ];
    if (groupsOnly) filters.add("a.kind IN ('group', 'orchestra')");
    if (withTracksOnly) {
      // Credited on a song, or playing a character that is: somebody who is
      // known only as a voice has songs, and the count beside them says so.
      filters.add('EXISTS (SELECT 1 FROM v_artist_tracks vt '
          'WHERE vt.artist_id = a.id)');
    }

    final order = switch (sort) {
      LibrarySort.nameDescending => 'name_order(a.sort_name, a.name) DESC, a.name DESC',
      LibrarySort.trackCount => 'track_count DESC, name_order(a.sort_name, a.name)',
      LibrarySort.recentlyAdded => 'a.created_at DESC',
      LibrarySort.random => 'RANDOM()',
      _ => 'name_order(a.sort_name, a.name), a.name',
    };

    return db.customSelect(
      '''
      SELECT
        a.id AS id, a.name AS name, a.kind AS kind,
        a.disambiguation AS disambiguation,
        a.is_favorite AS is_favorite, a.is_hidden AS is_hidden,
        name_order(a.sort_name, a.name) AS sort_key, a.created_at AS added_at,
        im.stored_path AS image_path,
        -- The songs on their page: their own and those of the characters they
        -- play, each once.
        (SELECT COUNT(*) FROM v_artist_tracks vt
          WHERE vt.artist_id = a.id) AS track_count,
        -- The releases on their page, which is what the Releases row lists.
        (SELECT COUNT(*) FROM v_artist_albums va
          WHERE va.artist_id = a.id) AS album_count,
        COALESCE((SELECT group_concat(al.alias, x'1F')
                    FROM artist_aliases al WHERE al.artist_id = a.id), '')
          AS aliases,
        COALESCE((SELECT group_concat(g.name, x'1F')
                    FROM artist_tags at JOIN tags g ON g.id = at.tag_id
                   WHERE at.artist_id = a.id), '') AS tags,
        (SELECT COUNT(*) FROM artist_memberships m WHERE m.group_id = a.id)
          AS member_count,
        (SELECT COUNT(*) FROM artist_memberships m WHERE m.member_id = a.id)
          AS group_count,
        (SELECT COUNT(*) FROM character_voices cv WHERE cv.actor_id = a.id)
          AS role_count
      FROM artists a
      LEFT JOIN images im ON im.id = a.image_id
      ${filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}'}
      ORDER BY $order
      ''',
      readsFrom: {
        db.artists,
        db.trackCredits,
        db.tracks,
        db.artistAliases,
        db.artistTags,
        db.tags,
        db.artistMemberships,
        db.images,
        // The counts and the filter read who plays whom, and the release count
        // reads whose album an album is.
        db.characterVoices,
        db.albums,
      },
    ).watch().map((rows) => [
          for (final row in rows)
            ArtistCard(
              id: row.read<int>('id'),
              name: row.read<String>('name'),
              kind: row.read<String>('kind'),
              disambiguation: row.read<String?>('disambiguation'),
              trackCount: row.read<int>('track_count'),
              albumCount: row.read<int>('album_count'),
              imagePath: row.read<String?>('image_path'),
              // Unit separator, not a comma: names contain commas, and a
              // filter matching half of one is worse than not matching.
              aliases: _split(row.read<String>('aliases')),
              tags: _split(row.read<String>('tags')),
              memberCount: row.read<int>('member_count'),
              groupCount: row.read<int>('group_count'),
              roleCount: row.read<int>('role_count'),
              isFavorite: row.read<int>('is_favorite') == 1,
              isHidden: row.read<int>('is_hidden') == 1,
              sortKey: row.read<String?>('sort_key'),
              addedAt: row.read<DateTime?>('added_at'),
            ),
        ]);
  }

  /// Albums an artist appears on, in any role: the ones they are the album
  /// artist of, the ones they are credited on, and -- for somebody who plays
  /// fictional characters -- the ones the characters are on. A character's own
  /// list is its own albums and never its voice's. `v_artist_albums` decides
  /// which, the same way `v_artist_tracks` decides the songs.
  /// A group's members, for the Members row on its page.
  Stream<List<MemberRef>> watchMembers(int groupId) =>
      _watchMemberships(groupId, ofGroup: true);

  /// The groups an artist is in, for the "Member of" chips on their page.
  Stream<List<MemberRef>> watchGroupsOf(int memberId) =>
      _watchMemberships(memberId, ofGroup: false);

  Stream<List<MemberRef>> _watchMemberships(
    int artistId, {
    required bool ofGroup,
  }) {
    // One table read in either direction: from a group it gives the members,
    // from a member the groups.
    final self = ofGroup ? 'group_id' : 'member_id';
    final other = ofGroup ? 'member_id' : 'group_id';
    return db.customSelect(
      '''
      SELECT a.id AS id, a.name AS name, a.kind AS kind,
             im.stored_path AS image_path, m.role AS role,
             (SELECT COUNT(*) FROM v_artist_tracks vt
               WHERE vt.artist_id = a.id) AS track_count
      FROM artist_memberships m
      JOIN artists a ON a.id = m.$other
      LEFT JOIN images im ON im.id = a.image_id
      WHERE m.$self = ?1
      ORDER BY m.sort_order, name_order(a.sort_name, a.name), a.name
      ''',
      variables: [Variable(artistId)],
      readsFrom: {
        db.artistMemberships,
        db.artists,
        db.images,
        db.trackCredits,
        db.tracks,
        db.characterVoices,
      },
    ).watch().map((rows) => [
          for (final row in rows)
            MemberRef(
              id: row.read<int>('id'),
              name: row.read<String>('name'),
              kind: row.read<String>('kind'),
              imagePath: row.read<String?>('image_path'),
              role: row.read<String?>('role'),
              trackCount: row.read<int>('track_count'),
            ),
        ]);
  }

  Stream<List<AlbumCard>> watchArtistAlbums(int artistId) {
    return db.customSelect(
      '''
      SELECT DISTINCT
        al.id AS id, al.title AS title, al.release_year AS release_year,
        al.is_various_artists AS is_various_artists,
        al.is_favorite AS is_favorite,
        ar.id AS artist_id, ar.name AS artist_name,
        ai.stored_path AS image_path,
        (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id) AS track_count,
        (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id
          AND EXISTS (SELECT 1 FROM media_files mf
                       WHERE mf.track_id = t.id AND mf.status = 'present'))
          AS present_track_count,
        EXISTS (SELECT 1 FROM tracks t JOIN media_files mf ON mf.track_id = t.id
                 WHERE t.album_id = al.id AND mf.status = 'away') AS is_away,
        COALESCE((SELECT group_concat(aa.alias, x'1F') FROM album_aliases aa
                   WHERE aa.album_id = al.id), '')
          AS aliases,
        COALESCE((SELECT group_concat(aal.alias, x'1F') FROM artist_aliases aal
                   WHERE aal.artist_id = al.album_artist_id), '')
          AS artist_aliases,
        (SELECT COALESCE(SUM(t.duration_ms), 0) FROM tracks t
          WHERE t.album_id = al.id) AS total_ms
      FROM albums al
      LEFT JOIN artists ar ON ar.id = al.album_artist_id
      $_albumArtJoin
      WHERE al.id IN (SELECT va.album_id FROM v_artist_albums va
                       WHERE va.artist_id = ?)
      ORDER BY al.release_year DESC, name_order(al.sort_title, al.title)
      ''',
      variables: [Variable(artistId)],
      readsFrom: {
        db.albums,
        db.albumAliases,
        db.artists,
        db.artistAliases,
        db.tracks,
        db.trackCredits,
        db.images,
        db.mediaFiles,
        // Who plays whom decides whose releases these are.
        db.characterVoices,
      },
    ).watch().map((rows) => [
          for (final row in rows)
            AlbumCard(
              id: row.read<int>('id'),
              title: row.read<String>('title'),
              artistName:
                  row.read<String?>('artist_name') ?? tr('Various Artists'),
              artistId: row.read<int?>('artist_id'),
              trackCount: row.read<int>('track_count'),
              imagePath: row.read<String?>('image_path'),
              releaseYear: row.read<int?>('release_year'),
              isVariousArtists: row.read<int>('is_various_artists') == 1,
              isFavorite: row.read<int>('is_favorite') == 1,
              totalDurationMs: row.read<int>('total_ms'),
              isMissing: row.read<int>('track_count') > 0 &&
                  row.read<int>('present_track_count') == 0 &&
                  !row.read<bool>('is_away'),
                  isAway: row.read<int>('present_track_count') == 0 && row.read<bool>('is_away'),
              aliases: _split(row.read<String>('aliases')),
              artistAliases: _split(row.read<String>('artist_aliases')),
            ),
        ]);
  }

  // -------------------------------------------------------------------- tags

  // ---------------------------------------------------------------- playback

  /// Resolves the file to play for a track.
  ///
  /// When several files hold the same song, lossless wins, then the highest
  /// bitrate. A missing file is skipped, so an unplugged drive falls back to
  /// another copy rather than failing.
  Future<PlayableTrack?> playable(int trackId) async {
    final row = await db.customSelect(
      '''
      SELECT
        t.id AS track_id, t.title AS title,
        COALESCE(t.duration_ms, mf.duration_ms, 0) AS duration_ms,
        t.album_id AS album_id, alb.title AS album_title,
        ti.stored_path AS image_path,
        lf.path AS folder_path, mf.relative_path AS relative_path,
        mf.replay_gain_db AS replay_gain_db, mf.lossless AS lossless,
        mf.codec AS codec, mf.bitrate AS bitrate, mf.sample_rate AS sample_rate,
        (SELECT group_concat(ar.name, ', ') FROM track_credits tc
          JOIN artists ar ON ar.id = tc.artist_id
         WHERE tc.track_id = t.id AND tc.role = 'mainArtist') AS artist_line
      FROM tracks t
      JOIN media_files mf ON mf.track_id = t.id
      JOIN library_folders lf ON lf.id = mf.folder_id
      LEFT JOIN albums alb ON alb.id = t.album_id
      LEFT JOIN v_track_artwork vt ON vt.track_id = t.id
      LEFT JOIN images ti ON ti.id = vt.image_id
      WHERE t.id = ? AND mf.status = 'present'
      ORDER BY
        CASE WHEN t.preferred_file_id = mf.id THEN 0 ELSE 1 END,
        mf.lossless DESC,
        COALESCE(mf.bitrate, 0) DESC
      LIMIT 1
      ''',
      variables: [Variable(trackId)],
    ).getSingleOrNull();
    if (row == null) return null;

    final folder = row.read<String>('folder_path');
    final relative = row.read<String>('relative_path');

    return PlayableTrack(
      trackId: row.read<int>('track_id'),
      // Relative paths are stored with forward slashes; Windows accepts them.
      filePath: '$folder/$relative',
      title: row.read<String>('title'),
      artistLine: row.read<String?>('artist_line') ?? tr('Unknown artist'),
      durationMs: row.read<int>('duration_ms'),
      albumId: row.read<int?>('album_id'),
      albumTitle: row.read<String?>('album_title'),
      imagePath: row.read<String?>('image_path'),
      replayGainDb: row.read<double?>('replay_gain_db'),
      lossless: row.read<int>('lossless') == 1,
      codec: row.read<String?>('codec'),
      bitrate: row.read<int?>('bitrate'),
      sampleRate: row.read<int?>('sample_rate'),
    );
  }

  // ------------------------------------------------------------------ counts

  /// Headline counts for the settings and empty states.
  Future<LibraryCounts> counts() async {
    final row = await db.customSelect('''
      SELECT
        (SELECT COUNT(*) FROM tracks) AS tracks,
        (SELECT COUNT(*) FROM albums) AS albums,
        (SELECT COUNT(*) FROM artists
          WHERE EXISTS (SELECT 1 FROM v_artist_tracks vt
                         WHERE vt.artist_id = artists.id)) AS artists,
        (SELECT COUNT(*) FROM tags) AS tags,
        (SELECT COUNT(*) FROM playlists) AS playlists,
        (SELECT COUNT(*) FROM media_files WHERE status <> 'away') AS files,
        (SELECT COUNT(*) FROM media_files WHERE status = 'missing')
          AS missing_files,
        (SELECT COUNT(*) FROM pending_credits WHERE resolved_at IS NULL)
          AS pending_credits,
        (SELECT COALESCE(SUM(duration_ms), 0) FROM tracks) AS total_ms
    ''').getSingle();

    return LibraryCounts(
      tracks: row.read<int>('tracks'),
      albums: row.read<int>('albums'),
      artists: row.read<int>('artists'),
      tags: row.read<int>('tags'),
      playlists: row.read<int>('playlists'),
      files: row.read<int>('files'),
      missingFiles: row.read<int>('missing_files'),
      pendingCredits: row.read<int>('pending_credits'),
      totalDurationMs: row.read<int>('total_ms'),
    );
  }
}

/// Headline library statistics.
class LibraryCounts {
  const LibraryCounts({
    required this.tracks,
    required this.albums,
    required this.artists,
    required this.tags,
    required this.playlists,
    required this.files,
    required this.missingFiles,
    required this.pendingCredits,
    required this.totalDurationMs,
  });

  final int tracks;
  final int albums;
  final int artists;
  final int tags;
  final int playlists;
  final int files;
  final int missingFiles;
  final int pendingCredits;
  final int totalDurationMs;

  Duration get totalDuration => Duration(milliseconds: totalDurationMs);
  bool get isEmpty => tracks == 0;

  static const empty = LibraryCounts(
    tracks: 0,
    albums: 0,
    artists: 0,
    tags: 0,
    playlists: 0,
    files: 0,
    missingFiles: 0,
    pendingCredits: 0,
    totalDurationMs: 0,
  );
}
