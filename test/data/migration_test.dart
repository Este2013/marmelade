import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/lyrics_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

/// The upgrade path, which runs against a real library rather than a fresh one.
///
/// A fresh install never exercises `onUpgrade`, so the only way it gets tested
/// is deliberately: build a database shaped like an older version, open it with
/// the current code, and check that what was added is there and what was
/// already there survived.
///
/// "Shaped like an older version" is made by standing up the current schema and
/// winding it back, which is the only way to get one without keeping a copy of
/// every schema ever shipped. Each step below therefore has to undo exactly
/// what its migration does.
void main() {
  /// Undoes what the v17 migration added: a franchise's parts and the songs
  /// in each.
  /// Undoes what the v19 migration added: how each kind of version looks.
  /// Undoes what the v23 migration added: maps.
  Future<void> undoV23(MarmeladeDatabase db) async {
    await db.customStatement('DROP INDEX idx_part_links_to');
    await db.customStatement('DROP TABLE part_links');
    await db.customStatement('ALTER TABLE copyright_parts DROP COLUMN map_shape');
  }

  /// Undoes what the v22 migration added: who a song is about.
  Future<void> undoV22(MarmeladeDatabase db) async {
    await db.customStatement('DROP INDEX idx_track_subjects_artist');
    await db.customStatement('DROP TABLE track_subjects');
  }

  /// Undoes what the v21 migration added: a picture of a part's place.
  Future<void> undoV21(MarmeladeDatabase db) async {
    await db.customStatement('ALTER TABLE copyright_parts DROP COLUMN image_id');
  }

  /// Undoes what the v20 migration added: a part's place on the Path.
  Future<void> undoV20(MarmeladeDatabase db) async {
    await db.customStatement('ALTER TABLE copyright_parts DROP COLUMN branch_of');
    await db.customStatement('ALTER TABLE copyright_parts DROP COLUMN height');
  }

  Future<void> undoV19(MarmeladeDatabase db) async {
    await db.customStatement('DROP TABLE version_looks');
  }

  /// Undoes what the v18 migration added: version groups.
  Future<void> undoV18(MarmeladeDatabase db) async {
    await db.customStatement('DROP INDEX idx_version_group_tracks_track');
    await db.customStatement('DROP TABLE version_group_tracks');
    await db.customStatement('DROP TABLE version_groups');
  }

  Future<void> undoV17(MarmeladeDatabase db) async {
    for (final index in [
      'idx_copyright_part_tracks_track',
      'idx_copyright_parts_parent',
      'idx_copyright_parts_copyright',
    ]) {
      await db.customStatement('DROP INDEX $index');
    }
    await db.customStatement('DROP TABLE copyright_part_tracks');
    await db.customStatement('DROP TABLE copyright_parts');
  }

  /// Undoes what the v16 migration added: the control API's journal.
  Future<void> undoV16(MarmeladeDatabase db) async {
    await db.customStatement('DROP INDEX idx_control_changes_status');
    await db.customStatement('DROP TABLE control_changes');
  }

  /// Undoes what the v15 migration added -- franchises, the people who play a
  /// character, and the franchise link on artists, albums and songs.
  ///
  /// Always first, before a test's own winding: the newest migration is undone
  /// before the one under it, and the views that read these columns have to go
  /// before the columns do, or SQLite refuses every ALTER TABLE after.
  Future<void> undoV15(MarmeladeDatabase db) async {
    // Reads character_voices and the artists' kind, so it goes first too.
    await db.customStatement('DROP VIEW IF EXISTS v_artist_albums');
    await db.customStatement('DROP VIEW IF EXISTS v_artist_tracks');
    await db.customStatement('DROP VIEW IF EXISTS v_track_copyrights');
    await db.customStatement('DROP VIEW IF EXISTS v_album_copyrights');
    for (final index in [
      'idx_artists_copyright',
      'idx_albums_copyright',
      'idx_tracks_copyright',
    ]) {
      await db.customStatement('DROP INDEX $index');
    }
    for (final table in ['artists', 'albums', 'tracks']) {
      await db.customStatement('ALTER TABLE $table DROP COLUMN copyright_id');
    }
    await db.customStatement('DROP TABLE character_voices');
    await db.customStatement('DROP TABLE copyright_aliases');
    await db.customStatement('DROP TABLE copyrights');
  }

  /// Opens [file] with the current schema, runs [wind] to make it look older,
  /// then reopens it so `onUpgrade` runs.
  ///
  /// [wind] finds the database already wound back to v14: see [undoV15].
  Future<MarmeladeDatabase> reopenAfter(
    sqlite3.Database file,
    Future<void> Function(MarmeladeDatabase db) wind,
  ) async {
    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    await undoV20(db);
    await undoV19(db);
    await undoV18(db);
    await undoV17(db);
    await undoV16(db);
    await undoV15(db);
    await wind(db);
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    return db;
  }

  Future<int> versionOf(MarmeladeDatabase db) => db
      .customSelect('PRAGMA user_version')
      .getSingle()
      .then((row) => row.data.values.first as int);

  Future<Set<String>> columnsOf(MarmeladeDatabase db, String table) async {
    final rows = await db.customSelect('PRAGMA table_info($table)').get();
    return {for (final row in rows) row.read<String>('name')};
  }

  Future<bool> hasTable(MarmeladeDatabase db, String name) async {
    final row = await db
        .customSelect(
          "SELECT COUNT(*) AS n FROM sqlite_master WHERE name = '$name'",
        )
        .getSingle();
    return row.read<int>('n') > 0;
  }

  test('v1 upgrades all the way, keeping what was there', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    late int playlistId;
    late int tagId;

    final db = await reopenAfter(file, (db) async {
      // Something worth preserving across two migrations.
      playlistId = await db.into(db.playlists).insert(
            PlaylistsCompanion.insert(name: 'Keep me', nameKey: 'keep me'),
          );
      tagId = await db.into(db.tags).insert(
            TagsCompanion.insert(name: 'Workout', nameKey: 'workout'),
          );

      // Undo v12 first: dropping playlist_tags below breaks a view that reads
      // it, and SQLite refuses every ALTER TABLE while the schema is broken.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      // Undo v3, then v2.
      await db.customStatement('DROP TABLE playlist_track_order');
      await db.customStatement('ALTER TABLE playlists DROP COLUMN group_by');
      await db.customStatement(
        'ALTER TABLE playlists DROP COLUMN sort_descending',
      );
      await db.customStatement('ALTER TABLE playlists DROP COLUMN display_sort');
      await db.customStatement('DROP TABLE playlist_tags');
      // Undo v4.
      await db.customStatement('DROP TABLE home_items');
      await db.customStatement('DROP TABLE home_sections');
      await db.customStatement('PRAGMA user_version = 1');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await hasTable(db, 'playlist_tags'), isTrue);
    expect(await hasTable(db, 'playlist_track_order'), isTrue);
    expect(await hasTable(db, 'home_sections'), isTrue);
    expect(await hasTable(db, 'home_items'), isTrue);
    expect(
      await columnsOf(db, 'playlists'),
      containsAll(['display_sort', 'sort_descending', 'group_by']),
    );

    // Usable, not merely present.
    await db.into(db.playlistTags).insert(
          PlaylistTagsCompanion.insert(playlistId: playlistId, tagId: tagId),
        );
    final tagged =
        await db.customSelect('SELECT COUNT(*) AS n FROM playlist_tags')
            .getSingle();
    expect(tagged.read<int>('n'), 1);

    // And nothing that was there before was lost.
    final playlists = await db
        .customSelect('SELECT name, display_sort FROM playlists')
        .get();
    expect(playlists.single.read<String>('name'), 'Keep me');
    // The added column takes its default on rows that predate it, rather than
    // arriving null and breaking every read.
    expect(playlists.single.read<String>('display_sort'), 'added');
  });

  test('v2 upgrades to v3 without disturbing a playlist', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final id = await db.into(db.playlists).insert(
            PlaylistsCompanion.insert(name: 'Mine', nameKey: 'mine'),
          );
      final trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Song', nameKey: 'song'),
          );
      await db.into(db.playlistItems).insert(
            PlaylistItemsCompanion.insert(
              playlistId: id,
              trackId: Value(trackId),
              position: 0,
            ),
          );

      await db.customStatement('DROP TABLE playlist_track_order');
      await db.customStatement('ALTER TABLE playlists DROP COLUMN group_by');
      await db.customStatement(
        'ALTER TABLE playlists DROP COLUMN sort_descending',
      );
      await db.customStatement('ALTER TABLE playlists DROP COLUMN display_sort');
      await db.customStatement('DROP TABLE home_items');
      await db.customStatement('DROP TABLE home_sections');
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 2');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await hasTable(db, 'playlist_track_order'), isTrue);

    final rows = await db
        .customSelect(
          'SELECT p.name AS name, p.display_sort AS sort, p.group_by AS grouped,'
          ' (SELECT COUNT(*) FROM playlist_items i '
          '   WHERE i.playlist_id = p.id) AS items '
          'FROM playlists p',
        )
        .getSingle();
    expect(rows.read<String>('name'), 'Mine');
    expect(rows.read<int>('items'), 1);
    // The defaults are the old behaviour: a playlist stays in the order things
    // were added, ungrouped, until someone says otherwise.
    expect(rows.read<String>('sort'), 'added');
    expect(rows.read<String>('grouped'), 'none');
  });

  test('v3 gains a home page with its one section already on it', () async {
    // An existing library must not arrive at a home page that is simply
    // blank: an empty home page and a broken one look identical, so the
    // upgrade seeds the same starting section a fresh install gets.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      await db.customStatement('DROP TABLE home_items');
      await db.customStatement('DROP TABLE home_sections');
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 3');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);

    final sections = await db
        .customSelect('SELECT title, source, layout FROM home_sections')
        .get();
    expect(sections, hasLength(1));
    expect(sections.single.read<String>('source'), 'recentlyPlayed');
    expect(sections.single.read<String>('title'), 'Recently played');
  });

  test('a home item is taken with its section, not orphaned', () async {
    // The cascade is the only thing keeping a removed section from leaving
    // its items behind as rows nothing can reach or clean up.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    addTearDown(db.close);
    await db.customSelect('SELECT 1').get();

    final sectionId = await db.into(db.homeSections).insert(
          HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
        );
    final groupId = await db.into(db.homeItems).insert(
          HomeItemsCompanion.insert(
            sectionId: sectionId,
            position: 1000,
            kind: HomeItemKind.collection,
            label: const Value('A group'),
          ),
        );
    await db.into(db.homeItems).insert(
          HomeItemsCompanion.insert(
            sectionId: sectionId,
            parentId: Value(groupId),
            position: 1000,
            kind: HomeItemKind.album,
            refId: const Value(1),
          ),
        );

    await (db.delete(db.homeSections)..where((s) => s.id.equals(sectionId)))
        .go();

    final left =
        await db.customSelect('SELECT COUNT(*) AS n FROM home_items').getSingle();
    expect(left.read<int>('n'), 0, reason: 'nested items go too');
  });

  test('v4 renames a group item to a collection, keeping it', () async {
    // The kind is stored by name, and a name this code does not recognise is
    // dropped when the page is read -- so without this step an existing
    // home page would quietly lose every collection on it.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.collection,
              label: const Value('Soundtracks'),
            ),
          );
      // Wind it back to what v4 would have written: the old kind name, and
      // without the two columns v6 adds.
      await db.customStatement(
        "UPDATE home_items SET kind = 'group' WHERE kind = 'collection'",
      );
      await db.customStatement(
        'ALTER TABLE home_sections DROP COLUMN collapsed',
      );
      await db.customStatement('ALTER TABLE home_sections DROP COLUMN icon');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_type');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_sort');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN artwork_mode');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN quadrant_images',
      );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN collapsed');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 4');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final items =
        await db.customSelect('SELECT kind, label FROM home_items').get();
    expect(items.single.read<String>('kind'), 'collection');
    expect(items.single.read<String>('label'), 'Soundtracks');
  });

  test('v5 gains somewhere to store a collapsed section and its icon',
      () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.customStatement(
        'ALTER TABLE home_sections DROP COLUMN collapsed',
      );
      await db.customStatement('ALTER TABLE home_sections DROP COLUMN icon');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_type');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_sort');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN artwork_mode');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN quadrant_images',
      );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN collapsed');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 5');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(
      await columnsOf(db, 'home_sections'),
      containsAll(['collapsed', 'icon']),
    );
    // Usable, and defaulted to what an existing section should look like.
    // A fresh database seeds a section of its own, so the one this test
    // wrote has to be asked for by name.
    final row = await db
        .customSelect(
          "SELECT title, collapsed, icon FROM home_sections "
          "WHERE title = 'Mine'",
        )
        .getSingle();
    expect(row.read<String>('title'), 'Mine');
    expect(row.read<bool>('collapsed'), isFalse);
    expect(row.read<int?>('icon'), isNull);
  });

  test('v6 pins an existing search to songs, not to the new default',
      () async {
    // A search written before v7 could only mean songs. Letting the column
    // default turn it into an album search would change what somebody's home
    // page shows, under them, without them touching it.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.query,
              label: const Value('Old search'),
              query: const Value('tag:hardcore'),
            ),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 2000,
              kind: HomeItemKind.album,
              refId: const Value(1),
            ),
          );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_type');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_sort');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN artwork_mode');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN quadrant_images',
      );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN collapsed');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 6');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final rows = await db
        .customSelect('SELECT kind, query_type FROM home_items ORDER BY position')
        .get();
    expect(rows.first.read<String>('query_type'), 'track');
    // Only searches are touched; the column on everything else is meaningless
    // and left at whatever the default wrote.
    expect(rows.last.read<String>('kind'), 'album');
  });

  test('v7 gains somewhere to store how a search is ordered', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.query,
              query: const Value('tag:hardcore'),
            ),
          );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN query_sort');
      await db.customStatement('ALTER TABLE home_items DROP COLUMN artwork_mode');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN quadrant_images',
      );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN collapsed');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 7');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    // "As found" is what every search did before there was a choice.
    final row = await db
        .customSelect('SELECT query_sort FROM home_items')
        .getSingle();
    expect(row.read<String>('query_sort'), 'matched');
  });

  test('v8 moves a hand-picked collection picture to the whole tile',
      () async {
    // Before the mode existed, choosing a picture put it in the first
    // quarter of a mosaic -- which is not what choosing a picture means, and
    // is the bug this column was added to fix.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final imageId = await db.into(db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc',
              storedPath: 'ab/abc.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.collection,
              label: const Value('Chosen'),
              imageId: Value(imageId),
            ),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 2000,
              kind: HomeItemKind.collection,
              label: const Value('Composed'),
            ),
          );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN artwork_mode',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN quadrant_images',
      );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN collapsed');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 8');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final rows = await db
        .customSelect(
          'SELECT label, artwork_mode FROM home_items ORDER BY position',
        )
        .get();
    expect(rows.first.read<String>('artwork_mode'), 'single');
    // One that never had a picture keeps composing one.
    expect(rows.last.read<String>('artwork_mode'), 'quadrant');
  });

  test('v9 gains somewhere to roll a search up', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.query,
              query: const Value('tag:hardcore'),
            ),
          );
      await db.customStatement('ALTER TABLE home_items DROP COLUMN collapsed');
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 9');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    // Open is what every block already was.
    final row =
        await db.customSelect('SELECT collapsed FROM home_items').getSingle();
    expect(row.read<bool>('collapsed'), isFalse);
  });

  test('v10 keeps a Z-to-A search ordered Z to A', () async {
    // v11 made the direction a flag, which left `nameDescending` saying the
    // same thing twice. The value is gone, and an unrecognised sort reads
    // back as "as found" -- so without the rewrite a search somebody put in
    // reverse would quietly come back in whatever order the rule found
    // things in, on a page they never touched.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      // Written as raw SQL: the value no longer exists to be named in Dart,
      // which is the whole situation being tested.
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.query,
              query: const Value('tag:hardcore'),
            ),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 2000,
              kind: HomeItemKind.query,
              query: const Value('tag:ambient'),
            ),
          );
      await db.customStatement(
        "UPDATE home_items SET query_sort = 'nameDescending' "
        "WHERE position = 1000",
      );
      await db.customStatement(
        "UPDATE home_items SET query_sort = 'releaseYear' WHERE position = 2000",
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_inverted',
      );
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      // Undo v12.
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 10');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final rows = await db
        .customSelect(
          'SELECT query_sort, query_inverted FROM home_items ORDER BY position',
        )
        .get();
    expect(rows.first.read<String>('query_sort'), 'name');
    expect(rows.first.read<bool>('query_inverted'), isTrue);
    // Every other order is left alone, facing the way it always faced.
    expect(rows.last.read<String>('query_sort'), 'releaseYear');
    expect(rows.last.read<bool>('query_inverted'), isFalse);
  });

  test("v11 gains somewhere to keep a track's translations in order",
      () async {
    // Nothing is backfilled: a translation nobody has arranged has no place of
    // its own, and has to keep reading back in the language order it always
    // did -- otherwise upgrading would reshuffle lyrics nobody touched.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    late int trackId;
    final db = await reopenAfter(file, (db) async {
      trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Song', nameKey: 'song'),
          );
      // Inserted out of order on purpose, so the order read back is the
      // query's doing and not the insert's.
      for (final language in ['ja', null, 'fr', 'en']) {
        await db.into(db.lyrics).insert(
              LyricsCompanion.insert(
                trackId: trackId,
                language: Value(language),
                content: Value('words in ${language ?? 'the original'}'),
              ),
            );
      }
      // Undo v13: the home page's search columns.
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      await db.customStatement('ALTER TABLE lyrics DROP COLUMN position');
      await db.customStatement('PRAGMA user_version = 11');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await columnsOf(db, 'lyrics'), contains('position'));

    final stored = await LyricsRepository(db).watch(trackId).first;
    expect(stored.original!.raw, 'words in the original');
    expect(stored.translations.map((t) => t.language), ['en', 'fr', 'ja']);

    final arranged = await db
        .customSelect('SELECT COUNT(*) AS n FROM lyrics WHERE position IS NOT NULL')
        .getSingle();
    expect(arranged.read<int>('n'), 0);
  });

  test('v12 gains somewhere to say how a search is grouped and what it leaves out',
      () async {
    // Both start off, which is what every search already did: one run, with
    // nothing removed. A search somebody wrote before these existed has to come
    // back showing exactly what it showed, on a page they never touched.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.query,
              query: const Value('tag:hardcore'),
              queryType: const Value(HomeQueryType.track),
              querySort: const Value(HomeQuerySort.name),
            ),
          );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_group',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_exclude_duplicates',
      );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      await db.customStatement('PRAGMA user_version = 12');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(
      await columnsOf(db, 'home_items'),
      containsAll(['query_group', 'query_exclude_duplicates']),
    );

    final row = await db
        .customSelect(
          'SELECT query, query_type, query_sort, query_group, '
          'query_exclude_duplicates FROM home_items',
        )
        .getSingle();
    // What was there survived...
    expect(row.read<String>('query'), 'tag:hardcore');
    expect(row.read<String>('query_type'), 'track');
    expect(row.read<String>('query_sort'), 'name');
    // ...and the additions read as "off" rather than arriving null.
    expect(row.read<String>('query_group'), 'none');
    expect(row.read<bool>('query_exclude_duplicates'), isFalse);
  });

  test('v13 lets a search be a tile, and marks the ones on the page as tiles',
      () async {
    // A search at the top of a section has only ever been a tile -- it is
    // the one place there is no inline listing to be had -- so those are marked
    // as one. A search inside a collection has only ever been a block, which is
    // what the column's default says, and nothing else is a search at all.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    late int topId;
    late int insideId;
    late int collectionId;
    final db = await reopenAfter(file, (db) async {
      final sectionId = await db.into(db.homeSections).insert(
            HomeSectionsCompanion.insert(title: 'Mine', position: 1000),
          );
      collectionId = await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 1000,
              kind: HomeItemKind.collection,
            ),
          );
      topId = await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              position: 2000,
              kind: HomeItemKind.query,
              query: const Value('tag:hardcore'),
            ),
          );
      insideId = await db.into(db.homeItems).insert(
            HomeItemsCompanion.insert(
              sectionId: sectionId,
              parentId: Value(collectionId),
              position: 1000,
              kind: HomeItemKind.query,
              query: const Value('tag:hardcore'),
            ),
          );
      await db.customStatement(
        'ALTER TABLE home_items DROP COLUMN query_as_tile',
      );
      await db.customStatement('PRAGMA user_version = 13');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await columnsOf(db, 'home_items'), contains('query_as_tile'));

    Future<bool> asTile(int id) async => (await db
            .customSelect('SELECT query_as_tile AS t FROM home_items WHERE id = ?1',
                variables: [Variable(id)])
            .getSingle())
        .read<bool>('t');

    expect(await asTile(topId), isTrue);
    expect(await asTile(insideId), isFalse);
    // A collection is not a search, so there is nothing for it to be a tile of.
    expect(await asTile(collectionId), isFalse);
  });

  test('v14 gains franchises, characters and who plays them, keeping every '
      'artist, album and song as it was', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    late int artistId;
    late int albumId;
    late int trackId;
    final db = await reopenAfter(file, (db) async {
      // What a library of this version already holds. It has to come through
      // with nothing filed under a franchise, rather than arriving with a link
      // that points nowhere.
      artistId = await db.into(db.artists).insert(
            ArtistsCompanion.insert(
              name: 'Aoi Yuki',
              nameKey: 'aoi yuki',
              kind: const Value(ArtistKind.person),
            ),
          );
      albumId = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Soundtrack',
              nameKey: 'soundtrack',
              albumArtistId: Value(artistId),
            ),
          );
      trackId = await db.into(db.tracks).insert(
            TracksCompanion.insert(
              title: 'Theme',
              nameKey: 'theme',
              albumId: Value(albumId),
            ),
          );
      await db.customStatement('PRAGMA user_version = 14');
    });
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    for (final table in ['copyrights', 'copyright_aliases', 'character_voices']) {
      expect(await hasTable(db, table), isTrue, reason: table);
    }
    for (final table in ['artists', 'albums', 'tracks']) {
      expect(await columnsOf(db, table), contains('copyright_id'), reason: table);
    }
    expect(await hasTable(db, 'v_track_copyrights'), isTrue);
    expect(await hasTable(db, 'v_album_copyrights'), isTrue);
    // The indexes a franchise's lists are read through: without them every one
    // of those is a scan of the whole library.
    for (final index in [
      'idx_artists_copyright',
      'idx_albums_copyright',
      'idx_tracks_copyright',
      'idx_copyright_aliases_key',
      'idx_character_voices_actor',
    ]) {
      expect(await hasTable(db, index), isTrue, reason: index);
    }

    // Nothing that was there was lost, and nothing is in a franchise.
    final artist = await (db.select(db.artists)
          ..where((a) => a.id.equals(artistId)))
        .getSingle();
    expect(artist.name, 'Aoi Yuki');
    expect(artist.copyrightId, isNull);
    final album = await (db.select(db.albums)
          ..where((a) => a.id.equals(albumId)))
        .getSingle();
    expect(album.albumArtistId, artistId);
    expect(album.copyrightId, isNull);
    final track = await (db.select(db.tracks)
          ..where((t) => t.id.equals(trackId)))
        .getSingle();
    expect(track.copyrightId, isNull);
    expect(
      (await db.customSelect('SELECT COUNT(*) AS n FROM v_track_copyrights')
              .getSingle())
          .read<int>('n'),
      0,
    );

    // Usable, not merely present: file the album, and its song follows it, which
    // is the whole reason for the view.
    final franchise = await db.into(db.copyrights).insert(
          CopyrightsCompanion.insert(name: 'Madoka', nameKey: 'madoka'),
        );
    await (db.update(db.albums)..where((a) => a.id.equals(albumId)))
        .write(AlbumsCompanion(copyrightId: Value(franchise)));
    final routes = await db
        .customSelect('SELECT track_id, copyright_id, source FROM v_track_copyrights')
        .get();
    expect(routes.single.read<int>('track_id'), trackId);
    expect(routes.single.read<int>('copyright_id'), franchise);
    expect(routes.single.read<String>('source'), 'album');
  });

  test('v15 gains the control API journal, and nothing else moves', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    // Only the v16 step is wound back here, by hand: reopenAfter winds v15
    // back too, and this test is about the one step on top of it.
    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    await undoV20(db);
    await undoV19(db);
    await undoV18(db);
    await undoV17(db);
    await undoV16(db);
    final artistId = await db.into(db.artists).insert(
          ArtistsCompanion.insert(name: 'Camellia', nameKey: 'camellia'),
        );
    await db.customStatement('PRAGMA user_version = 15');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await hasTable(db, 'control_changes'), isTrue);
    expect(await hasTable(db, 'idx_control_changes_status'), isTrue);
    expect(await columnsOf(db, 'control_changes'), containsAll([
      'client', 'summary', 'status', 'tier', 'ops_json', 'detail_json',
      'inverse_json', 'error', 'created_at', 'decided_at', 'applied_at',
      'undone_at',
    ]));
    final artist = await (db.select(db.artists)
          ..where((a) => a.id.equals(artistId)))
        .getSingle();
    expect(artist.name, 'Camellia');

    // Usable: a change can be written and read back.
    await db.into(db.controlChanges).insert(ControlChangesCompanion.insert(
          client: 'test',
          status: 'pending',
          tier: 'collections',
          opsJson: '[]',
        ));
    expect(await db.select(db.controlChanges).get(), hasLength(1));
  });

  test('v16 gains franchise parts, and nothing else moves', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    await undoV20(db);
    await undoV19(db);
    await undoV18(db);
    await undoV17(db);
    final franchise = await db.into(db.copyrights).insert(
          CopyrightsCompanion.insert(name: 'Hollow Knight', nameKey: 'hollow knight'),
        );
    final trackId = await db.into(db.tracks).insert(
          TracksCompanion.insert(title: 'Greenpath', nameKey: 'greenpath'),
        );
    await db.customStatement('PRAGMA user_version = 16');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    for (final name in [
      'copyright_parts',
      'copyright_part_tracks',
      'idx_copyright_parts_copyright',
      'idx_copyright_parts_parent',
      'idx_copyright_part_tracks_track',
    ]) {
      expect(await hasTable(db, name), isTrue, reason: name);
    }
    expect(
      (await (db.select(db.copyrights)..where((c) => c.id.equals(franchise)))
              .getSingle())
          .name,
      'Hollow Knight',
    );

    // Usable: a part with a part inside it, and a song in that.
    final game = await db.into(db.copyrightParts).insert(
          CopyrightPartsCompanion.insert(copyrightId: franchise, name: 'Hollow Knight'),
        );
    final area = await db.into(db.copyrightParts).insert(
          CopyrightPartsCompanion.insert(
            copyrightId: franchise,
            name: 'Greenpath',
            parentId: Value(game),
            kind: const Value('area'),
          ),
        );
    await db.into(db.copyrightPartTracks).insert(
          CopyrightPartTracksCompanion.insert(partId: area, trackId: trackId),
        );
    // Deleting the game takes its area, and the song's place in it, along.
    await db.customStatement('DELETE FROM copyright_parts WHERE id = $game');
    expect(await db.select(db.copyrightParts).get(), isEmpty);
    expect(await db.select(db.copyrightPartTracks).get(), isEmpty);
  });

  test('v17 gains version groups, and nothing else moves', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    await undoV20(db);
    await undoV19(db);
    await undoV18(db);
    final original = await db.into(db.tracks).insert(
          TracksCompanion.insert(title: 'Alicia', nameKey: 'alicia'),
        );
    final musicBox = await db.into(db.tracks).insert(
          TracksCompanion.insert(
            title: 'Alicia (Music Box)',
            nameKey: 'alicia (music box)',
          ),
        );
    await db.customStatement('PRAGMA user_version = 17');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    for (final name in [
      'version_groups',
      'version_group_tracks',
      'idx_version_group_tracks_track',
      'copyright_parts',
    ]) {
      expect(await hasTable(db, name), isTrue, reason: name);
    }
    expect((await db.select(db.tracks).get()).length, 2);

    // Usable: a song and its music box, and the version goes with the song.
    final group = await db.into(db.versionGroups).insert(
          VersionGroupsCompanion.insert(name: 'Alicia'),
        );
    for (final (track, variant) in [(original, null), (musicBox, 'Music Box')]) {
      await db.into(db.versionGroupTracks).insert(
            VersionGroupTracksCompanion.insert(
              groupId: group,
              trackId: track,
              variant: Value(variant),
            ),
          );
    }
    await db.customStatement('DELETE FROM tracks WHERE id = $musicBox');
    expect(
      [for (final m in await db.select(db.versionGroupTracks).get()) m.trackId],
      [original],
    );
    await db.customStatement('DELETE FROM version_groups WHERE id = $group');
    expect(await db.select(db.versionGroupTracks).get(), isEmpty);
  });

  test('v18 gains version looks, and nothing else moves', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    await undoV20(db);
    await undoV19(db);
    final group = await db.into(db.versionGroups).insert(
          VersionGroupsCompanion.insert(name: 'Alicia'),
        );
    await db.customStatement('PRAGMA user_version = 18');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await hasTable(db, 'version_looks'), isTrue);
    expect([for (final g in await db.select(db.versionGroups).get()) g.id], [group]);
    await db.into(db.versionLooks).insert(
          VersionLooksCompanion.insert(
            labelKey: 'instrumental',
            label: 'Instrumental',
            icon: const Value('mic_off'),
          ),
        );
    expect((await db.select(db.versionLooks).getSingle()).icon, 'mic_off');
  });

  test('v22 gains maps: a shape on a part, and a table of the ways between '
      'places', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    final copyright = await db.into(db.copyrights).insert(
        CopyrightsCompanion.insert(name: 'Rain World', nameKey: 'rain world'));
    await db.into(db.copyrightParts).insert(
        CopyrightPartsCompanion.insert(copyrightId: copyright, name: 'Outskirts'));
    await undoV23(db);
    await db.customStatement('PRAGMA user_version = 22');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final part = await db.select(db.copyrightParts).getSingle();
    expect((part.name, part.mapShape), ('Outskirts', null));
    expect(await db.select(db.partLinks).get(), isEmpty);
  });

  test('v21 gains a table of who songs are about, empty', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await db.customStatement('PRAGMA user_version = 21');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    expect(await db.select(db.trackSubjects).get(), isEmpty);
    final indexes = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND tbl_name = 'track_subjects' AND name NOT LIKE 'sqlite_%'")
        .get();
    expect([for (final r in indexes) r.read<String>('name')],
        ['idx_track_subjects_artist']);
  });

  test('v20 gains a picture for each part, none to begin with', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    final copyright = await db.into(db.copyrights).insert(
          CopyrightsCompanion.insert(name: 'Enter the Gungeon', nameKey: 'enter the gungeon'),
        );
    await db.customStatement(
      "INSERT INTO copyright_parts (copyright_id, name, kind, sort_order, source, height, created_at, updated_at) "
      "VALUES ($copyright, 'Keep of the Lead Lord', 'chamber', 0, 'user', -1, 0, 0)",
    );
    await db.customStatement('PRAGMA user_version = 20');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final part = await db.select(db.copyrightParts).getSingle();
    expect((part.name, part.height, part.imageId), ('Keep of the Lead Lord', -1.0, null));
  });

  test('v19 gains a place on the Path for parts, and nothing else moves', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    var db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    await undoV23(db);
    await undoV22(db);
    await undoV21(db);
    await undoV20(db);
    final copyright = await db.into(db.copyrights).insert(
          CopyrightsCompanion.insert(name: 'Celeste', nameKey: 'celeste'),
        );
    await db.customStatement(
      "INSERT INTO copyright_parts (copyright_id, name, kind, sort_order, source, created_at, updated_at) "
      "VALUES ($copyright, 'Forsaken City', 'chapter', 0, 'user', 0, 0)",
    );
    await db.customStatement('PRAGMA user_version = 19');
    await db.close();

    db = MarmeladeDatabase(
      NativeDatabase.opened(file, closeUnderlyingOnClose: false),
    );
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);

    expect(await versionOf(db), db.schemaVersion);
    final part = await db.select(db.copyrightParts).getSingle();
    expect((part.name, part.height, part.branchOf), ('Forsaken City', null, null));

    final branch = await db.into(db.copyrightParts).insert(
          CopyrightPartsCompanion.insert(
            copyrightId: copyright,
            name: 'Old Site',
            height: const Value(2),
            branchOf: Value(part.id),
          ),
        );
    // The stop a side path leaves from going takes only the link along.
    await (db.delete(db.copyrightParts)..where((p) => p.id.equals(part.id))).go();
    final left = await (db.select(db.copyrightParts)..where((p) => p.id.equals(branch))).getSingle();
    expect((left.height, left.branchOf), (2.0, null));
  });

  test('v24 lets artists be hidden, and hides nobody', () async {
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);
    MarmeladeDatabase open() => MarmeladeDatabase(
          NativeDatabase.opened(file, closeUnderlyingOnClose: false),
        );
    var db = open();
    await db.customSelect('SELECT 1').get();
    await db.into(db.artists).insert(
          ArtistsCompanion.insert(name: 'Camellia', nameKey: 'camellia'),
        );
    await db.customStatement('ALTER TABLE artists DROP COLUMN is_hidden');
    await db.customStatement('PRAGMA user_version = 23');
    await db.close();

    db = open();
    await db.customSelect('SELECT 1').get();
    addTearDown(db.close);
    expect(await versionOf(db), 24);
    final artist = await db.select(db.artists).getSingle();
    expect((artist.name, artist.isHidden), ('Camellia', false));
  });

  // An app from before a table was added knows nothing of it: it opens the
  // library, marks it with its own version, and leaves the table in it.
  for (final (made, undo) in <(int, Future<void> Function(MarmeladeDatabase))>[
    (23, (_) async {}),
    (22, undoV23),
    (19, (db) async {
      await undoV23(db);
      await undoV22(db);
      await undoV21(db);
      await undoV20(db);
    }),
  ]) {
    test('a library made by v$made and opened by v16 since keeps what is in it', () async {
      final file = sqlite3.sqlite3.openInMemory();
      addTearDown(file.close);
      MarmeladeDatabase open() => MarmeladeDatabase(
            NativeDatabase.opened(file, closeUnderlyingOnClose: false),
          );
      var db = open();
      await db.customSelect('SELECT 1').get();
      final copyright = await db
          .into(db.copyrights)
          .insert(CopyrightsCompanion.insert(name: 'Celeste', nameKey: 'celeste'));
      await undo(db);
      await db.customStatement(
        "INSERT INTO copyright_parts (copyright_id, kind, name, created_at, updated_at) "
        "VALUES (?, 'act', 'Forsaken City', 0, 0)",
        [copyright],
      );
      await db.customStatement('PRAGMA user_version = 16');
      await db.close();
      db = open();
      await db.customSelect('SELECT 1').get();
      addTearDown(db.close);

      expect(await versionOf(db), db.schemaVersion);
      final part = await db.select(db.copyrightParts).getSingle();
      expect((part.name, part.height, part.mapShape), ('Forsaken City', null, null));
      expect(await db.select(db.partLinks).get(), isEmpty);
      expect(await db.select(db.trackSubjects).get(), isEmpty);
    });
  }

  test('the cascade view is rebuilt on an existing database', () async {
    // Views live outside the schema drift manages, so they are dropped and
    // recreated on every open. That is what lets a view change ship without a
    // schema version bump -- and it has to actually happen.
    final file = sqlite3.sqlite3.openInMemory();
    addTearDown(file.close);

    final db = await reopenAfter(file, (db) async {
      await db.customStatement('DROP VIEW v_track_effective_tags');
    });
    addTearDown(db.close);

    expect(await hasTable(db, 'v_track_effective_tags'), isTrue);
  });
}
