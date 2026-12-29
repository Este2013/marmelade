import 'package:drift/drift.dart';

import '../../domain/models/copyright_parts.dart' show CastLink, CastPerson;
import '../../domain/models/library_views.dart';
import '../../domain/text/normalize.dart';
import '../db/database.dart';
import '../indexer/search_indexer.dart';
import 'edit_repository.dart' show AliasRow;

/// Everything the copyright editor needs, in one shape.
class CopyrightEdit {
  const CopyrightEdit({
    required this.id,
    required this.name,
    required this.aliases,
    required this.characters,
    this.description,
    this.imagePath,
    this.trackCount = 0,
    this.albumCount = 0,
  });

  final int id;
  final String name;
  final String? description;
  final String? imagePath;
  final List<AliasRow> aliases;

  /// The fictional characters that belong to it, with who plays each.
  final List<CharacterRef> characters;

  final int trackCount;
  final int albumCount;
}

/// Reads and writes copyrights -- franchises, anime, games -- and the
/// characters, albums and songs that belong to them.
///
/// A character is an artist, so everything about *being* an artist (its name,
/// picture, tags, aliases) stays with the artist; what lives here is only what a
/// character adds: the franchise it is from and the real artists who play it.
/// The same goes the other way round: an artist who plays characters has nothing
/// of their own to record, and their Roles are read off these links.
class CopyrightRepository {
  CopyrightRepository({required this.db, required this.searchIndexer});

  final MarmeladeDatabase db;
  final SearchIndexer searchIndexer;

  // ------------------------------------------------------------------ reading

  /// Watches every copyright, or the ones in [ids].
  Stream<List<CopyrightCard>> watchCopyrights({
    LibrarySort sort = LibrarySort.nameAscending,
    List<int>? ids,
  }) {
    if (ids != null && ids.isEmpty) return Stream.value(const []);
    final order = switch (sort) {
      LibrarySort.nameDescending => 'name_order(c.name, NULL) DESC',
      LibrarySort.trackCount => 'track_count DESC, name_order(c.name, NULL)',
      LibrarySort.recentlyAdded => 'c.created_at DESC, c.id DESC',
      _ => 'name_order(c.name, NULL)',
    };

    return db.customSelect(
      '''
      SELECT
        c.id AS id, c.name AS name, im.stored_path AS image_path,
        (SELECT COUNT(*) FROM artists ch
          WHERE ch.copyright_id = c.id AND ch.kind = 'character')
          AS character_count,
        -- Its own releases, and the ones credited to one of its characters: a
        -- character's single is that franchise's whether or not anybody filed it.
        (SELECT COUNT(DISTINCT va.album_id) FROM v_album_copyrights va
          WHERE va.copyright_id = c.id) AS album_count,
        (SELECT COUNT(DISTINCT vc.track_id) FROM v_track_copyrights vc
          WHERE vc.copyright_id = c.id) AS track_count,
        COALESCE((SELECT group_concat(ca.alias, x'1F')
                    FROM copyright_aliases ca WHERE ca.copyright_id = c.id),
                 '') AS aliases
      FROM copyrights c
      LEFT JOIN images im ON im.id = c.image_id
      ${ids == null ? '' : 'WHERE c.id IN (${ids.join(',')})'}
      ORDER BY $order
      ''',
      readsFrom: {
        db.copyrights,
        db.copyrightAliases,
        db.artists,
        db.albums,
        db.tracks,
        db.trackCredits,
        db.images,
      },
    ).watch().map((rows) => [
          for (final row in rows)
            CopyrightCard(
              id: row.read<int>('id'),
              name: row.read<String>('name'),
              imagePath: row.read<String?>('image_path'),
              characterCount: row.read<int>('character_count'),
              albumCount: row.read<int>('album_count'),
              trackCount: row.read<int>('track_count'),
              aliases: _names(row.read<String>('aliases')),
            ),
        ]);
  }

  /// One copyright, or null once it is gone.
  Stream<CopyrightCard?> watchCopyright(int id) => watchCopyrights(ids: [id])
      .map((cards) => cards.isEmpty ? null : cards.first);

  /// The franchises an album is in, for its page: the one it was filed under, and
  /// the one of the character it is credited to. Usually none, sometimes one.
  Stream<List<CopyrightRef>> watchCopyrightsOfAlbum(int albumId) {
    return db.customSelect(
      '''
      SELECT DISTINCT c.id AS id, c.name AS name, im.stored_path AS image_path
      FROM v_album_copyrights va
      JOIN copyrights c ON c.id = va.copyright_id
      LEFT JOIN images im ON im.id = c.image_id
      WHERE va.album_id = ?1
      ORDER BY name_order(c.name, NULL), c.id
      ''',
      variables: [Variable(albumId)],
      readsFrom: {db.albums, db.artists, db.copyrights, db.images},
    ).watch().map((rows) => [
          for (final row in rows)
            CopyrightRef(
              id: row.read<int>('id'),
              name: row.read<String>('name'),
              imagePath: row.read<String?>('image_path'),
            ),
        ]);
  }

  /// The characters that belong to a copyright.
  Stream<List<CharacterRef>> watchCharacters(int copyrightId) => _characters(
        where: "ch.kind = 'character' AND ch.copyright_id = ?1",
        variable: copyrightId,
      );

  /// The characters an artist plays: their Roles.
  Stream<List<CharacterRef>> watchRoles(int actorId) => _characters(
        where: "ch.kind = 'character' AND ch.id IN "
            '(SELECT character_id FROM character_voices WHERE actor_id = ?1)',
        variable: actorId,
      );

  /// One character, with its franchise and its voices -- or null for an artist
  /// that is not a character.
  Stream<CharacterRef?> watchCharacter(int artistId) => _characters(
        where: "ch.kind = 'character' AND ch.id = ?1",
        variable: artistId,
      ).map((found) => found.isEmpty ? null : found.first);

  Stream<List<CharacterRef>> _characters({
    required String where,
    required int variable,
  }) {
    return db.customSelect(
      '''
      SELECT ch.id AS id, ch.name AS name, im.stored_path AS image_path,
             ch.copyright_id AS copyright_id, c.name AS copyright_name
      FROM artists ch
      LEFT JOIN images im ON im.id = ch.image_id
      LEFT JOIN copyrights c ON c.id = ch.copyright_id
      WHERE $where
      ORDER BY c.name IS NULL, name_order(c.name, NULL), name_order(ch.name, NULL)
      ''',
      variables: [Variable(variable)],
      readsFrom: {
        db.artists,
        db.images,
        db.copyrights,
        db.characterVoices,
      },
    ).watch().asyncMap((rows) async {
      if (rows.isEmpty) return const <CharacterRef>[];
      final voices = await _voicesOf([for (final r in rows) r.read<int>('id')]);
      return [
        for (final row in rows)
          CharacterRef(
            id: row.read<int>('id'),
            name: row.read<String>('name'),
            imagePath: row.read<String?>('image_path'),
            copyrightId: row.read<int?>('copyright_id'),
            copyrightName: row.read<String?>('copyright_name'),
            voices: voices[row.read<int>('id')] ?? const [],
          ),
      ];
    });
  }

  /// Who plays each of [characterIds], in the order they were added.
  Future<Map<int, List<ArtistRef>>> _voicesOf(List<int> characterIds) async {
    final rows = await db.customSelect(
      '''
      SELECT cv.character_id AS character_id, a.id AS id, a.name AS name,
             im.stored_path AS image_path
      FROM character_voices cv
      JOIN artists a ON a.id = cv.actor_id
      LEFT JOIN images im ON im.id = a.image_id
      WHERE cv.character_id IN (${characterIds.join(',')})
      ORDER BY cv.sort_order, cv.id
      ''',
      readsFrom: {db.characterVoices, db.artists, db.images},
    ).get();
    final found = <int, List<ArtistRef>>{};
    for (final row in rows) {
      (found[row.read<int>('character_id')] ??= []).add(
        ArtistRef(
          id: row.read<int>('id'),
          name: row.read<String>('name'),
          imagePath: row.read<String?>('image_path'),
        ),
      );
    }
    return found;
  }

  /// Everyone on a copyright's "Artists & Characters" row: its characters, and
  /// the real artists credited on one of its songs.
  ///
  /// A voice actor who is in it only as a voice is not listed: they are reached
  /// from their character's card, where their name is a link. One who is also
  /// credited on one of its songs under their own name is, since otherwise those
  /// songs' artist could not be reached from the page.
  Stream<List<ArtistRef>> watchPeople(int copyrightId) {
    return db.customSelect(
      '''
      SELECT a.id AS id, a.name AS name, im.stored_path AS image_path
      FROM artists a
      LEFT JOIN images im ON im.id = a.image_id
      WHERE (a.kind = 'character' AND a.copyright_id = ?1)
         OR (a.kind != 'character' AND
             EXISTS (SELECT 1 FROM track_credits tc
                       JOIN v_track_copyrights vc ON vc.track_id = tc.track_id
                      WHERE tc.artist_id = a.id AND vc.copyright_id = ?1))
      ORDER BY name_order(a.sort_name, a.name), a.name
      ''',
      variables: [Variable(copyrightId)],
      readsFrom: {
        db.artists,
        db.images,
        db.characterVoices,
        db.trackCredits,
        db.tracks,
        db.albums,
      },
    ).watch().map((rows) => [
          for (final row in rows)
            ArtistRef(
              id: row.read<int>('id'),
              name: row.read<String>('name'),
              imagePath: row.read<String?>('image_path'),
            ),
        ]);
  }

  /// Who is in a franchise's songs, for its Cast view: each character
  /// credited on one of them and each artist one is about ("theme of"), the
  /// franchise's own characters too even without a song, and the links
  /// between them and the songs.
  ///
  /// A character's credit on a song is what makes it theirs; an artist who is
  /// not a character is in only by a song about them -- a composer's own
  /// credits are the Artists row's business, not the Cast's.
  Stream<(List<CastPerson>, List<CastLink>)> watchCast(int copyrightId) {
    return db.customSelect(
      '''
      SELECT tc.artist_id AS artist_id, tc.track_id AS track_id, 0 AS theme
      FROM track_credits tc
      JOIN artists a ON a.id = tc.artist_id AND a.kind = 'character'
      WHERE tc.track_id IN (SELECT track_id FROM v_track_copyrights
                             WHERE copyright_id = ?1)
      UNION
      SELECT ts.artist_id, ts.track_id, 1
      FROM track_subjects ts
      WHERE ts.track_id IN (SELECT track_id FROM v_track_copyrights
                             WHERE copyright_id = ?1)
      ''',
      variables: [Variable(copyrightId)],
      readsFrom: {
        db.trackCredits,
        db.trackSubjects,
        db.artists,
        db.tracks,
        db.albums,
        db.characterVoices,
        db.images,
      },
    ).watch().asyncMap((rows) async {
      final links = [
        for (final row in rows)
          CastLink(
            artistId: row.read<int>('artist_id'),
            trackId: row.read<int>('track_id'),
            isTheme: row.read<int>('theme') == 1,
          ),
      ];
      final ids = {for (final l in links) l.artistId};
      final people = await db.customSelect(
        '''
        SELECT a.id AS id, a.name AS name, a.kind AS kind,
               im.stored_path AS image_path
        FROM artists a
        LEFT JOIN images im ON im.id = a.image_id
        WHERE (a.kind = 'character' AND a.copyright_id = ?1)
           OR a.id IN (SELECT value FROM json_each(?2))
        ''',
        variables: [Variable(copyrightId), Variable('[${ids.join(',')}]')],
        readsFrom: {db.artists, db.images},
      ).get();
      final voices = <int, List<String>>{};
      for (final row in await db.customSelect(
        '''
        SELECT cv.character_id AS character_id, a.name AS name
        FROM character_voices cv
        JOIN artists a ON a.id = cv.actor_id
        WHERE cv.character_id IN (SELECT value FROM json_each(?1))
        ORDER BY cv.character_id, cv.sort_order, cv.id
        ''',
        variables: [
          Variable('[${[for (final p in people) p.read<int>('id')].join(',')}]'),
        ],
        readsFrom: {db.characterVoices, db.artists},
      ).get()) {
        voices
            .putIfAbsent(row.read<int>('character_id'), () => [])
            .add(row.read<String>('name'));
      }
      return (
        [
          for (final row in people)
            CastPerson(
              artistId: row.read<int>('id'),
              name: row.read<String>('name'),
              imagePath: row.read<String?>('image_path'),
              isCharacter: row.read<String>('kind') == 'character',
              voices: voices[row.read<int>('id')] ?? const [],
            ),
        ],
        links,
      );
    });
  }

  /// Everything the copyright editor shows.
  Stream<CopyrightEdit?> watchCopyrightEdit(int id) {
    return db.customSelect(
      '''
      SELECT c.id AS id, c.name AS name, c.description AS description,
             im.stored_path AS image_path
      FROM copyrights c
      LEFT JOIN images im ON im.id = c.image_id
      WHERE c.id = ?1
      ''',
      variables: [Variable(id)],
      readsFrom: {
        db.copyrights,
        db.copyrightAliases,
        db.images,
        db.artists,
        db.characterVoices,
      },
    ).watchSingleOrNull().asyncMap((row) async {
      if (row == null) return null;
      final counts = await db.customSelect(
        '''
        SELECT
          (SELECT COUNT(DISTINCT track_id) FROM v_track_copyrights
            WHERE copyright_id = ?1) AS tracks,
          (SELECT COUNT(DISTINCT album_id) FROM v_album_copyrights
            WHERE copyright_id = ?1) AS albums
        ''',
        variables: [Variable(id)],
        readsFrom: {db.tracks, db.albums, db.trackCredits, db.artists},
      ).getSingle();
      final characters = await watchCharacters(id).first;
      return CopyrightEdit(
        id: row.read<int>('id'),
        name: row.read<String>('name'),
        description: row.read<String?>('description'),
        imagePath: row.read<String?>('image_path'),
        aliases: await _aliasesOf(id),
        characters: characters,
        trackCount: counts.read<int>('tracks'),
        albumCount: counts.read<int>('albums'),
      );
    });
  }

  Future<List<AliasRow>> _aliasesOf(int id) async {
    final rows = await db.customSelect(
      'SELECT id, alias, kind, locale FROM copyright_aliases '
      'WHERE copyright_id = ?1 ORDER BY alias',
      variables: [Variable(id)],
      readsFrom: {db.copyrightAliases},
    ).get();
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

  /// Copyrights whose name or another title matches [query], for pickers. An
  /// empty query lists them all: a library has a handful of franchises, not
  /// thousands, and typing to find one of five is work the list could do.
  Future<List<({int id, String name, int characterCount})>> find(
    String query, {
    Set<int> exclude = const {},
  }) async {
    final key = normalizeKey(query);
    final rows = await db.customSelect(
      '''
      SELECT DISTINCT c.id AS id, c.name AS name,
        (SELECT COUNT(*) FROM artists ch
          WHERE ch.copyright_id = c.id AND ch.kind = 'character')
          AS character_count
      FROM copyrights c
      LEFT JOIN copyright_aliases ca ON ca.copyright_id = c.id
      WHERE ?1 = '' OR c.name_key LIKE ?2 OR ca.alias_key LIKE ?2
      ORDER BY (c.name_key = ?1) DESC, name_order(c.name, NULL)
      LIMIT 30
      ''',
      variables: [Variable(key), Variable('%$key%')],
      readsFrom: {db.copyrights, db.copyrightAliases, db.artists},
    ).get();
    return [
      for (final row in rows)
        if (!exclude.contains(row.read<int>('id')))
          (
            id: row.read<int>('id'),
            name: row.read<String>('name'),
            characterCount: row.read<int>('character_count'),
          ),
    ];
  }

  /// Characters whose name or another name matches [query], for the query box's
  /// suggestions. Nothing for a query that folds to nothing.
  Future<List<({int id, String name, String? copyrightName})>> findCharacters(
    String query, {
    int limit = 20,
  }) async {
    final key = normalizeKey(query);
    if (key.isEmpty) return const [];
    final rows = await db.customSelect(
      '''
      SELECT DISTINCT ch.id AS id, ch.name AS name, c.name AS copyright_name
      FROM artists ch
      LEFT JOIN copyrights c ON c.id = ch.copyright_id
      LEFT JOIN artist_aliases aa ON aa.artist_id = ch.id
      WHERE ch.kind = 'character'
        AND (ch.name_key LIKE ?2 OR aa.alias_key LIKE ?2)
      ORDER BY (ch.name_key = ?1) DESC, name_order(ch.name, NULL)
      LIMIT $limit
      ''',
      variables: [Variable(key), Variable('%$key%')],
      readsFrom: {db.artists, db.artistAliases, db.copyrights},
    ).get();
    return [
      for (final row in rows)
        (
          id: row.read<int>('id'),
          name: row.read<String>('name'),
          copyrightName: row.read<String?>('copyright_name'),
        ),
    ];
  }

  /// Artists who play at least one character, whose name or another name matches
  /// [query], with how many they play -- for the query box's suggestions.
  Future<List<({int id, String name, int roleCount})>> findVoices(
    String query, {
    int limit = 20,
  }) async {
    final key = normalizeKey(query);
    if (key.isEmpty) return const [];
    final rows = await db.customSelect(
      '''
      SELECT DISTINCT a.id AS id, a.name AS name,
        (SELECT COUNT(*) FROM character_voices cv
           JOIN artists ch ON ch.id = cv.character_id
          WHERE cv.actor_id = a.id AND ch.kind = 'character') AS role_count
      FROM artists a
      LEFT JOIN artist_aliases aa ON aa.artist_id = a.id
      WHERE (a.name_key LIKE ?2 OR aa.alias_key LIKE ?2)
        AND EXISTS (SELECT 1 FROM character_voices cv
                      JOIN artists ch ON ch.id = cv.character_id
                     WHERE cv.actor_id = a.id AND ch.kind = 'character')
      ORDER BY (a.name_key = ?1) DESC, name_order(a.name, NULL)
      LIMIT $limit
      ''',
      variables: [Variable(key), Variable('%$key%')],
      readsFrom: {db.artists, db.artistAliases, db.characterVoices},
    ).get();
    return [
      for (final row in rows)
        (
          id: row.read<int>('id'),
          name: row.read<String>('name'),
          roleCount: row.read<int>('role_count'),
        ),
    ];
  }

  /// Every artist that is a character, so a picker looking for the *real* artist
  /// behind one can leave them out.
  Future<Set<int>> characterIds() async {
    final rows = await db.customSelect(
      "SELECT id FROM artists WHERE kind = 'character'",
      readsFrom: {db.artists},
    ).get();
    return {for (final row in rows) row.read<int>('id')};
  }

  // ------------------------------------------------------------------ writing

  /// Makes a copyright called [name] and returns its id -- or returns the id of
  /// the one that already goes by that name, so a picker that is asked to create
  /// what is already there simply finds it. Null for a name that folds to
  /// nothing, which has no key to be found by.
  Future<int?> create(String name) async {
    final trimmed = name.trim();
    final key = normalizeKey(trimmed);
    if (key.isEmpty) return null;

    final existing = await _idOfKey(key);
    if (existing != null) return existing;

    final id = await db.into(db.copyrights).insert(
          CopyrightsCompanion.insert(name: trimmed, nameKey: key),
        );
    await searchIndexer.reindexEntity(SearchEntity.copyright, id);
    return id;
  }

  Future<int?> _idOfKey(String key) async {
    final row = await db.customSelect(
      'SELECT id FROM copyrights WHERE name_key = ?1',
      variables: [Variable(key)],
      readsFrom: {db.copyrights},
    ).getSingleOrNull();
    return row?.read<int>('id');
  }

  /// Saves a copyright's name and notes. Returns false when nothing was saved:
  /// the name is empty, or another copyright already goes by it.
  ///
  /// The name it leaves is kept as one of its other titles, as with an album or
  /// an artist: searching the old one still finds it, and a library imported from
  /// a computer that still calls it that finds it too.
  Future<bool> save(int id, {required String name, String? description}) async {
    final trimmed = name.trim();
    final key = normalizeKey(trimmed);
    if (key.isEmpty) return false;
    final clash = await _idOfKey(key);
    if (clash != null && clash != id) return false;

    var saved = false;
    var renamed = false;
    await db.transaction(() async {
      final before = await (db.select(db.copyrights)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (before == null) return;

      await (db.update(db.copyrights)..where((t) => t.id.equals(id))).write(
        CopyrightsCompanion(
          name: Value(trimmed),
          nameKey: Value(key),
          description: Value(_orNull(description)),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
      await _keepFormerName(id, before.name, key);
      saved = true;
      renamed = before.nameKey != key;
    });
    if (!saved) return false;

    await _reindex(copyrights: [id]);
    // A character's search text includes its franchise's name.
    if (renamed) await _reindex(artists: await _charactersOf(id));
    return true;
  }

  /// Keeps the name a copyright had as one of its other titles -- see
  /// `EditRepository._keepFormerName` for the reasoning, which is the same.
  Future<void> _keepFormerName(int id, String formerName, String newKey) async {
    final formerKey = normalizeKey(formerName);
    if (formerKey == newKey) return;

    await (db.delete(db.copyrightAliases)
          ..where((a) => a.copyrightId.equals(id) & a.aliasKey.equals(newKey)))
        .go();
    if (formerKey.isEmpty) return;

    await db.into(db.copyrightAliases).insert(
          CopyrightAliasesCompanion.insert(
            copyrightId: id,
            alias: formerName,
            aliasKey: formerKey,
            kind: const Value(AliasKind.formerName),
            source: const Value(DataSource.user),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  /// Adds another title, ignoring one that is already there or is the name.
  Future<void> addAlias(
    int copyrightId,
    String alias, {
    AliasKind kind = AliasKind.alias,
    String? locale,
  }) async {
    final trimmed = alias.trim();
    final key = normalizeKey(trimmed);
    if (key.isEmpty) return;
    final own = await (db.select(db.copyrights)
          ..where((t) => t.id.equals(copyrightId)))
        .getSingleOrNull();
    if (own == null || own.nameKey == key) return;

    await db.into(db.copyrightAliases).insert(
          CopyrightAliasesCompanion.insert(
            copyrightId: copyrightId,
            alias: trimmed,
            aliasKey: key,
            kind: Value(kind),
            locale: Value(_orNull(locale)),
            source: const Value(DataSource.user),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    await _reindex(copyrights: [copyrightId]);
  }

  Future<void> removeAlias(int aliasId) async {
    final row = await (db.select(db.copyrightAliases)
          ..where((t) => t.id.equals(aliasId)))
        .getSingleOrNull();
    await (db.delete(db.copyrightAliases)..where((t) => t.id.equals(aliasId)))
        .go();
    if (row != null) await _reindex(copyrights: [row.copyrightId]);
  }

  /// Deletes a copyright. Its characters, albums and songs stay -- they only stop
  /// belonging to it -- and so does everything else about them.
  ///
  /// The tiles pinning it to the home page go with it: a tile has nothing left to
  /// open, and the page already hides one that points at nothing, so without this
  /// they would sit in the table unseen for good.
  Future<void> delete(int id) async {
    final characters = await _charactersOf(id);
    await db.transaction(() async {
      await db.customUpdate(
        "DELETE FROM home_items WHERE kind = 'copyright' AND ref_id = ?1",
        variables: [Variable(id)],
        updates: {db.homeItems},
        updateKind: UpdateKind.delete,
      );
      // The links on artists, albums and songs are cleared by the foreign key
      // (ON DELETE SET NULL), and its other titles go with it (CASCADE). A typed
      // delete rather than raw SQL: drift derives from the table definitions that
      // it updates those tables too -- `streamUpdateRules` in database.g.dart -- so
      // the lists showing them refresh without anybody listing them here.
      await (db.delete(db.copyrights)..where((t) => t.id.equals(id))).go();
    });
    await searchIndexer.removeEntity(SearchEntity.copyright, id);
    await _reindex(artists: characters);
  }

  Future<List<int>> _charactersOf(int copyrightId) async {
    final rows = await db.customSelect(
      "SELECT id FROM artists WHERE copyright_id = ?1 AND kind = 'character'",
      variables: [Variable(copyrightId)],
      readsFrom: {db.artists},
    ).get();
    return [for (final row in rows) row.read<int>('id')];
  }

  /// Makes an artist a fictional character. Everything else about them stays as
  /// it was; they gain somewhere to say whose voice they are and where from.
  Future<void> defineCharacter(int artistId) =>
      setArtistKind(artistId, ArtistKind.character);

  /// Changes what kind of artist this is, outside the editor's form -- for the
  /// buttons that do it in one step. A franchise the artist was given stays on
  /// it, so changing the kind away and back forgets nothing.
  Future<void> setArtistKind(int artistId, ArtistKind kind) async {
    final before = await (db.select(db.artists)
          ..where((t) => t.id.equals(artistId)))
        .getSingleOrNull();
    if (before == null || before.kind == kind) return;

    await (db.update(db.artists)..where((t) => t.id.equals(artistId))).write(
      ArtistsCompanion(
        kind: Value(kind),
        isVerified: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await _reindex(artists: [artistId]);
    // Their franchise lists its characters, and the people who play them carry
    // the names too.
    await searchIndexer.reindexArtistNeighbours(artistId);
  }

  /// Puts a character in a franchise, or takes it out of one when [copyrightId]
  /// is null.
  Future<void> setCharacterCopyright(int characterId, int? copyrightId) async {
    final before = await (db.select(db.artists)
          ..where((t) => t.id.equals(characterId)))
        .getSingleOrNull();
    if (before == null) return;

    await (db.update(db.artists)..where((t) => t.id.equals(characterId))).write(
      ArtistsCompanion(
        copyrightId: Value(copyrightId),
        isVerified: const Value(true),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    await _reindex(
      artists: [characterId],
      copyrights: [?before.copyrightId, ?copyrightId],
    );
  }

  /// Records that [actorId] plays [characterId]. Returns false for an artist
  /// being their own voice, which is no link at all.
  Future<bool> addVoice(int characterId, int actorId) async {
    if (characterId == actorId) return false;
    final next = await db.customSelect(
      'SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM character_voices '
      'WHERE character_id = ?1',
      variables: [Variable(characterId)],
      readsFrom: {db.characterVoices},
    ).getSingle();
    await db.into(db.characterVoices).insert(
          CharacterVoicesCompanion.insert(
            characterId: characterId,
            actorId: actorId,
            sortOrder: Value(next.read<int>('n')),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    await _reindexAround(characterId, actorId);
    return true;
  }

  Future<void> removeVoice(int characterId, int actorId) async {
    await (db.delete(db.characterVoices)
          ..where((t) =>
              t.characterId.equals(characterId) & t.actorId.equals(actorId)))
        .go();
    await _reindexAround(characterId, actorId);
  }

  /// The character, the actor and the character's franchise all carry text
  /// built from this link.
  Future<void> _reindexAround(int characterId, int actorId) async {
    final character = await (db.select(db.artists)
          ..where((t) => t.id.equals(characterId)))
        .getSingleOrNull();
    await _reindex(
      artists: [characterId, actorId],
      copyrights: [if (character?.copyrightId != null) character!.copyrightId!],
    );
  }

  /// Files an album under a franchise, or takes it out of one.
  ///
  /// [verified] is the mark a rescan respects; filing by hand sets it. Only
  /// undo passes false, to put back an album that was never edited by hand.
  Future<void> setAlbumCopyright(int albumId, int? copyrightId, {bool verified = true}) async {
    await (db.update(db.albums)..where((t) => t.id.equals(albumId))).write(
      AlbumsCompanion(
        copyrightId: Value(copyrightId),
        isVerified: Value(verified),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  /// Files a song under a franchise of its own, apart from its album's, or
  /// clears it so the song follows its album again.
  Future<void> setTrackCopyright(int trackId, int? copyrightId, {bool verified = true}) async {
    await (db.update(db.tracks)..where((t) => t.id.equals(trackId))).write(
      TracksCompanion(
        copyrightId: Value(copyrightId),
        isVerified: Value(verified),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  /// Whether an album (or, with [track], a track) carries the verified mark
  /// that keeps a rescan from overwriting it.
  Future<bool> isVerified(int id, {bool track = false}) async {
    final row = await db.customSelect(
      'SELECT is_verified FROM ${track ? 'tracks' : 'albums'} WHERE id = ?1',
      variables: [Variable(id)],
      readsFrom: {track ? db.tracks : db.albums},
    ).getSingleOrNull();
    return row?.read<int>('is_verified') == 1;
  }

  /// The franchise an album was filed under, and the one a track was.
  Future<({int? id, String? name})> copyrightOfAlbum(int albumId) =>
      _copyrightOf('albums', albumId);

  Future<({int? id, String? name})> copyrightOfTrack(int trackId) =>
      _copyrightOf('tracks', trackId);

  Future<({int? id, String? name})> _copyrightOf(String table, int id) async {
    final row = await db.customSelect(
      'SELECT c.id AS id, c.name AS name FROM $table x '
      'JOIN copyrights c ON c.id = x.copyright_id WHERE x.id = ?1',
      variables: [Variable(id)],
      readsFrom: {db.albums, db.tracks, db.copyrights},
    ).getSingleOrNull();
    return (id: row?.read<int>('id'), name: row?.read<String>('name'));
  }

  Future<void> _reindex({
    Iterable<int> artists = const [],
    Iterable<int> copyrights = const [],
  }) async {
    for (final id in artists.toSet()) {
      await searchIndexer.reindexEntity(SearchEntity.artist, id);
    }
    for (final id in copyrights.toSet()) {
      await searchIndexer.reindexEntity(SearchEntity.copyright, id);
    }
  }

  static String? _orNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// Splits a unit-separated list, the way the other repositories do: names
  /// contain commas, so a comma would cut one in half.
  static List<String> _names(String joined) =>
      joined.isEmpty ? const [] : joined.split('\x1F');
}
