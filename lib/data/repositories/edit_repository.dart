import 'dart:io';

import 'package:drift/drift.dart';

import '../../domain/models/library_views.dart' show ArtistRef;
import '../../domain/text/normalize.dart';
import '../db/database.dart';
import '../../services/art/art_store.dart';
import '../indexer/catalog_writer.dart';
import '../indexer/search_indexer.dart';

/// An alternative name for an artist, album or track.
class AliasRow {
  const AliasRow({
    required this.id,
    required this.alias,
    required this.kind,
    this.locale,
  });

  final int id;
  final String alias;
  final AliasKind kind;
  final String? locale;
}

/// An outward link on an artist.
class LinkRow {
  const LinkRow({
    required this.id,
    required this.url,
    required this.kind,
    this.label,
  });

  final int id;
  final String url;
  final LinkKind kind;
  final String? label;
}

/// One side of a group membership, from whichever side is being looked at.
class MembershipRow {
  const MembershipRow({
    required this.id,
    required this.artistId,
    required this.name,
    required this.kind,
    this.role,
    this.trackCount = 0,
  });

  /// Row id in `artist_memberships`, so a specific membership can be removed.
  final int id;

  /// The other artist: the member when read from a group, the group when read
  /// from a member.
  final int artistId;

  final String name;
  final ArtistKind kind;
  final String? role;
  final int trackCount;
}

/// Everything the artist editor needs, in one shape.
class ArtistEdit {
  const ArtistEdit({
    required this.id,
    required this.name,
    required this.kind,
    required this.neverSplit,
    required this.isVerified,
    required this.trackCount,
    required this.aliases,
    required this.members,
    required this.memberOf,
    this.voices = const [],
    this.copyrightId,
    this.copyrightName,
    this.sortName,
    this.disambiguation,
    this.description,
    this.imagePath,
  });

  final int id;
  final String name;
  final ArtistKind kind;

  /// For a character: the real artists who play them, in the order added.
  final List<ArtistRef> voices;

  /// For a character: the franchise they belong to. Kept on the row when the
  /// kind is changed away from character, but only meaningful for one.
  final int? copyrightId;
  final String? copyrightName;

  /// Whether the credit splitter must leave this name alone.
  final bool neverSplit;

  /// Whether a person has looked at this row. Verified rows survive a rescan.
  final bool isVerified;

  final int trackCount;
  final List<AliasRow> aliases;

  /// Artists in this group.
  final List<MembershipRow> members;

  /// Groups this artist belongs to.
  final List<MembershipRow> memberOf;

  final String? sortName;
  final String? disambiguation;
  final String? description;
  final String? imagePath;

  bool get isGroup =>
      kind == ArtistKind.group || kind == ArtistKind.orchestra;
}

/// Everything the album editor needs.
class AlbumEdit {
  const AlbumEdit({
    required this.id,
    required this.title,
    required this.isVariousArtists,
    required this.isVerified,
    required this.trackCount,
    required this.aliases,
    this.sortTitle,
    this.releaseYear,
    this.albumArtistId,
    this.albumArtistName,
    this.copyrightId,
    this.copyrightName,
    this.imagePath,
  });

  final int id;
  final String title;
  final bool isVariousArtists;
  final bool isVerified;
  final int trackCount;
  final List<AliasRow> aliases;
  final String? sortTitle;
  final int? releaseYear;
  final int? albumArtistId;
  final String? albumArtistName;

  /// The franchise the album was filed under, if it was.
  final int? copyrightId;
  final String? copyrightName;
  final String? imagePath;
}

/// One credit on a track, as the editor manipulates it.
class CreditEdit {
  const CreditEdit({
    required this.artistId,
    required this.name,
    required this.role,
    this.creditedAs,
  });

  final int artistId;
  final String name;
  final CreditRole role;

  /// How this artist was spelled on this particular track.
  final String? creditedAs;

  CreditEdit withRole(CreditRole role) => CreditEdit(
        artistId: artistId,
        name: name,
        role: role,
        creditedAs: creditedAs,
      );
}

/// Everything the track editor needs.
class TrackEdit {
  const TrackEdit({
    required this.id,
    required this.title,
    required this.isVerified,
    required this.credits,
    required this.aliases,
    this.sortTitle,
    this.trackNo,
    this.discNo,
    this.releaseYear,
    this.albumId,
    this.albumTitle,
    this.copyrightId,
    this.copyrightName,
    this.albumCopyrightName,
    this.imagePath,
    this.subjects = const [],
  });

  final int id;
  final String title;
  final bool isVerified;
  final List<CreditEdit> credits;

  /// Who the song is about ("theme of"), in order: never a credit.
  final List<ArtistRef> subjects;
  final List<AliasRow> aliases;
  final String? sortTitle;
  final int? trackNo;
  final int? discNo;
  final int? releaseYear;
  final int? albumId;
  final String? albumTitle;

  /// The franchise this song was filed under itself. Null for a song that
  /// follows its album, which is nearly all of them.
  final int? copyrightId;
  final String? copyrightName;

  /// The franchise of its album, which the song follows while it has none of its
  /// own -- so the editor can say where an unfiled song already is.
  final String? albumCopyrightName;
  final String? imagePath;
}

/// Which stage actually supplies a track's picture.
///
/// Matches `v_track_artwork`'s own fallback order exactly (see
/// database.dart): a track's own picture wins, then its album's, then
/// whichever artist stands in for that step (see
/// [TrackArtworkChain.artistImagePath]'s own doc).
enum ArtworkStage { track, album, artist, none }

/// Every stage of a track's own artwork fallback, raw -- each stage's own
/// picture, not the one the track ends up showing -- so a UI can say which
/// stage actually won rather than only what the result looks like.
class TrackArtworkChain {
  const TrackArtworkChain({
    this.trackImagePath,
    this.albumId,
    this.albumTitle,
    this.albumImagePath,
    this.artistId,
    this.artistName,
    this.artistImagePath,
  });

  final String? trackImagePath;

  final int? albumId;
  final String? albumTitle;
  final String? albumImagePath;

  /// The artist behind the third and fourth links of the chain, collapsed
  /// into one: the album's own assigned artist if it has a picture, else the
  /// track's own main-credited artist. The two are the same person for an
  /// ordinary single-artist album; they differ on a various-artists one,
  /// where this follows whichever the app would actually fall back to.
  final int? artistId;
  final String? artistName;
  final String? artistImagePath;

  ArtworkStage get resolvedStage {
    if (trackImagePath != null) return ArtworkStage.track;
    if (albumImagePath != null) return ArtworkStage.album;
    if (artistImagePath != null) return ArtworkStage.artist;
    return ArtworkStage.none;
  }
}

/// What a picture can be set on.
enum PictureTable { artist, album, track, playlist, copyright, part }

/// Reads and writes the corrections a person makes by hand.
///
/// Every write here marks its row verified, which is what stops the next scan
/// from quietly undoing the work: the indexer treats verified rows and
/// user-sourced credits as authoritative.
class EditRepository {
  EditRepository({
    required this.db,
    required this.searchIndexer,
    required this.artStore,
  });

  final MarmeladeDatabase db;
  final SearchIndexer searchIndexer;
  final ArtStore artStore;

  // ------------------------------------------------------------------ reading

  /// Watches one artist and everything attached to it.
  Stream<ArtistEdit?> watchArtist(int artistId) {
    // A single stream over every table the editor shows, so adding an alias or
    // a member refreshes the page without anyone having to remember to.
    return db
        .customSelect(
          '''
      SELECT
        a.id AS id, a.name AS name, a.sort_name AS sort_name, a.kind AS kind,
        a.disambiguation AS disambiguation, a.description AS description,
        a.never_split AS never_split, a.is_verified AS is_verified,
        im.stored_path AS image_path,
        a.copyright_id AS copyright_id, c.name AS copyright_name,
        (SELECT COUNT(DISTINCT tc.track_id) FROM track_credits tc
          WHERE tc.artist_id = a.id) AS track_count
      FROM artists a
      LEFT JOIN images im ON im.id = a.image_id
      LEFT JOIN copyrights c ON c.id = a.copyright_id
      WHERE a.id = ?1
      ''',
          variables: [Variable(artistId)],
          readsFrom: {
            db.artists,
            db.images,
            db.trackCredits,
            db.artistAliases,
            db.artistLinks,
            db.artistMemberships,
            db.copyrights,
            db.characterVoices,
          },
        )
        .watchSingleOrNull()
        .asyncMap((row) async {
      if (row == null) return null;
      return ArtistEdit(
        id: row.read<int>('id'),
        name: row.read<String>('name'),
        sortName: row.read<String?>('sort_name'),
        kind: _artistKind(row.read<String>('kind')),
        disambiguation: row.read<String?>('disambiguation'),
        description: row.read<String?>('description'),
        neverSplit: row.read<int>('never_split') == 1,
        isVerified: row.read<int>('is_verified') == 1,
        imagePath: row.read<String?>('image_path'),
        trackCount: row.read<int>('track_count'),
        aliases: await _aliasesOf(artistId),
        members: await _membersOf(artistId),
        memberOf: await _groupsOf(artistId),
        voices: await _voicesOf(artistId),
        copyrightId: row.read<int?>('copyright_id'),
        copyrightName: row.read<String?>('copyright_name'),
      );
    });
  }

  /// The real artists who play a character, in the order they were added.
  Future<List<ArtistRef>> _voicesOf(int characterId) async {
    final rows = await db
        .customSelect(
          '''
      SELECT a.id AS id, a.name AS name, im.stored_path AS image_path
      FROM character_voices cv
      JOIN artists a ON a.id = cv.actor_id
      LEFT JOIN images im ON im.id = a.image_id
      WHERE cv.character_id = ?1
      ORDER BY cv.sort_order, cv.id
      ''',
          variables: [Variable(characterId)],
          readsFrom: {db.characterVoices, db.artists, db.images},
        )
        .get();
    return [
      for (final row in rows)
        ArtistRef(
          id: row.read<int>('id'),
          name: row.read<String>('name'),
          imagePath: row.read<String?>('image_path'),
        ),
    ];
  }

  Future<List<AliasRow>> _aliasesOf(int artistId) async {
    final rows = await db
        .customSelect(
          'SELECT id, alias, kind, locale FROM artist_aliases '
          'WHERE artist_id = ?1 ORDER BY alias',
          variables: [Variable(artistId)],
          readsFrom: {db.artistAliases},
        )
        .get();
    return [
      for (final row in rows)
        AliasRow(
          id: row.read<int>('id'),
          alias: row.read<String>('alias'),
          kind: AliasKind.values.firstWhere(
            (k) => k.name == row.read<String>('kind'),
            orElse: () => AliasKind.alias,
          ),
          locale: row.read<String?>('locale'),
        ),
    ];
  }

  Future<List<MembershipRow>> _membersOf(int groupId) =>
      _memberships(groupId, ofGroup: true);

  Future<List<MembershipRow>> _groupsOf(int memberId) =>
      _memberships(memberId, ofGroup: false);

  Future<List<MembershipRow>> _memberships(
    int artistId, {
    required bool ofGroup,
  }) async {
    // Reading a group gives its members; reading a member gives its groups.
    // Same table, opposite direction.
    final selfColumn = ofGroup ? 'group_id' : 'member_id';
    final otherColumn = ofGroup ? 'member_id' : 'group_id';

    final rows = await db
        .customSelect(
          '''
      SELECT m.id AS id, a.id AS artist_id, a.name AS name, a.kind AS kind,
             m.role AS role,
             (SELECT COUNT(DISTINCT tc.track_id) FROM track_credits tc
               WHERE tc.artist_id = a.id) AS track_count
      FROM artist_memberships m
      JOIN artists a ON a.id = m.$otherColumn
      WHERE m.$selfColumn = ?1
      ORDER BY m.sort_order, name_order(a.sort_name, a.name)
      ''',
          variables: [Variable(artistId)],
          readsFrom: {db.artistMemberships, db.artists, db.trackCredits},
        )
        .get();

    return [
      for (final row in rows)
        MembershipRow(
          id: row.read<int>('id'),
          artistId: row.read<int>('artist_id'),
          name: row.read<String>('name'),
          kind: _artistKind(row.read<String>('kind')),
          role: row.read<String?>('role'),
          trackCount: row.read<int>('track_count'),
        ),
    ];
  }

  static ArtistKind _artistKind(String name) => ArtistKind.values.firstWhere(
        (k) => k.name == name,
        orElse: () => ArtistKind.unknown,
      );

  /// Creates an artist and returns its id.
  ///
  /// For the pickers: needing an artist that does not exist yet is the normal
  /// case when correcting a credit, and leaving the editor to go and make one
  /// first loses whatever else was being typed.
  ///
  /// Verified from the start, because a name someone typed by hand is not a
  /// guess a rescan should overwrite.
  Future<int> createArtist(String name, {ArtistKind? kind}) async {
    final trimmed = name.trim();
    final id = await db.into(db.artists).insert(
          ArtistsCompanion.insert(
            name: trimmed,
            nameKey: normalizeKey(trimmed),
            kind: kind == null ? const Value.absent() : Value(kind),
            isVerified: const Value(true),
          ),
        );
    await searchIndexer.reindexEntity(SearchEntity.artist, id);
    return id;
  }

  /// Creates an album and returns its id.
  Future<int> createAlbum(String title, {int? albumArtistId}) async {
    final trimmed = title.trim();
    final id = await db.into(db.albums).insert(
          AlbumsCompanion.insert(
            title: trimmed,
            nameKey: normalizeKey(trimmed),
            albumArtistId: Value(albumArtistId),
            isVerified: const Value(true),
          ),
        );
    await searchIndexer.reindexEntity(SearchEntity.album, id);
    return id;
  }

  /// Albums whose title or alias matches [query], for pickers.
  Future<List<({int id, String title, String? artistName, int trackCount})>>
      findAlbums(String query, {Set<int> exclude = const {}}) async {
    final key = normalizeKey(query);
    if (key.isEmpty) return const [];

    final rows = await db
        .customSelect(
          '''
      SELECT DISTINCT al.id AS id, al.title AS title,
        ar.name AS artist_name,
        (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id) AS track_count
      FROM albums al
      LEFT JOIN artists ar ON ar.id = al.album_artist_id
      LEFT JOIN album_aliases aa ON aa.album_id = al.id
      WHERE al.name_key LIKE ?1 OR aa.alias_key LIKE ?1
      ORDER BY (al.name_key = ?2) DESC, track_count DESC, name_order(al.sort_title, al.title)
      LIMIT 30
      ''',
          variables: [Variable('%$key%'), Variable(key)],
          readsFrom: {db.albums, db.artists, db.albumAliases, db.tracks},
        )
        .get();

    return [
      for (final row in rows)
        if (!exclude.contains(row.read<int>('id')))
          (
            id: row.read<int>('id'),
            title: row.read<String>('title'),
            artistName: row.read<String?>('artist_name'),
            trackCount: row.read<int>('track_count'),
          ),
    ];
  }

  /// Moves a track onto an album, or off every album when [albumId] is null.
  ///
  /// Both albums are reindexed as well as the track: an album's searchable text
  /// includes its tracks, so leaving the old one alone would keep finding the
  /// track under an album it is no longer on.
  Future<void> setTrackAlbum(int trackId, int? albumId) async {
    final before = await db
        .customSelect(
          'SELECT album_id FROM tracks WHERE id = ?1',
          variables: [Variable(trackId)],
          readsFrom: {db.tracks},
        )
        .getSingleOrNull();

    await (db.update(db.tracks)..where((t) => t.id.equals(trackId))).write(
      TracksCompanion(
        albumId: Value(albumId),
        isVerified: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );

    await searchIndexer.reindexEntity(SearchEntity.track, trackId);
    final previous = before?.read<int?>('album_id');
    if (previous != null) {
      await searchIndexer.reindexEntity(SearchEntity.album, previous);
    }
    if (albumId != null) {
      await searchIndexer.reindexEntity(SearchEntity.album, albumId);
    }
  }

  /// The artists already credited on an album's own tracks, most-credited
  /// first, for the album-artist picker to offer before anything is typed.
  ///
  /// Who a release is by is nearly always somebody already on it, so an empty
  /// picker asks a question the library can mostly answer itself. `appearances`
  /// is how many of the album's tracks credit them, which is both the sort key
  /// and what makes the difference between the artist of the record and a
  /// guest on one song of it legible at a glance.
  ///
  /// Ties break towards whoever is ever a main artist rather than always
  /// featured: a guest on every track would otherwise outrank the act whose
  /// record it is.
  Future<List<({int id, String name, ArtistKind kind, int trackCount, int appearances})>>
      albumArtistSuggestions(int albumId, {Set<int> exclude = const {}}) async {
    final rows = await db
        .customSelect(
          '''
      SELECT a.id AS id, a.name AS name, a.kind AS kind,
        COUNT(DISTINCT tc.track_id) AS appearances,
        MAX(tc.role = 'mainArtist') AS ever_main,
        (SELECT COUNT(DISTINCT tc2.track_id) FROM track_credits tc2
          WHERE tc2.artist_id = a.id) AS track_count
      FROM track_credits tc
      JOIN tracks t ON t.id = tc.track_id
      JOIN artists a ON a.id = tc.artist_id
      WHERE t.album_id = ?1
      GROUP BY a.id
      ORDER BY appearances DESC, ever_main DESC, name_order(a.sort_name, a.name)
      ''',
          variables: [Variable(albumId)],
          readsFrom: {db.trackCredits, db.tracks, db.artists},
        )
        .get();

    return [
      for (final row in rows)
        if (!exclude.contains(row.read<int>('id')))
          (
            id: row.read<int>('id'),
            name: row.read<String>('name'),
            kind: _artistKind(row.read<String>('kind')),
            trackCount: row.read<int>('track_count'),
            appearances: row.read<int>('appearances'),
          ),
    ];
  }

  /// Artists whose name or alias matches [query], for pickers.
  ///
  /// Excludes [exclude] so a group cannot be offered as its own member.
  Future<List<({int id, String name, ArtistKind kind, int trackCount})>>
      findArtists(String query, {Set<int> exclude = const {}}) async {
    final key = normalizeKey(query);
    if (key.isEmpty) return const [];

    final rows = await db
        .customSelect(
          '''
      SELECT DISTINCT a.id AS id, a.name AS name, a.kind AS kind,
        (SELECT COUNT(DISTINCT tc.track_id) FROM track_credits tc
          WHERE tc.artist_id = a.id) AS track_count
      FROM artists a
      LEFT JOIN artist_aliases al ON al.artist_id = a.id
      WHERE a.name_key LIKE ?1 OR al.alias_key LIKE ?1
      ORDER BY (a.name_key = ?2) DESC, track_count DESC, name_order(a.sort_name, a.name)
      LIMIT 30
      ''',
          variables: [Variable('%$key%'), Variable(key)],
          readsFrom: {db.artists, db.artistAliases, db.trackCredits},
        )
        .get();

    return [
      for (final row in rows)
        if (!exclude.contains(row.read<int>('id')))
          (
            id: row.read<int>('id'),
            name: row.read<String>('name'),
            kind: _artistKind(row.read<String>('kind')),
            trackCount: row.read<int>('track_count'),
          ),
    ];
  }


  /// Watches one album.
  Stream<AlbumEdit?> watchAlbum(int albumId) {
    return db
        .customSelect(
          '''
      SELECT
        al.id AS id, al.title AS title, al.sort_title AS sort_title,
        al.release_year AS release_year, al.album_artist_id AS album_artist_id,
        al.is_various_artists AS is_various_artists,
        al.is_verified AS is_verified,
        ar.name AS album_artist_name,
        al.copyright_id AS copyright_id, cp.name AS copyright_name,
        im.stored_path AS image_path,
        (SELECT COUNT(*) FROM tracks t WHERE t.album_id = al.id) AS track_count
      FROM albums al
      LEFT JOIN artists ar ON ar.id = al.album_artist_id
      LEFT JOIN copyrights cp ON cp.id = al.copyright_id
      LEFT JOIN v_album_artwork va ON va.album_id = al.id
      LEFT JOIN images im ON im.id = va.image_id
      WHERE al.id = ?1
      ''',
          variables: [Variable(albumId)],
          readsFrom: {
            db.albums,
            db.artists,
            db.copyrights,
            db.images,
            db.tracks,
            db.albumAliases,
          },
        )
        .watchSingleOrNull()
        .asyncMap((row) async {
      if (row == null) return null;
      return AlbumEdit(
        id: row.read<int>('id'),
        title: row.read<String>('title'),
        sortTitle: row.read<String?>('sort_title'),
        releaseYear: row.read<int?>('release_year'),
        albumArtistId: row.read<int?>('album_artist_id'),
        albumArtistName: row.read<String?>('album_artist_name'),
        copyrightId: row.read<int?>('copyright_id'),
        copyrightName: row.read<String?>('copyright_name'),
        isVariousArtists: row.read<int>('is_various_artists') == 1,
        isVerified: row.read<int>('is_verified') == 1,
        trackCount: row.read<int>('track_count'),
        imagePath: row.read<String?>('image_path'),
        aliases: await _aliasesFrom('album_aliases', 'album_id', albumId),
      );
    });
  }

  /// Watches one track and its credits.
  Stream<TrackEdit?> watchTrack(int trackId) {
    return db
        .customSelect(
          '''
      SELECT
        t.id AS id, t.title AS title, t.sort_title AS sort_title,
        t.track_no AS track_no, t.disc_no AS disc_no,
        t.release_year AS release_year, t.album_id AS album_id,
        t.is_verified AS is_verified,
        alb.title AS album_title,
        t.copyright_id AS copyright_id, cp.name AS copyright_name,
        acp.name AS album_copyright_name,
        im.stored_path AS image_path
      FROM tracks t
      LEFT JOIN albums alb ON alb.id = t.album_id
      LEFT JOIN copyrights cp ON cp.id = t.copyright_id
      LEFT JOIN copyrights acp ON acp.id = alb.copyright_id
      LEFT JOIN v_track_artwork vt ON vt.track_id = t.id
      LEFT JOIN images im ON im.id = vt.image_id
      WHERE t.id = ?1
      ''',
          variables: [Variable(trackId)],
          readsFrom: {
            db.tracks,
            db.albums,
            db.copyrights,
            db.images,
            db.trackCredits,
            db.trackAliases,
            db.trackSubjects,
            db.artists,
          },
        )
        .watchSingleOrNull()
        .asyncMap((row) async {
      if (row == null) return null;
      return TrackEdit(
        id: row.read<int>('id'),
        title: row.read<String>('title'),
        sortTitle: row.read<String?>('sort_title'),
        trackNo: row.read<int?>('track_no'),
        discNo: row.read<int?>('disc_no'),
        releaseYear: row.read<int?>('release_year'),
        albumId: row.read<int?>('album_id'),
        albumTitle: row.read<String?>('album_title'),
        copyrightId: row.read<int?>('copyright_id'),
        copyrightName: row.read<String?>('copyright_name'),
        albumCopyrightName: row.read<String?>('album_copyright_name'),
        isVerified: row.read<int>('is_verified') == 1,
        imagePath: row.read<String?>('image_path'),
        credits: await _creditsOf(trackId),
        aliases: await _aliasesFrom('track_aliases', 'track_id', trackId),
        subjects: await subjectsOf(trackId),
      );
    });
  }

  /// Every raw stage of a track's own artwork fallback. See
  /// [TrackArtworkChain] and `v_track_artwork` in database.dart, whose
  /// COALESCE order this mirrors exactly, one column per stage instead of
  /// collapsing straight to the final picture.
  Stream<TrackArtworkChain?> watchTrackArtworkChain(int trackId) {
    return db
        .customSelect(
          '''
      SELECT
        ti.stored_path AS track_image_path,
        alb.id AS album_id, alb.title AS album_title,
        ali.stored_path AS album_image_path,
        COALESCE(aa.id, ma.id) AS artist_id,
        COALESCE(aa.name, ma.name) AS artist_name,
        COALESCE(aai.stored_path, mai.stored_path) AS artist_image_path
      FROM tracks t
      LEFT JOIN images ti ON ti.id = t.image_id
      LEFT JOIN albums alb ON alb.id = t.album_id
      LEFT JOIN images ali ON ali.id = alb.image_id
      LEFT JOIN artists aa ON aa.id = alb.album_artist_id
      LEFT JOIN images aai ON aai.id = aa.image_id
      LEFT JOIN artists ma ON ma.id = (
        SELECT tc.artist_id FROM track_credits tc
         WHERE tc.track_id = t.id AND tc.role = 'mainArtist'
         ORDER BY tc.sort_order, tc.id LIMIT 1
      )
      LEFT JOIN images mai ON mai.id = ma.image_id
      WHERE t.id = ?1
      ''',
          variables: [Variable(trackId)],
          readsFrom: {
            db.tracks,
            db.albums,
            db.artists,
            db.images,
            db.trackCredits,
          },
        )
        .watchSingleOrNull()
        .map((row) {
      if (row == null) return null;
      return TrackArtworkChain(
        trackImagePath: row.read<String?>('track_image_path'),
        albumId: row.read<int?>('album_id'),
        albumTitle: row.read<String?>('album_title'),
        albumImagePath: row.read<String?>('album_image_path'),
        artistId: row.read<int?>('artist_id'),
        artistName: row.read<String?>('artist_name'),
        artistImagePath: row.read<String?>('artist_image_path'),
      );
    });
  }

  Future<List<CreditEdit>> _creditsOf(int trackId) async {
    final rows = await db
        .customSelect(
          'SELECT tc.artist_id AS artist_id, a.name AS name, tc.role AS role, '
          'tc.credited_as AS credited_as FROM track_credits tc '
          'JOIN artists a ON a.id = tc.artist_id '
          'WHERE tc.track_id = ?1 ORDER BY tc.sort_order, tc.id',
          variables: [Variable(trackId)],
          readsFrom: {db.trackCredits, db.artists},
        )
        .get();
    return [
      for (final row in rows)
        CreditEdit(
          artistId: row.read<int>('artist_id'),
          name: row.read<String>('name'),
          role: CreditRole.values.firstWhere(
            (r) => r.name == row.read<String>('role'),
            orElse: () => CreditRole.mainArtist,
          ),
          creditedAs: row.read<String?>('credited_as'),
        ),
    ];
  }

  // ------------------------------------------------------------------ artists

  /// Saves the artist's own fields.
  Future<void> saveArtist(
    int artistId, {
    required String name,
    String? sortName,
    ArtistKind? kind,
    String? disambiguation,
    String? description,
    bool? neverSplit,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;

    final key = normalizeKey(trimmed);
    var renamed = false;
    // Together, so that a rename is never saved without the name it replaced
    // having been kept: that is what lets a scan go on finding the artist.
    await db.transaction(() async {
      final before = await (db.select(db.artists)
            ..where((t) => t.id.equals(artistId)))
          .getSingleOrNull();
      renamed = before != null && before.name != trimmed;

      await (db.update(db.artists)..where((t) => t.id.equals(artistId))).write(
        ArtistsCompanion(
          name: Value(trimmed),
          // The key is what a file's artist is matched against, so it moves
          // with the name. The name it moves away from is kept below, because
          // the files still say it.
          nameKey: Value(key),
          sortName: Value(_orNull(sortName)),
          kind: kind == null ? const Value.absent() : Value(kind),
          disambiguation: Value(_orNull(disambiguation)),
          description: Value(_orNull(description)),
          neverSplit:
              neverSplit == null ? const Value.absent() : Value(neverSplit),
          // Touched by hand, so a rescan leaves it alone from here on.
          isVerified: const Value(true),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

      if (before != null) await _keepFormerName(artistId, before.name, key);
    });
    await searchIndexer.reindexEntity(SearchEntity.artist, artistId);
    // A character's name is in its franchise's text and in its voices', and a
    // voice's name in the character's: a rename or a change of kind reaches them.
    await searchIndexer.reindexArtistNeighbours(artistId);
    // And a track's text names everyone credited on it, an album's its album
    // artist: the new name has to reach those too, or searching it finds the
    // artist and none of their songs until the next scan. Only for a new name --
    // saving a description should not read through a few thousand songs.
    if (renamed) await searchIndexer.reindexWorkOf([artistId]);
  }

  /// Keeps the name an artist had as one of their other names.
  ///
  /// The files still say it. Renaming an artist changes the library and nothing
  /// in the files, so without this the next scan to read one of them would find
  /// nobody called that, make a new artist, move the credits to them and leave
  /// this one with nothing. Kept, a scan finds the artist by what its files say.
  ///
  /// The old name then resolves to this artist exactly, the way the first rule
  /// of the credit resolver has it for any name an artist is known by -- so a
  /// name that was one artist stays one, and is not split when it turns up again.
  ///
  /// A name that is only the same name written differently -- other case, other
  /// punctuation -- is found already, and is not listed as another; and one that
  /// folds to nothing has no key to find anybody by. A name the artist has just
  /// been given back is no longer an *other* name, so it is not listed twice.
  Future<void> _keepFormerName(
    int artistId,
    String formerName,
    String newKey,
  ) async {
    final formerKey = normalizeKey(formerName);
    if (formerKey == newKey) return;

    await (db.delete(db.artistAliases)
          ..where((a) => a.artistId.equals(artistId) & a.aliasKey.equals(newKey)))
        .go();
    if (formerKey.isEmpty) return;

    await db.into(db.artistAliases).insert(
          ArtistAliasesCompanion.insert(
            artistId: artistId,
            alias: formerName,
            aliasKey: formerKey,
            kind: const Value(AliasKind.formerName),
            source: const Value(DataSource.user),
          ),
          // The unique key is (artist_id, alias_key): a name that is already
          // there, added by hand and perhaps given a kind, is left as it was.
          mode: InsertMode.insertOrIgnore,
        );
  }

  static String? _orNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// Adds an alternative name, ignoring one that is already there.
  Future<void> addArtistAlias(
    int artistId,
    String alias, {
    AliasKind kind = AliasKind.alias,
    String? locale,
  }) async {
    final trimmed = alias.trim();
    if (trimmed.isEmpty) return;

    await db.into(db.artistAliases).insert(
          ArtistAliasesCompanion.insert(
            artistId: artistId,
            alias: trimmed,
            aliasKey: normalizeKey(trimmed),
            kind: Value(kind),
            locale: Value(_orNull(locale)),
            source: const Value(DataSource.user),
          ),
          // The unique key is (artist_id, alias_key), so insertOnConflictUpdate
          // would resolve on the primary key instead and throw.
          mode: InsertMode.insertOrIgnore,
        );
    await searchIndexer.reindexEntity(SearchEntity.artist, artistId);
  }

  /// Rewrites one of an artist's other names where it stands: what it says and
  /// what kind of name it is.
  ///
  /// In place, rather than remove-and-add, so that it is the same row afterwards
  /// -- the editor is holding that row open, and a name that changed its
  /// spelling is still the same name.
  ///
  /// Nothing happens for a name with nothing in it, or for one that is gone.
  ///
  /// An artist has one row for any name that folds to the same key, which is what
  /// the unique key (artist_id, alias_key) says. So when what was typed is a name
  /// the artist already has under another row -- "Pinokiopii" typed over
  /// "ぴのきおぴー" while "pinokiopii" is there -- the other row is the one that
  /// goes: the person edited *this* one, and what they chose for it, kind
  /// included, is what they meant to be left with.
  Future<void> updateArtistAlias(
    int aliasId, {
    required String alias,
    required AliasKind kind,
  }) async {
    final trimmed = alias.trim();
    if (trimmed.isEmpty) return;
    final key = normalizeKey(trimmed);

    int? artistId;
    await db.transaction(() async {
      final row = await (db.select(db.artistAliases)
            ..where((t) => t.id.equals(aliasId)))
          .getSingleOrNull();
      if (row == null) return;
      artistId = row.artistId;

      await (db.delete(db.artistAliases)
            ..where((t) =>
                t.artistId.equals(row.artistId) &
                t.aliasKey.equals(key) &
                t.id.equals(aliasId).not()))
          .go();
      await (db.update(db.artistAliases)..where((t) => t.id.equals(aliasId)))
          .write(
        ArtistAliasesCompanion(
          alias: Value(trimmed),
          aliasKey: Value(key),
          kind: Value(kind),
          // Touched by hand, whoever wrote it first.
          source: const Value(DataSource.user),
        ),
      );
    });
    if (artistId != null) {
      await searchIndexer.reindexEntity(SearchEntity.artist, artistId!);
    }
  }

  Future<void> removeArtistAlias(int aliasId) async {
    final artistId = await _scalar(
      'SELECT artist_id FROM artist_aliases WHERE id = ?1',
      aliasId,
    );
    await (db.delete(db.artistAliases)..where((t) => t.id.equals(aliasId))).go();
    if (artistId != null) {
      await searchIndexer.reindexEntity(SearchEntity.artist, artistId);
    }
  }

  /// Returns the new row's id, or null when there was nothing to add -- the
  /// id is what lets the caller focus the row it just created.
  Future<int?> addArtistLink(
    int artistId,
    String url, {
    LinkKind kind = LinkKind.other,
    String? label,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    // At the end, whatever order the list was put in. Left at the default 0,
    // a new link would jump in among the first ones of a list somebody had
    // arranged.
    final last = await _scalar(
      'SELECT MAX(sort_order) FROM artist_links WHERE artist_id = ?1',
      artistId,
    );
    return db.into(db.artistLinks).insert(
          ArtistLinksCompanion.insert(
            artistId: artistId,
            url: trimmed,
            kind: Value(kind),
            label: Value(_orNull(label)),
            sortOrder: Value(last == null ? 0 : last + 1),
          ),
        );
  }

  /// Puts an artist's links in the order of [linkIds], first to last.
  ///
  /// Ids that are not this artist's are ignored, and any of theirs left out
  /// keep their place after the ones given, so a list read a moment before a
  /// link was added elsewhere cannot lose it.
  Future<void> reorderArtistLinks(int artistId, List<int> linkIds) {
    return db.transaction(() async {
      final current = await (db.select(db.artistLinks)
            ..where((l) => l.artistId.equals(artistId))
            ..orderBy([
              (l) => OrderingTerm.asc(l.sortOrder),
              (l) => OrderingTerm.asc(l.id),
            ]))
          .get();
      final theirs = {for (final link in current) link.id};
      final given = [
        for (final id in linkIds)
          if (theirs.remove(id)) id,
      ];
      final order = [
        ...given,
        for (final link in current)
          if (theirs.contains(link.id)) link.id,
      ];
      for (final (index, id) in order.indexed) {
        await (db.update(db.artistLinks)..where((l) => l.id.equals(id)))
            .write(ArtistLinksCompanion(sortOrder: Value(index)));
      }
    });
  }

  /// Rewrites a link in place, rather than remove-and-re-add -- editing a URL
  /// is still the same bookmark, not a new one, and re-adding would lose its
  /// position in the list.
  Future<void> updateArtistLink(
    int linkId, {
    required String url,
    required LinkKind kind,
    String? label,
  }) {
    final trimmed = url.trim();
    return (db.update(db.artistLinks)..where((t) => t.id.equals(linkId)))
        .write(
      ArtistLinksCompanion(
        url: Value(trimmed),
        kind: Value(kind),
        label: Value(_orNull(label)),
      ),
    );
  }

  Future<void> removeArtistLink(int linkId) =>
      (db.delete(db.artistLinks)..where((t) => t.id.equals(linkId))).go();

  /// The links for an artist's own page -- outside the editor, so opening
  /// them does not require opening it.
  Stream<List<LinkRow>> watchArtistLinks(int artistId) {
    return db
        .customSelect(
          'SELECT id, url, kind, label FROM artist_links '
          'WHERE artist_id = ?1 ORDER BY sort_order, id',
          variables: [Variable(artistId)],
          readsFrom: {db.artistLinks},
        )
        .watch()
        .map(
          (rows) => [
            for (final row in rows)
              LinkRow(
                id: row.read<int>('id'),
                url: row.read<String>('url'),
                kind: LinkKind.values.firstWhere(
                  (k) => k.name == row.read<String>('kind'),
                  orElse: () => LinkKind.other,
                ),
                label: row.read<String?>('label'),
              ),
          ],
        );
  }

  // --------------------------------------------------------------- membership

  /// Records that [memberId] is part of [groupId].
  ///
  /// Also makes sure the group is actually marked as one: a group with members
  /// that still says "unknown" would be filed with the people.
  Future<void> addMember(
    int groupId,
    int memberId, {
    String? role,
  }) async {
    if (groupId == memberId) return;

    await db.into(db.artistMemberships).insert(
          ArtistMembershipsCompanion.insert(
            groupId: groupId,
            memberId: memberId,
            role: Value(_orNull(role)),
          ),
          mode: InsertMode.insertOrIgnore,
        );

    final kind = await db
        .customSelect(
          'SELECT kind FROM artists WHERE id = ?1',
          variables: [Variable(groupId)],
        )
        .getSingleOrNull();
    if (kind != null &&
        kind.read<String>('kind') == ArtistKind.unknown.name) {
      await (db.update(db.artists)..where((t) => t.id.equals(groupId)))
          .write(const ArtistsCompanion(kind: Value(ArtistKind.group)));
    }
  }

  Future<void> removeMember(int membershipId) =>
      (db.delete(db.artistMemberships)..where((t) => t.id.equals(membershipId)))
          .go();

  // -------------------------------------------------------------------- split

  /// Breaks one artist into several, moving every credit to all of them.
  ///
  /// This is the manual counterpart to the credit splitter: a name like
  /// "LukHash x Shirobon" that reached the library as a single artist, and that
  /// every track credited to it should actually name both people.
  ///
  /// Deliberately *not* a way to separate two different artists who share a
  /// name -- that needs a per-track decision about which one each track belongs
  /// to, and guessing would be worse than not offering it.
  ///
  /// Returns the ids of the artists the credits now point at.
  Future<List<int>> splitArtist(int artistId, List<String> names) async {
    final wanted = [
      for (final name in names)
        if (name.trim().isNotEmpty) name.trim(),
    ];
    if (wanted.length < 2) return const [];

    final created = <int>[];

    await db.transaction(() async {
      for (final name in wanted) {
        created.add(await _findOrCreateArtist(name));
      }

      // Every credit on the old artist becomes one credit per new artist,
      // keeping the role it had: a composer field that named two people yields
      // two composers, not two main artists.
      final credits = await db
          .customSelect(
            'SELECT track_id, role, sort_order FROM track_credits '
            'WHERE artist_id = ?1',
            variables: [Variable(artistId)],
            readsFrom: {db.trackCredits},
          )
          .get();

      for (final credit in credits) {
        final trackId = credit.read<int>('track_id');
        final role = CreditRole.values.firstWhere(
          (r) => r.name == credit.read<String>('role'),
          orElse: () => CreditRole.mainArtist,
        );
        var sortOrder = credit.read<int>('sort_order');

        for (final newId in created) {
          await db.into(db.trackCredits).insert(
                TrackCreditsCompanion.insert(
                  trackId: trackId,
                  artistId: newId,
                  role: Value(role),
                  sortOrder: Value(sortOrder++),
                  creditedAs: Value(
                    wanted[created.indexOf(newId)],
                  ),
                  source: const Value(DataSource.user),
                  confidence: const Value(1),
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }
      }

      await (db.delete(db.trackCredits)
            ..where((t) => t.artistId.equals(artistId)))
          .go();

      // An album credited to the composite is credited to the first part. It
      // is the one case with no good answer, and the first name is the one
      // that led the string.
      await (db.update(db.albums)
            ..where((t) => t.albumArtistId.equals(artistId)))
          .write(AlbumsCompanion(albumArtistId: Value(created.first)));

      // The composite existed only to hold a credit that has just been taken
      // apart, so it goes -- unless it turns out to still be referenced.
      await _deleteArtistIfUnused(artistId);
    });

    for (final id in created) {
      await searchIndexer.reindexEntity(SearchEntity.artist, id);
    }
    // Every credit was moved to them, and the albums that were the composite's
    // with it: what their search text says is what they were called.
    await searchIndexer.reindexWorkOf(created);
    return created;
  }

  /// Folds [mergeIds] into [keepId]: their credits, their names, their tags,
  /// their links, their picture and what they knew about themselves, and then
  /// they go.
  ///
  /// The counterpart to splitting, and what makes a wrong split recoverable:
  /// the tracks come back together and searching the discarded spelling still
  /// finds them. It is also the way back from a duplicate -- an artist a scan
  /// made again under a name they no longer go by -- so it has to bring
  /// everything across, or the recovery quietly costs something. The names are
  /// kept as aliases, the name of each artist that goes and every other name it
  /// had, so a later scan that meets one of them finds the artist that stayed
  /// instead of making the duplicate a second time.
  ///
  /// The same rules as [mergeAlbums]. Nothing [keepId] already has is
  /// overwritten: a picture, a description and a kind are taken only where it
  /// has none, a favourite stays a favourite from either side, and tags, links,
  /// credits and names are added to. Home page tiles that stood for an artist
  /// that goes stand for [keepId] instead -- except where [keepId] already has
  /// one in the same place, which would be the same artist twice (see
  /// [_foldHomeTiles]).
  ///
  /// A character's franchise follows the same rule as a picture -- taken only
  /// where [keepId] has none -- and who plays whom is carried both ways: the
  /// people who play a character that goes now play [keepId], and the characters
  /// a person that goes played are now played by [keepId].
  ///
  /// Not carried: the sort name, which is usually derived from the spelling that
  /// is being discarded, and the disambiguation, which says which of several
  /// same-named artists it was and is part of a unique key.
  Future<void> mergeArtists(int keepId, List<int> mergeIds) async {
    final others = mergeIds.where((id) => id != keepId).toList();
    if (others.isEmpty) return;

    // The search rows whose text carries these artists' names -- their
    // franchises, the people who play them, the characters they play -- read
    // now, while the links that find them are still there.
    final around = [
      for (final id in [keepId, ...others])
        await searchIndexer.neighboursOfArtist(id),
    ];

    await db.transaction(() async {
      final keeperKey = (await (db.select(db.artists)
                ..where((t) => t.id.equals(keepId)))
              .getSingleOrNull())
          ?.nameKey;

      for (final id in others) {
        final row = await db
            .customSelect(
              'SELECT name FROM artists WHERE id = ?1',
              variables: [Variable(id)],
            )
            .getSingleOrNull();

        // Repoint everything that referenced the artist being folded in.
        await db.customUpdate(
          'UPDATE OR IGNORE track_credits SET artist_id = ?1 '
          'WHERE artist_id = ?2',
          variables: [Variable(keepId), Variable(id)],
          updates: {db.trackCredits},
        );
        await db.customUpdate(
          'UPDATE albums SET album_artist_id = ?1 WHERE album_artist_id = ?2',
          variables: [Variable(keepId), Variable(id)],
          updates: {db.albums},
        );
        await db.customUpdate(
          'UPDATE OR IGNORE artist_memberships SET group_id = ?1 '
          'WHERE group_id = ?2',
          variables: [Variable(keepId), Variable(id)],
          updates: {db.artistMemberships},
        );
        await db.customUpdate(
          'UPDATE OR IGNORE artist_memberships SET member_id = ?1 '
          'WHERE member_id = ?2',
          variables: [Variable(keepId), Variable(id)],
          updates: {db.artistMemberships},
        );

        // What the artist was credited with on albums, and the tiles somebody
        // put on the home page for them. Both would go with the artist
        // otherwise: the credits by cascade, the tiles because a reference to
        // an artist that is not there is dropped when the page is read.
        await db.customUpdate(
          'UPDATE OR IGNORE album_credits SET artist_id = ?1 '
          'WHERE artist_id = ?2',
          variables: [Variable(keepId), Variable(id)],
          updates: {db.albumCredits},
        );
        await _foldHomeTiles(HomeItemKind.artist, from: id, into: keepId);

        // The discarded name survives as an alias, so the spelling that was in
        // the files still matches.
        if (row != null) {
          await addArtistAlias(keepId, row.read<String>('name'));
        }
        // And the other names it had, while there is still an artist to read
        // them from: they go with the artist when it is deleted.
        await _carryOtherNames(from: id, into: keepId, intoKey: keeperKey);
        await _carryWhatItHad(from: id, into: keepId);
        await (db.delete(db.artists)..where((t) => t.id.equals(id))).go();
      }

      // A group cannot be its own member after a merge.
      await db.customUpdate(
        'DELETE FROM artist_memberships WHERE group_id = member_id',
        updates: {db.artistMemberships},
      );

      await (db.update(db.artists)..where((t) => t.id.equals(keepId))).write(
        ArtistsCompanion(
          isVerified: const Value(true),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
    });

    for (final id in others) {
      await searchIndexer.removeEntity(SearchEntity.artist, id);
    }
    await searchIndexer.reindexEntity(SearchEntity.artist, keepId);
    for (final neighbours in around) {
      await searchIndexer.reindexNeighbours(neighbours);
    }
    // The songs and albums that were theirs carry the name of the artist that
    // went in their search text, and must carry the one that stayed -- as the
    // next scan's rebuild would have it, rather than only after it. (The old
    // spelling is an alias of the artist now, and finds the artist.)
    await searchIndexer.reindexWorkOf([keepId]);
  }

  /// Copies the other names of the artist [from] onto [into], before [from]
  /// goes.
  ///
  /// They are what the files of its tracks may still say: a romanisation, a
  /// spelling somebody added, the name it had before it was renamed. Left behind
  /// they would be deleted with it -- the rows belong to the artist -- and the
  /// next scan to meet one of them would make that artist again.
  ///
  /// A name [into] already has is left as it is, kind and all. The name [into]
  /// goes by itself ([intoKey]) is not one of its *other* names, and one that
  /// folds to nothing has no key to find anybody by.
  Future<void> _carryOtherNames({
    required int from,
    required int into,
    required String? intoKey,
  }) async {
    final names = await (db.select(db.artistAliases)
          ..where((a) => a.artistId.equals(from))
          ..orderBy([(a) => OrderingTerm.asc(a.id)]))
        .get();

    for (final name in names) {
      if (name.aliasKey.isEmpty || name.aliasKey == intoKey) continue;
      await db.into(db.artistAliases).insert(
            ArtistAliasesCompanion.insert(
              artistId: into,
              alias: name.alias,
              aliasKey: name.aliasKey,
              kind: Value(name.kind),
              locale: Value(name.locale),
              source: Value(name.source),
              createdAt: Value(name.createdAt),
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
  }

  /// Copies what the artist [from] has collected and knows about itself onto
  /// [into], before [from] goes: its tags, its links, who plays whom, a picture,
  /// a description, what kind of artist it is, the franchise it is from, and
  /// whether it is a favourite.
  ///
  /// All of it is deleted with the artist otherwise, and the tags are the one
  /// that does damage past the artist: a tag on an artist is a tag on every song
  /// credited to them, so a song whose credit moved would quietly lose it.
  ///
  /// Nothing [into] already has is overwritten, as when albums are merged. A
  /// picture, a description and a kind are taken only where [into] has none -- a
  /// description of nothing but space is none -- and only from an artist that has
  /// one to give; a favourite stays a favourite from either side; and tags and
  /// links are added to, with what [into] already has left as it is.
  Future<void> _carryWhatItHad({required int from, required int into}) async {
    // The unique key (artist, tag) does the de-duplicating.
    await db.customUpdate(
      'INSERT OR IGNORE INTO artist_tags (artist_id, tag_id, source, added_at) '
      'SELECT ?1, tag_id, source, added_at FROM artist_tags '
      'WHERE artist_id = ?2',
      variables: [Variable(into), Variable(from)],
      updates: {db.artistTags},
    );
    await _carryLinks(from: from, into: into);
    await _carryVoices(from: from, into: into);
    // The songs about it are about [into] now; one about both stays once.
    await db.customUpdate(
      'UPDATE OR IGNORE track_subjects SET artist_id = ?1 WHERE artist_id = ?2',
      variables: [Variable(into), Variable(from)],
      updates: {db.trackSubjects},
    );

    final theirs = await (db.select(db.artists)
          ..where((t) => t.id.equals(from)))
        .getSingleOrNull();
    final mine = await (db.select(db.artists)..where((t) => t.id.equals(into)))
        .getSingleOrNull();
    if (theirs == null || mine == null) return;

    await (db.update(db.artists)..where((t) => t.id.equals(into))).write(
      ArtistsCompanion(
        imageId: mine.imageId == null && theirs.imageId != null
            ? Value(theirs.imageId)
            : const Value.absent(),
        copyrightId: mine.copyrightId == null && theirs.copyrightId != null
            ? Value(theirs.copyrightId)
            : const Value.absent(),
        description: _blank(mine.description) && !_blank(theirs.description)
            ? Value(theirs.description)
            : const Value.absent(),
        kind: mine.kind == ArtistKind.unknown && theirs.kind != ArtistKind.unknown
            ? Value(theirs.kind)
            : const Value.absent(),
        isFavorite: Value(mine.isFavorite || theirs.isFavorite),
      ),
    );
  }

  /// Copies the links of the artist [from] onto [into], after the ones [into]
  /// has, in the order [from] had them.
  ///
  /// A link [into] already has is not added again; see [_sameLink] for what
  /// counts as the same. They go after what is there whatever its own order
  /// says, so merging never shuffles a list somebody arranged.
  Future<void> _carryLinks({required int from, required int into}) async {
    final theirs = await (db.select(db.artistLinks)
          ..where((l) => l.artistId.equals(from))
          ..orderBy([
            (l) => OrderingTerm.asc(l.sortOrder),
            (l) => OrderingTerm.asc(l.id),
          ]))
        .get();
    if (theirs.isEmpty) return;

    final mine = await (db.select(db.artistLinks)
          ..where((l) => l.artistId.equals(into)))
        .get();
    final have = {for (final link in mine) _sameLink(link.url)};
    var next = 0;
    for (final link in mine) {
      if (link.sortOrder >= next) next = link.sortOrder + 1;
    }

    for (final link in theirs) {
      if (!have.add(_sameLink(link.url))) continue;
      await db.into(db.artistLinks).insert(
            ArtistLinksCompanion.insert(
              artistId: into,
              url: link.url,
              label: Value(link.label),
              kind: Value(link.kind),
              sortOrder: Value(next++),
            ),
          );
    }
  }

  /// Moves who plays whom from the artist [from] onto [into], before [from]
  /// goes: the people who play it when it is a character, and the characters it
  /// plays when it is a person.
  ///
  /// The links belong to the artist and go with it otherwise, which would take a
  /// voice actor's roles with them. What [into] already has is left as it is, and
  /// an artist is not their own voice, which is what merging a character with
  /// the person who plays it would otherwise make.
  ///
  /// A character [from] played keeps its place in each character's list of
  /// voices; the people who played [from] go after the ones [into] already has.
  Future<void> _carryVoices({required int from, required int into}) async {
    // The roles it played: only whose they are changes, so each stays where it
    // was in its character's list. A character that [into] already plays is
    // left, and goes with [from].
    await db.customUpdate(
      'UPDATE OR IGNORE character_voices SET actor_id = ?1 '
      'WHERE actor_id = ?2',
      variables: [Variable(into), Variable(from)],
      updates: {db.characterVoices},
    );

    // The people who played it, after the ones [into] already has.
    final theirs = await (db.select(db.characterVoices)
          ..where((v) => v.characterId.equals(from))
          ..orderBy([
            (v) => OrderingTerm.asc(v.sortOrder),
            (v) => OrderingTerm.asc(v.id),
          ]))
        .get();
    if (theirs.isNotEmpty) {
      final last = await db
          .customSelect(
            'SELECT COALESCE(MAX(sort_order), -1) AS n FROM character_voices '
            'WHERE character_id = ?1',
            variables: [Variable(into)],
            readsFrom: {db.characterVoices},
          )
          .getSingle();
      var next = last.read<int>('n') + 1;
      for (final voice in theirs) {
        if (voice.actorId == into) continue;
        await db.into(db.characterVoices).insert(
              CharacterVoicesCompanion.insert(
                characterId: into,
                actorId: voice.actorId,
                sortOrder: Value(next++),
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
    }

    // [from] played [into], or the other way round: now the same artist.
    await db.customUpdate(
      'DELETE FROM character_voices WHERE character_id = actor_id',
      updates: {db.characterVoices},
    );
  }

  /// What makes two links the same: the address, without space around it or a
  /// slash on the end.
  ///
  /// Not the case. An address is case-sensitive after the host -- a video id, an
  /// artist id -- so two that differ by case can be two different pages, and
  /// treating them as one would throw a link away.
  static String _sameLink(String url) {
    final trimmed = url.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Future<int> _findOrCreateArtist(String name) async {
    final key = normalizeKey(name);
    final existing = await db
        .customSelect(
          'SELECT id FROM artists WHERE name_key = ?1 LIMIT 1',
          variables: [Variable(key)],
          readsFrom: {db.artists},
        )
        .getSingleOrNull();
    if (existing != null) return existing.read<int>('id');

    return db.into(db.artists).insert(
          ArtistsCompanion.insert(
            name: name,
            nameKey: key,
            sortName: Value(sortKeyFor(name)),
            isVerified: const Value(true),
          ),
        );
  }

  /// Deletes an artist that nothing points at -- no credit, no album, no
  /// membership, no voice, no song about them. Used to take back an artist someone just made by
  /// mistake; an artist anything still refers to is left alone.
  Future<void> deleteArtistIfUnused(int artistId) =>
      _deleteArtistIfUnused(artistId);

  /// Deletes an artist that nothing points at any more.
  Future<void> _deleteArtistIfUnused(int artistId) async {
    final referenced = await db
        .customSelect(
          '''
      SELECT
        EXISTS (SELECT 1 FROM track_credits WHERE artist_id = ?1) AS credits,
        EXISTS (SELECT 1 FROM albums WHERE album_artist_id = ?1) AS albums,
        EXISTS (SELECT 1 FROM artist_memberships
                 WHERE group_id = ?1 OR member_id = ?1) AS memberships,
        EXISTS (SELECT 1 FROM character_voices
                 WHERE character_id = ?1 OR actor_id = ?1) AS voices,
        EXISTS (SELECT 1 FROM track_subjects WHERE artist_id = ?1) AS subjects
      ''',
          variables: [Variable(artistId)],
          readsFrom: {
            db.trackCredits,
            db.albums,
            db.artistMemberships,
            db.characterVoices,
            db.trackSubjects,
          },
        )
        .getSingle();

    final inUse = referenced.read<int>('credits') == 1 ||
        referenced.read<int>('albums') == 1 ||
        referenced.read<int>('memberships') == 1 ||
        referenced.read<int>('voices') == 1 ||
        referenced.read<int>('subjects') == 1;
    if (inUse) return;

    await (db.delete(db.artists)..where((t) => t.id.equals(artistId))).go();
    await searchIndexer.removeEntity(SearchEntity.artist, artistId);
  }


  // ----------------------------------------------------------------- pictures

  /// Which kind of thing a picture is being set on.
  ///
  /// The three differ only in the table they write and the role recorded on the
  /// image row, so they share one implementation. The *kind* is always
  /// userProvided: that is provenance, and a hand-picked file has exactly one.
  static const _artistPicture =
      ('artists', ImageRole.artist, SearchEntity.artist);
  static const _albumPicture = ('albums', ImageRole.front, SearchEntity.album);
  static const _trackPicture = ('tracks', ImageRole.front, SearchEntity.track);
  static const _playlistPicture =
      ('playlists', ImageRole.front, SearchEntity.playlist);
  static const _copyrightPicture =
      ('copyrights', ImageRole.front, SearchEntity.copyright);

  /// A place on a franchise's Path: wide, so a banner, and not searched.
  static const _partPicture = ('copyright_parts', ImageRole.banner, null);

  /// Tables whose rows have no `is_verified` to set: nothing reads a playlist's
  /// or a copyright's files, so there is no rescan to guard a picture from.
  static const _withoutVerified = {'playlists', 'copyrights', 'copyright_parts'};

  /// Sets the picture of the part [partId] -- a place, shown behind its tile
  /// on the Path -- from a file, kept as it is.
  Future<bool> setPartPicture(int partId, File file) =>
      _setPicture(_partPicture, partId, file);

  Future<void> clearPartPicture(int partId) =>
      _clearPicture(_partPicture, partId);

  Future<bool> setCopyrightPicture(int copyrightId, File file) =>
      _setPicture(_copyrightPicture, copyrightId, file);

  Future<bool> setCopyrightPictureFromBytes(
    int copyrightId,
    Uint8List bytes, {
    required String source,
  }) =>
      _storePicture(
        _copyrightPicture,
        copyrightId,
        () => artStore.putBytes(bytes),
        source,
      );

  Future<void> clearCopyrightPicture(int copyrightId) =>
      _clearPicture(_copyrightPicture, copyrightId);

  Future<bool> setArtistPicture(int artistId, File file) =>
      _setPicture(_artistPicture, artistId, file);

  Future<bool> setAlbumPicture(int albumId, File file) =>
      _setPicture(_albumPicture, albumId, file);

  Future<bool> setTrackPicture(int trackId, File file) =>
      _setPicture(_trackPicture, trackId, file);

  Future<bool> setPlaylistPicture(int playlistId, File file) =>
      _setPicture(_playlistPicture, playlistId, file);

  /// Stores bytes that never were a file on this disk -- fetched from one of
  /// an artist's own links, say -- and points [artistId] at them.
  ///
  /// [source] goes into the image's `source_description`, so a picture's
  /// provenance survives: "chosen by hand" and "taken from this Bandcamp
  /// page" are different facts, and only one of them can be fetched again.
  Future<bool> setArtistPictureFromBytes(
    int artistId,
    Uint8List bytes, {
    required String source,
  }) =>
      _storePicture(
        _artistPicture,
        artistId,
        () => artStore.putBytes(bytes),
        source,
      );

  Future<bool> setAlbumPictureFromBytes(
    int albumId,
    Uint8List bytes, {
    required String source,
  }) =>
      _storePicture(
        _albumPicture,
        albumId,
        () => artStore.putBytes(bytes),
        source,
      );

  Future<bool> setTrackPictureFromBytes(
    int trackId,
    Uint8List bytes, {
    required String source,
  }) =>
      _storePicture(
        _trackPicture,
        trackId,
        () => artStore.putBytes(bytes),
        source,
      );

  Future<bool> setPlaylistPictureFromBytes(
    int playlistId,
    Uint8List bytes, {
    required String source,
  }) =>
      _storePicture(
        _playlistPicture,
        playlistId,
        () => artStore.putBytes(bytes),
        source,
      );

  Future<void> clearPlaylistPicture(int playlistId) =>
      _clearPicture(_playlistPicture, playlistId);

  Future<void> clearArtistPicture(int artistId) =>
      _clearPicture(_artistPicture, artistId);

  Future<void> clearAlbumPicture(int albumId) =>
      _clearPicture(_albumPicture, albumId);

  Future<void> clearTrackPicture(int trackId) =>
      _clearPicture(_trackPicture, trackId);

  /// Copies [file] into the artwork store and points [id] at it.
  ///
  /// The store is content-addressed, so choosing a picture that is already in
  /// the library costs nothing and cannot end up duplicated on disk. Returns
  /// false when the file could not be read as an image, which is the one
  /// outcome worth telling the person about.
  Future<bool> _setPicture(
    (String, ImageRole, SearchEntity?) target,
    int id,
    File file,
  ) =>
      _storePicture(
        target,
        id,
        () => artStore.putFile(file),
        'chosen by hand: ${file.path}',
      );

  /// The half both picture setters share: store the bytes however they
  /// arrived, then point the row at what came back.
  ///
  /// [put] rather than a file or a byte list, because a file on disk and a
  /// download differ only in how the store is fed, and everything after that
  /// -- the image row, the verified flag, the reindex -- is the same work.
  Future<bool> _storePicture(
    (String, ImageRole, SearchEntity?) target,
    int id,
    Future<StoredImage?> Function() put,
    String source,
  ) async {
    final stored = await put();
    if (stored == null) return false;

    final (table, role, entity) = target;
    final imageId = await CatalogWriter(db).upsertImage(
      sha256: stored.sha256,
      storedPath: stored.storedPath,
      mimeType: stored.mimeType,
      byteSize: stored.byteSize,
      width: stored.width,
      height: stored.height,
      kind: ImageKind.userProvided,
      role: role,
      sourceDescription: source,
    );

    // Written as a statement because the column differs per table and drift's
    // typed update API cannot be parameterised over that.
    //
    // Playlists have no `is_verified`: the column exists so the file-system
    // rescanner knows not to overwrite a hand-picked picture with whatever a
    // file's embedded art says next time -- and a playlist has no file to
    // rescan in the first place, so nothing was ever there to guard.
    await db.customUpdate(
      _withoutVerified.contains(table)
          ? 'UPDATE $table SET image_id = ?1 WHERE id = ?2'
          : 'UPDATE $table SET image_id = ?1, is_verified = 1 WHERE id = ?2',
      variables: [Variable(imageId), Variable(id)],
      updates: {db.artists, db.albums, db.tracks, db.playlists, db.copyrights, db.copyrightParts},
    );
    if (entity != null) await searchIndexer.reindexEntity(entity, id);
    return true;
  }

  static (String, ImageRole, SearchEntity?) _pictureTarget(PictureTable t) => switch (t) {
        PictureTable.artist => _artistPicture,
        PictureTable.album => _albumPicture,
        PictureTable.track => _trackPicture,
        PictureTable.playlist => _playlistPicture,
        PictureTable.copyright => _copyrightPicture,
        PictureTable.part => _partPicture,
      };

  /// Points [id] at a picture already in the art store -- one an app's change
  /// fetched and stored when it was proposed, so what is approved is exactly
  /// what was shown.
  Future<bool> setStoredPicture(
    PictureTable target,
    int id,
    StoredImage stored, {
    required String source,
  }) =>
      _storePicture(_pictureTarget(target), id, () async => stored, source);

  /// The picture [id] has now, and whether it is marked verified (null for
  /// playlists and franchises, which have no such mark). Null when there is
  /// no such row.
  Future<({int? imageId, bool? isVerified})?> pictureState(PictureTable target, int id) async {
    final (table, _, _) = _pictureTarget(target);
    final verified = !_withoutVerified.contains(table);
    final row = await db.customSelect(
      'SELECT image_id${verified ? ', is_verified' : ''} FROM $table WHERE id = ?1',
      variables: [Variable(id)],
      readsFrom: {db.artists, db.albums, db.tracks, db.playlists, db.copyrights, db.copyrightParts},
    ).getSingleOrNull();
    if (row == null) return null;
    return (
      imageId: row.read<int?>('image_id'),
      isVerified: verified ? row.read<int>('is_verified') == 1 : null,
    );
  }

  /// Puts back a picture exactly as [pictureState] read it: the image (or
  /// none) and the verified mark, which setting a picture always raises.
  Future<void> restorePicture(PictureTable target, int id, {required int? imageId, bool? isVerified}) async {
    final (table, _, entity) = _pictureTarget(target);
    final withVerified = isVerified != null && !_withoutVerified.contains(table);
    await db.customUpdate(
      withVerified
          ? 'UPDATE $table SET image_id = ?1, is_verified = ?3 WHERE id = ?2'
          : 'UPDATE $table SET image_id = ?1 WHERE id = ?2',
      variables: [Variable(imageId), Variable(id), if (withVerified) Variable(isVerified ? 1 : 0)],
      updates: {db.artists, db.albums, db.tracks, db.playlists, db.copyrights, db.copyrightParts},
    );
    if (entity != null) await searchIndexer.reindexEntity(entity, id);
  }

  /// Detaches the picture, leaving the fallback chain to find another.
  ///
  /// The file itself stays in the store: it is content-addressed and may be
  /// shared with a track that still uses it. Pruning is the store's job.
  Future<void> _clearPicture(
    (String, ImageRole, SearchEntity?) target,
    int id,
  ) async {
    final (table, _, entity) = target;
    await db.customUpdate(
      _withoutVerified.contains(table)
          ? 'UPDATE $table SET image_id = NULL WHERE id = ?1'
          : 'UPDATE $table SET image_id = NULL, is_verified = 1 WHERE id = ?1',
      variables: [Variable(id)],
      updates: {db.artists, db.albums, db.tracks, db.playlists, db.copyrights, db.copyrightParts},
    );
    if (entity != null) await searchIndexer.reindexEntity(entity, id);
  }

  // ------------------------------------------------------------------- albums

  Future<void> saveAlbum(
    int albumId, {
    required String title,
    String? sortTitle,
    int? releaseYear,
    int? albumArtistId,
    bool clearAlbumArtist = false,
    bool? isVariousArtists,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;

    final key = normalizeKey(trimmed);
    var renamed = false;
    // Together, so that a rename is never saved without the title it replaced
    // having been kept: that is what lets a scan go on finding the album.
    await db.transaction(() async {
      final before = await (db.select(db.albums)
            ..where((t) => t.id.equals(albumId)))
          .getSingleOrNull();
      renamed = before != null && before.title != trimmed;

      await (db.update(db.albums)..where((t) => t.id.equals(albumId))).write(
        AlbumsCompanion(
          title: Value(trimmed),
          nameKey: Value(key),
          sortTitle: Value(_orNull(sortTitle)),
          releaseYear: Value(releaseYear),
          albumArtistId: clearAlbumArtist
              ? const Value(null)
              : Value.absentIfNull(albumArtistId),
          isVariousArtists: isVariousArtists == null
              ? const Value.absent()
              : Value(isVariousArtists),
          isVerified: const Value(true),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

      if (before != null) await _keepFormerTitle(albumId, before.title, key);
    });
    await searchIndexer.reindexEntity(SearchEntity.album, albumId);
    // A track's search text carries the title of its album, so a new title has
    // to reach the songs on it as well as the album.
    if (renamed) await searchIndexer.reindexTracksOfAlbum(albumId);
  }

  /// Keeps the title an album had as one of its other titles.
  ///
  /// The files still say it. Renaming an album changes the library and nothing
  /// in the files, so without this the next scan to read one of them would find
  /// no album called that, make a new one, move the songs into it and leave this
  /// one empty. Kept, a scan finds the album by what its files say.
  ///
  /// A title that is only the same name written differently -- other case, other
  /// punctuation -- is found already, and is not listed as another; and one that
  /// folds to nothing has no key to find an album by. A title the album has just
  /// been given back is no longer an *other* title, so it is not listed twice.
  Future<void> _keepFormerTitle(
    int albumId,
    String formerTitle,
    String newKey,
  ) async {
    final formerKey = normalizeKey(formerTitle);
    if (formerKey == newKey) return;

    await (db.delete(db.albumAliases)
          ..where((a) => a.albumId.equals(albumId) & a.aliasKey.equals(newKey)))
        .go();
    if (formerKey.isEmpty) return;

    await db.into(db.albumAliases).insert(
          AlbumAliasesCompanion.insert(
            albumId: albumId,
            alias: formerTitle,
            aliasKey: formerKey,
            kind: const Value(AliasKind.formerName),
            source: const Value(DataSource.user),
          ),
          // The unique key is (album_id, alias_key): a title that is already
          // there, added by hand and perhaps given a kind, is left as it was.
          mode: InsertMode.insertOrIgnore,
        );
  }


  /// Adds an alternative title to an album.
  ///
  /// Same reason as an artist's other names: a release is often titled in one
  /// script on the sleeve and another in the files, and both should find it.
  Future<void> addAlbumAlias(
    int albumId,
    String alias, {
    AliasKind kind = AliasKind.alias,
    String? locale,
  }) async {
    final trimmed = alias.trim();
    if (trimmed.isEmpty) return;
    await db.into(db.albumAliases).insert(
          AlbumAliasesCompanion.insert(
            albumId: albumId,
            alias: trimmed,
            aliasKey: normalizeKey(trimmed),
            kind: Value(kind),
            locale: Value(_orNull(locale)),
            source: const Value(DataSource.user),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    await searchIndexer.reindexEntity(SearchEntity.album, albumId);
  }

  Future<void> removeAlbumAlias(int aliasId) async {
    final albumId = await _scalar(
      'SELECT album_id FROM album_aliases WHERE id = ?1',
      aliasId,
    );
    await (db.delete(db.albumAliases)..where((t) => t.id.equals(aliasId))).go();
    if (albumId != null) await searchIndexer.reindexEntity(SearchEntity.album, albumId);
  }

  /// Deletes albums that have no songs in them, and says how many went.
  ///
  /// An album with songs is skipped rather than deleted, however it is asked
  /// for: the reference from a song to its album is cleared, not followed, so
  /// deleting a full one would quietly leave its songs with no album at all. That
  /// is the one mistake this has to make impossible, so it is checked here and not
  /// left to whoever calls it.
  ///
  /// What an album carried goes with it -- its other titles, tags and credits by
  /// cascade -- and so do the home page tiles that pointed at it, which would
  /// otherwise stay behind as rows that are read as nothing.
  Future<int> deleteEmptyAlbums(Iterable<int> albumIds) async {
    final deleted = <int>[];
    await db.transaction(() async {
      for (final id in albumIds.toSet()) {
        final songs = await _scalar(
          'SELECT COUNT(*) FROM tracks WHERE album_id = ?1',
          id,
        );
        final exists = await _scalar(
          'SELECT COUNT(*) FROM albums WHERE id = ?1',
          id,
        );
        if (exists != 1 || (songs ?? 0) > 0) continue;

        await db.customUpdate(
          "DELETE FROM home_items WHERE kind = 'album' AND ref_id = ?1",
          variables: [Variable(id)],
          updates: {db.homeItems},
          updateKind: UpdateKind.delete,
        );
        await (db.delete(db.albums)..where((t) => t.id.equals(id))).go();
        deleted.add(id);
      }
    });

    for (final id in deleted) {
      await searchIndexer.removeEntity(SearchEntity.album, id);
    }
    return deleted.length;
  }

  /// Folds one album into another: its songs, its other titles, its tags, its
  /// credits, its picture and what it knows about itself, and then it goes.
  ///
  /// The counterpart to [mergeArtists], for the same reason -- it is what makes
  /// a release that was split in two recoverable -- and with the same promise:
  /// the title that is being discarded survives as an alias of the album it was
  /// folded into, so searching for it still finds the release.
  ///
  /// Nothing the target already has is overwritten. A picture, a description, a
  /// release date, an album artist, a label and a catalogue number are taken from
  /// [fromId] only where [intoId] has none; a favourite stays a favourite from
  /// either side. Tags, credits and other titles are added to, with anything the
  /// target already has left as it is.
  ///
  /// Home page tiles that pointed at [fromId] point at [intoId] instead, so
  /// something somebody put on the home page does not vanish when the album it
  /// stood for is folded away -- except where [intoId] already has one in the
  /// same place, which would be the same album twice (see [_foldHomeTiles]).
  ///
  /// The target is marked as checked by hand, as [mergeArtists] does: what was
  /// just done to it is a decision, and a later scan should not undo it.
  Future<bool> mergeAlbums({required int fromId, required int intoId}) async {
    if (fromId == intoId) return false;

    final moved = <int>[];
    var merged = false;
    await db.transaction(() async {
      final from = await (db.select(db.albums)
            ..where((t) => t.id.equals(fromId)))
          .getSingleOrNull();
      final into = await (db.select(db.albums)
            ..where((t) => t.id.equals(intoId)))
          .getSingleOrNull();
      if (from == null || into == null) return;

      moved.addAll(
        (await db.customSelect(
          'SELECT id FROM tracks WHERE album_id = ?1',
          variables: [Variable(fromId)],
          readsFrom: {db.tracks},
        ).get())
            .map((row) => row.read<int>('id')),
      );
      await db.customUpdate(
        'UPDATE tracks SET album_id = ?1 WHERE album_id = ?2',
        variables: [Variable(intoId), Variable(fromId)],
        updates: {db.tracks},
      );

      // The unique keys do the de-duplicating: a name, a tag or a credit the
      // target already has is quietly skipped rather than failing the merge.
      await db.customUpdate(
        'INSERT OR IGNORE INTO album_aliases '
        '(album_id, alias, alias_key, kind, locale, source) '
        'SELECT ?1, alias, alias_key, kind, locale, source '
        'FROM album_aliases WHERE album_id = ?2',
        variables: [Variable(intoId), Variable(fromId)],
        updates: {db.albumAliases},
      );
      if (from.nameKey != into.nameKey) {
        await db.into(db.albumAliases).insert(
              AlbumAliasesCompanion.insert(
                albumId: intoId,
                alias: from.title,
                aliasKey: from.nameKey,
                source: const Value(DataSource.user),
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
      await db.customUpdate(
        'INSERT OR IGNORE INTO album_tags (album_id, tag_id, source, added_at) '
        'SELECT ?1, tag_id, source, added_at FROM album_tags '
        'WHERE album_id = ?2',
        variables: [Variable(intoId), Variable(fromId)],
        updates: {db.albumTags},
      );
      await db.customUpdate(
        'INSERT OR IGNORE INTO album_credits '
        '(album_id, artist_id, role, sort_order, credited_as, source) '
        'SELECT ?1, artist_id, role, sort_order, credited_as, source '
        'FROM album_credits WHERE album_id = ?2',
        variables: [Variable(intoId), Variable(fromId)],
        updates: {db.albumCredits},
      );

      // A release date travels as a whole or not at all: a year from one album
      // with the month of another would be a date nobody released anything on.
      final takeDate = into.releaseYear == null && from.releaseYear != null;
      await (db.update(db.albums)..where((t) => t.id.equals(intoId))).write(
        AlbumsCompanion(
          imageId: into.imageId == null ? Value(from.imageId) : const Value.absent(),
          description: _blank(into.description) ? Value(from.description) : const Value.absent(),
          sortTitle: into.sortTitle == null ? Value(from.sortTitle) : const Value.absent(),
          albumArtistId: into.albumArtistId == null ? Value(from.albumArtistId) : const Value.absent(),
          label: _blank(into.label) ? Value(from.label) : const Value.absent(),
          catalogNumber: _blank(into.catalogNumber) ? Value(from.catalogNumber) : const Value.absent(),
          kind: into.kind == AlbumKind.unknown ? Value(from.kind) : const Value.absent(),
          releaseYear: takeDate ? Value(from.releaseYear) : const Value.absent(),
          releaseMonth: takeDate ? Value(from.releaseMonth) : const Value.absent(),
          releaseDay: takeDate ? Value(from.releaseDay) : const Value.absent(),
          isFavorite: Value(into.isFavorite || from.isFavorite),
          isVerified: const Value(true),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

      await _foldHomeTiles(HomeItemKind.album, from: fromId, into: intoId);

      await (db.delete(db.albums)..where((t) => t.id.equals(fromId))).go();
      merged = true;
    });
    if (!merged) return false;

    await searchIndexer.removeEntity(SearchEntity.album, fromId);
    await searchIndexer.reindexEntity(SearchEntity.album, intoId);
    for (final trackId in moved) {
      await searchIndexer.reindexEntity(SearchEntity.track, trackId);
    }
    return true;
  }

  /// Folds the songs [fromIds] into [intoId], for a song that is in the library
  /// more than once.
  ///
  /// What somebody did with either is kept: playlists, tags, hearts, plays,
  /// lyrics, notes. What the song is -- its title, its album, its artists -- is
  /// [intoId]'s, and only what that one lacks is taken from the others.
  ///
  /// No file is touched. The others' files become further files of this song,
  /// with its own still the one that plays, and a later scan finds each file
  /// where it was left. False when one of them is no longer there.
  ///
  /// [verify] keeps a later scan from giving the song its file's title and album
  /// again, which would undo the choice of one of two.
  Future<bool> mergeTracks({
    required int intoId,
    required Iterable<int> fromIds,
    bool verify = true,
  }) async {
    final others = {...fromIds}..remove(intoId);
    if (others.isEmpty) return false;

    var merged = false;
    await db.transaction(() async {
      Future<Track?> read(int id) =>
          (db.select(db.tracks)..where((t) => t.id.equals(id))).getSingleOrNull();
      if (await read(intoId) == null) return;
      for (final id in others) {
        if (await read(id) == null) return;
      }

      // Decided before another's files join in: they may be larger without
      // sounding any better, which is what a rip from a video site is.
      await db.customUpdate(
        'UPDATE tracks SET preferred_file_id = ('
        "SELECT id FROM media_files WHERE track_id = ?1 AND status = 'present' "
        'ORDER BY lossless DESC, COALESCE(bitrate, 0) DESC LIMIT 1) '
        'WHERE id = ?1 AND preferred_file_id IS NULL',
        variables: [Variable(intoId)],
        updates: {db.tracks},
      );
      for (final id in others) {
        await _foldTrack(from: (await read(id))!, into: (await read(intoId))!, verify: verify);
      }
      merged = true;
    });
    if (!merged) return false;

    for (final id in others) {
      await searchIndexer.removeEntity(SearchEntity.track, id);
    }
    await searchIndexer.reindexEntity(SearchEntity.track, intoId);
    return true;
  }

  Future<void> _foldTrack({
    required Track from,
    required Track into,
    required bool verify,
  }) async {
    final ids = [Variable(into.id), Variable(from.id)];
    Future<void> run(String sql, TableInfo<Table, dynamic> table) =>
        db.customUpdate(sql, variables: ids, updates: {table});

    await run('UPDATE media_files SET track_id = ?1 WHERE track_id = ?2', db.mediaFiles);
    await run('UPDATE play_history SET track_id = ?1 WHERE track_id = ?2', db.playHistory);

    // Where a list already has the song, a second one is the duplicate again.
    await run(
      'DELETE FROM playlist_items WHERE track_id = ?2 AND EXISTS ('
      'SELECT 1 FROM playlist_items kept WHERE kept.track_id = ?1 '
      'AND kept.playlist_id = playlist_items.playlist_id)',
      db.playlistItems,
    );
    await run('UPDATE playlist_items SET track_id = ?1 WHERE track_id = ?2', db.playlistItems);
    await run(
      'DELETE FROM queue_items WHERE track_id = ?2 '
      'AND EXISTS (SELECT 1 FROM queue_items WHERE track_id = ?1)',
      db.queueItems,
    );
    await run('UPDATE queue_items SET track_id = ?1 WHERE track_id = ?2', db.queueItems);

    // The unique keys do the de-duplicating: what is left behind goes with the
    // row it belongs to.
    for (final table in <TableInfo<Table, dynamic>>[
      db.playlistTrackOrder,
      db.trackTags,
      db.trackAliases,
      db.trackSubjects,
      db.copyrightPartTracks,
      db.versionGroupTracks,
    ]) {
      await run('UPDATE OR IGNORE ${table.actualTableName} SET track_id = ?1 WHERE track_id = ?2', table);
    }
    // By hand here: no language means the original, and to a unique key two
    // of those are different.
    await run(
      'UPDATE lyrics SET track_id = ?1 WHERE track_id = ?2 AND NOT EXISTS ('
      'SELECT 1 FROM lyrics kept WHERE kept.track_id = ?1 '
      'AND kept.language IS lyrics.language)',
      db.lyrics,
    );
    await run(
      'UPDATE track_credits SET track_id = ?1 WHERE track_id = ?2 '
      'AND NOT EXISTS (SELECT 1 FROM track_credits WHERE track_id = ?1)',
      db.trackCredits,
    );

    final notes = [
      for (final text in [into.notes, from.notes])
        if (!_blank(text)) text!.trim(),
    ];
    DateTime? later(DateTime? a, DateTime? b) =>
        a == null ? b : (b == null || a.isAfter(b) ? a : b);
    await (db.update(db.tracks)..where((t) => t.id.equals(into.id))).write(
      TracksCompanion(
        isFavorite: Value(into.isFavorite || from.isFavorite),
        rating: Value(into.rating ?? from.rating),
        playCount: Value(into.playCount + from.playCount),
        skipCount: Value(into.skipCount + from.skipCount),
        lastPlayedAt: Value(later(into.lastPlayedAt, from.lastPlayedAt)),
        addedAt: Value(into.addedAt.isBefore(from.addedAt) ? into.addedAt : from.addedAt),
        notes: Value(notes.isEmpty ? null : notes.toSet().join('\n\n')),
        releaseYear: Value(into.releaseYear ?? from.releaseYear),
        bpm: Value(into.bpm ?? from.bpm),
        initialKey: Value(into.initialKey ?? from.initialKey),
        copyrightId: Value(into.copyrightId ?? from.copyrightId),
        // A song on an album has the album's picture, and a frame of a video
        // would hide it.
        imageId: into.imageId == null && into.albumId == null
            ? Value(from.imageId)
            : const Value.absent(),
        isVerified: Value(verify || into.isVerified || from.isVerified),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );

    await _foldHomeTiles(HomeItemKind.track, from: from.id, into: into.id);
    await (db.delete(db.tracks)..where((t) => t.id.equals(from.id))).go();
  }

  /// Makes the home page tiles that stood for [from] stand for [into], which is
  /// what a merge does to the thing a tile pointed at -- and drops the ones that
  /// would then sit beside a tile for [into] in the very same place.
  ///
  /// The same artist or album twice in one section, or twice in one collection,
  /// is not a layout anybody chose: it is what two tiles for two things become
  /// once the two things are one. So where [into] already has a tile in the
  /// place a tile of [from] is, that tile goes and the one that was there stays
  /// where it was. Where it has none, the tile simply moves across and keeps its
  /// place. Tiles in different sections, or in different collections, are left
  /// as they are -- that is somebody arranging a page, not a duplicate -- and so
  /// is a pair of tiles [into] had on its own before the merge.
  ///
  /// The kind matters: an album's tile can share its number with an artist's.
  Future<void> _foldHomeTiles(
    HomeItemKind kind, {
    required int from,
    required int into,
  }) async {
    final variables = [Variable(kind.name), Variable(from), Variable(into)];
    // `IS`, not `=`: a tile in no collection has no parent, and null is never
    // equal to null.
    await db.customUpdate(
      'DELETE FROM home_items WHERE kind = ?1 AND ref_id = ?2 AND EXISTS ('
      'SELECT 1 FROM home_items kept '
      'WHERE kept.kind = ?1 AND kept.ref_id = ?3 '
      'AND kept.section_id = home_items.section_id '
      'AND kept.parent_id IS home_items.parent_id)',
      variables: variables,
      updates: {db.homeItems},
    );
    await db.customUpdate(
      'UPDATE home_items SET ref_id = ?3 WHERE kind = ?1 AND ref_id = ?2',
      variables: variables,
      updates: {db.homeItems},
    );
  }

  static bool _blank(String? text) => text == null || text.trim().isEmpty;

  Future<void> addTrackAlias(
    int trackId,
    String alias, {
    AliasKind kind = AliasKind.alias,
    String? locale,
  }) async {
    final trimmed = alias.trim();
    if (trimmed.isEmpty) return;
    await db.into(db.trackAliases).insert(
          TrackAliasesCompanion.insert(
            trackId: trackId,
            alias: trimmed,
            aliasKey: normalizeKey(trimmed),
            kind: Value(kind),
            locale: Value(_orNull(locale)),
            source: const Value(DataSource.user),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    await searchIndexer.reindexEntity(SearchEntity.track, trackId);
  }

  Future<void> removeTrackAlias(int aliasId) async {
    final trackId = await _scalar(
      'SELECT track_id FROM track_aliases WHERE id = ?1',
      aliasId,
    );
    await (db.delete(db.trackAliases)..where((t) => t.id.equals(aliasId))).go();
    if (trackId != null) await searchIndexer.reindexEntity(SearchEntity.track, trackId);
  }

  Future<List<AliasRow>> _aliasesFrom(
    String table,
    String column,
    int id,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT id, alias, kind, locale FROM $table '
          'WHERE $column = ?1 ORDER BY alias',
          variables: [Variable(id)],
          readsFrom: {db.albumAliases, db.trackAliases},
        )
        .get();
    return [
      for (final row in rows)
        AliasRow(
          id: row.read<int>('id'),
          alias: row.read<String>('alias'),
          kind: AliasKind.values.firstWhere(
            (k) => k.name == row.read<String>('kind'),
            orElse: () => AliasKind.alias,
          ),
          locale: row.read<String?>('locale'),
        ),
    ];
  }

  // ------------------------------------------------------------------- tracks

  Future<void> saveTrack(
    int trackId, {
    required String title,
    String? sortTitle,
    int? trackNo,
    int? discNo,
    int? releaseYear,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;

    await (db.update(db.tracks)..where((t) => t.id.equals(trackId))).write(
      TracksCompanion(
        title: Value(trimmed),
        nameKey: Value(normalizeKey(trimmed)),
        sortTitle: Value(_orNull(sortTitle)),
        trackNo: Value(trackNo),
        discNo: Value(discNo),
        releaseYear: Value(releaseYear),
        isVerified: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await searchIndexer.reindexEntity(SearchEntity.track, trackId);
  }

  /// Replaces a track's credits wholesale.
  ///
  /// Whole-list rather than per-row, because the order matters and the editor
  /// hands over what it shows.
  /// Who [trackId] is about, in order: the artists of [artistIds], each once.
  /// Replaces whatever it said before; an empty list says it is about no one.
  /// Not a credit: the song's artists, its franchise and its search text are
  /// left as they are.
  Future<void> setTrackSubjects(int trackId, List<int> artistIds) async {
    await db.transaction(() async {
      await (db.delete(db.trackSubjects)
            ..where((t) => t.trackId.equals(trackId)))
          .go();
      var sortOrder = 0;
      for (final artistId in {...artistIds}) {
        await db.into(db.trackSubjects).insert(
              TrackSubjectsCompanion.insert(
                trackId: trackId,
                artistId: artistId,
                sortOrder: Value(sortOrder++),
              ),
            );
      }
    });
  }

  /// The songs about [artistId] ("theme of"), oldest link first.
  Stream<List<int>> watchThemeIds(int artistId) => db
      .customSelect(
        'SELECT track_id FROM track_subjects WHERE artist_id = ?1 '
        'ORDER BY id',
        variables: [Variable(artistId)],
        readsFrom: {db.trackSubjects},
      )
      .watch()
      .map((rows) => [for (final r in rows) r.read<int>('track_id')]);

  /// Who [trackId] is about, in order.
  Future<List<ArtistRef>> subjectsOf(int trackId) async {
    final rows = await db
        .customSelect(
          '''
      SELECT a.id AS id, a.name AS name, im.stored_path AS image_path
      FROM track_subjects ts
      JOIN artists a ON a.id = ts.artist_id
      LEFT JOIN images im ON im.id = a.image_id
      WHERE ts.track_id = ?1
      ORDER BY ts.sort_order, ts.id
      ''',
          variables: [Variable(trackId)],
          readsFrom: {db.trackSubjects, db.artists, db.images},
        )
        .get();
    return [
      for (final row in rows)
        ArtistRef(
          id: row.read<int>('id'),
          name: row.read<String>('name'),
          imagePath: row.read<String?>('image_path'),
        ),
    ];
  }

  Future<void> setTrackCredits(
    int trackId,
    List<({int artistId, CreditRole role, String? creditedAs})> credits,
  ) async {
    await db.transaction(() async {
      await (db.delete(db.trackCredits)
            ..where((t) => t.trackId.equals(trackId)))
          .go();

      var sortOrder = 0;
      for (final credit in credits) {
        await db.into(db.trackCredits).insert(
              TrackCreditsCompanion.insert(
                trackId: trackId,
                artistId: credit.artistId,
                role: Value(credit.role),
                sortOrder: Value(sortOrder++),
                creditedAs: Value(_orNull(credit.creditedAs)),
                source: const Value(DataSource.user),
                confidence: const Value(1),
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }

      await (db.update(db.tracks)..where((t) => t.id.equals(trackId))).write(
        TracksCompanion(
          isVerified: const Value(true),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
    });
    await searchIndexer.reindexEntity(SearchEntity.track, trackId);
  }

  Future<int?> _scalar(String sql, int variable) async {
    final row = await db
        .customSelect(sql, variables: [Variable(variable)])
        .getSingleOrNull();
    if (row == null) return null;
    return row.data.values.first as int?;
  }
}
