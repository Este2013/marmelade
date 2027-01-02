import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show AllowedArgumentCount, Database;

import '../../core/logging/app_log.dart';
import '../../domain/credits/separator.dart';
import '../../domain/text/normalize.dart' show nameOrder;
import 'enums.dart';
import 'tables/catalog.dart';
import 'tables/home.dart';
import 'tables/images.dart';
import 'tables/library.dart';
import 'tables/playback.dart';
import 'tables/playlists.dart';
import 'tables/system.dart';
import 'tables/tags.dart';

export 'enums.dart';
export 'tables/catalog.dart';
export 'tables/home.dart';
export 'tables/images.dart';
export 'tables/library.dart';
export 'tables/playback.dart';
export 'tables/playlists.dart';
export 'tables/system.dart';
export 'tables/tags.dart';

part 'database.g.dart';

/// Name of the FTS5 table used for tokenised, ranked search.
///
/// Uses the `unicode61` tokenizer with diacritic folding, so "Bjork" finds
/// "Björk". Good for Latin scripts and prefix queries.
const ftsTokenTable = 'search_tokens';

/// Name of the FTS5 table used for substring search.
///
/// Uses the `trigram` tokenizer, which is what makes mid-word and CJK search
/// work at all: `unicode61` treats a run of Japanese characters as a single
/// token, so searching for a substring of it would never match. Requires at
/// least three characters in the query.
const ftsTrigramTable = 'search_trigrams';

/// Entity kinds that appear in the search index.
///
/// An enum rather than bare strings: the index stores short keys to stay small,
/// and callers used to pass the long word, so a delete matched nothing and a
/// reindex fell through its switch. Silently. The type now carries the key, so
/// the two cannot disagree.
enum SearchEntity {
  track('trk'),
  album('alb'),
  artist('art'),
  tag('tag'),
  playlist('pls'),
  copyright('cpr');

  const SearchEntity(this.key);

  /// What goes in the index's `entity_type` column.
  final String key;
}

/// What a `wal_checkpoint` did.
class WalCheckpoint {
  const WalCheckpoint({
    required this.busy,
    required this.pages,
    required this.moved,
  });

  /// True when a reader held the checkpoint off. The log then stays as it is,
  /// and closing the database has the same work still to do -- which is the
  /// first thing worth knowing when a close takes too long.
  final bool busy;

  /// Pages left in the log, and how many were folded back, *after* the fact.
  ///
  /// With TRUNCATE both read zero on success -- the log has been emptied, so
  /// there is nothing left to report. Which means [busy] is the field that
  /// carries the news: everything else is zero either way.
  final int pages;
  final int moved;

  @override
  String toString() => busy
      ? 'busy: a reader held the log, $pages pages left in it'
      : 'the log was emptied';
}

/// What a [MarmeladeDatabase.optimize] changed.
class OptimizeResult {
  const OptimizeResult({required this.tables, required this.elapsed});

  /// The tables whose statistics were gathered or brought up to date, by name
  /// and in order. Empty when there was nothing to do.
  final List<String> tables;

  /// How long it took, which is the part worth knowing before pressing it
  /// again on a big library.
  final Duration elapsed;

  /// True when every table already had statistics worth having.
  bool get wasUpToDate => tables.isEmpty;

  @override
  String toString() => wasUpToDate
      ? 'nothing to do'
      : '${tables.length} tables in ${elapsed.inMilliseconds} ms';
}

@DriftDatabase(
  tables: [
    // Physical layer
    LibraryFolders,
    MediaFiles,
    // Artwork
    Images,
    // Catalog
    Artists,
    ArtistAliases,
    ArtistLinks,
    ArtistMemberships,
    Albums,
    AlbumAliases,
    Tracks,
    TrackAliases,
    TrackCredits,
    AlbumCredits,
    // Franchises, and the characters that belong to them
    Copyrights,
    CopyrightAliases,
    CharacterVoices,
    CopyrightParts,
    CopyrightPartTracks,
    VersionGroups,
    VersionGroupTracks,
    VersionLooks,
    TrackSubjects,
    PartLinks,
    // Tagging
    TagCategories,
    Tags,
    TagAliases,
    TrackTags,
    AlbumTags,
    ArtistTags,
    PlaylistTags,
    PlaylistTrackOrder,
    // Playlists
    Playlists,
    PlaylistItems,
    // Playback
    QueueItems,
    PlayHistory,
    Lyrics,
    // System
    Settings,
    ScanRuns,
    ScanIssues,
    SeparatorTokens,
    CreditSplitRules,
    PendingCredits,
    ControlChanges,
    // Home
    HomeSections,
    HomeItems,
  ],
)
class MarmeladeDatabase extends _$MarmeladeDatabase {
  MarmeladeDatabase(super.e);

  /// Opens the database at [path], creating its directory if needed.
  ///
  /// Runs on a background isolate so a long query cannot stall a frame.
  ///
  /// The path is supplied by the caller rather than resolved here: keeping
  /// `path_provider` - and therefore Flutter - out of the data layer is what
  /// lets the indexer and its command-line tools run under plain `dart run`,
  /// and keeps tests from needing a Flutter binding. See `app/storage_paths.dart`.
  static Future<MarmeladeDatabase> open(String path) async {
    await Directory(p.dirname(path)).create(recursive: true);
    return MarmeladeDatabase(
      NativeDatabase.createInBackground(File(path), setup: _registerFunctions),
    );
  }

  /// How long live queries get to end before the file is closed without them.
  static const _liveQueriesGrace = Duration(milliseconds: 250);

  /// Closes the file, whether or not every live query has ended.
  ///
  /// drift first waits until every listener of a live query has heard that it
  /// is over, and only then closes the file. A paused listener never hears it,
  /// and Riverpod pauses those of pages that are out of sight, so the file was
  /// never closed and the app stayed around, unseen, until the shutdown gave up
  /// on it.
  @override
  Future<void> close() =>
      super.close().timeout(_liveQueriesGrace, onTimeout: executor.close);

  /// An in-memory database, for tests.
  static MarmeladeDatabase memory({bool logStatements = false}) =>
      MarmeladeDatabase(NativeDatabase.memory(
        logStatements: logStatements,
        setup: _registerFunctions,
      ));

  /// Backs a smart-query `field:r"…"` clause.
  ///
  /// SQLite has no REGEXP operator of its own; it recognises `x REGEXP y` as
  /// a call to an application-defined function named exactly `regexp`,
  /// taking `(pattern, value)` in that order -- see
  /// https://www.sqlite.org/lang_expr.html#the_like_glob_regexp_and_match_operators.
  /// Case-insensitive, to match every other name clause, and never throws: a
  /// pattern bad enough for [RegExp] itself to reject should behave like it
  /// matched nothing rather than take the whole query down with it -- the
  /// same "never throws" promise `SmartQuery` itself makes.
  static void _registerFunctions(Database database) {
    // `name_order(sort name, name)`: what a list by name is ordered by, with
    // case, accents and punctuation out of the way. In byte order "Zoo" comes
    // before "apple", and "Été" after both.
    database.createFunction(
      functionName: 'name_order',
      argumentCount: const AllowedArgumentCount(2),
      deterministic: true,
      function: (args) => nameOrder(args[0]?.toString(), args[1]?.toString()),
    );
    database.createFunction(
      functionName: 'regexp',
      argumentCount: const AllowedArgumentCount(2),
      deterministic: true,
      function: (args) {
        final pattern = args[0] as String?;
        final value = args[1] as String?;
        if (pattern == null || value == null) return 0;
        try {
          return RegExp(pattern, caseSensitive: false).hasMatch(value)
              ? 1
              : 0;
        } catch (_) {
          return 0;
        }
      },
    );
  }

  @override
  int get schemaVersion => 24;

  /// Set when the `trigram` FTS5 tokenizer is unavailable in the linked
  /// SQLite build. Search then falls back to token and prefix matching only,
  /// which degrades substring and CJK search rather than breaking it.
  bool trigramSearchAvailable = true;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _createSearchIndexes();
          await _createViews();
          await _seed();
        },
        onUpgrade: (m, from, to) async {
          // v2 added tags on playlists. Views and search indexes are recreated
          // on every open, so only the real table needs a step here.
          if (from < 2) {
            await m.createTable(playlistTags);
          }
          // v3 gave playlists a display order and a grouping, and somewhere to
          // record an order arranged by hand for the tracks a query found.
          if (from < 3) {
            await m.createTable(playlistTrackOrder);
            await m.addColumn(playlists, playlists.displaySort);
            await m.addColumn(playlists, playlists.sortDescending);
            await m.addColumn(playlists, playlists.groupBy);
          }
          // v4 added the home page. An existing library gets the same one
          // row a new one does -- an empty home page with no way to tell
          // whether it is empty by choice would just look broken.
          if (from < 4) {
            await m.createTable(homeSections);
            await m.createTable(homeItems);
            await _seedHome();
          }
          // v5 renamed the "group" item kind to "collection". Enum values are
          // stored by name (see enums.dart), so the rows have to be rewritten
          // -- a kind this code no longer knows is dropped when the page is
          // read, which would silently empty anybody's collections.
          if (from < 5) {
            await customStatement(
              "UPDATE home_items SET kind = 'collection' WHERE kind = 'group'",
            );
          }
          // v6 let a section be rolled up and given an icon of its own, which
          // together replaced the home page's arranging mode.
          //
          // Skipped entirely when the home tables were created a few lines
          // above, because `createTable` builds today's shape -- columns and
          // all -- so adding them again is a duplicate-column error rather
          // than a no-op. Only a database that already had the v4 tables
          // needs this step.
          if (from >= 4 && from < 6) {
            await m.addColumn(homeSections, homeSections.collapsed);
            await m.addColumn(homeSections, homeSections.icon);
          }
          // v7 let a search say what it is looking for. New ones default to
          // albums, but anything already on a page was written when a search
          // could only mean songs -- so those are pinned to songs rather than
          // silently becoming something else under whoever arranged them.
          if (from >= 4 && from < 7) {
            await m.addColumn(homeItems, homeItems.queryType);
            await customStatement(
              "UPDATE home_items SET query_type = 'track' WHERE kind = 'query'",
            );
          }
          // v8 let a search say how to order what it found. The default is
          // "as found", which is what every existing one already did.
          if (from >= 4 && from < 8) {
            await m.addColumn(homeItems, homeItems.querySort);
          }
          // v9 split "which picture" from "one picture or four". A collection
          // that already had one chosen by hand meant it as the whole tile,
          // not as the first quarter -- which is the bug this fixes, so those
          // are moved to the mode that was intended.
          if (from >= 4 && from < 9) {
            await m.addColumn(homeItems, homeItems.artworkMode);
            await m.addColumn(homeItems, homeItems.quadrantImages);
            await customStatement(
              "UPDATE home_items SET artwork_mode = 'single' "
              "WHERE kind = 'collection' AND image_id IS NOT NULL",
            );
          }
          // v10 let a search inside a collection be rolled up, the way a
          // section on the page already could be.
          if (from >= 4 && from < 10) {
            await m.addColumn(homeItems, homeItems.collapsed);
          }
          // v11 made the direction of a sort a flag of its own, which left
          // `nameDescending` saying the same thing twice. Anything stored
          // under that name becomes the name sort, reversed -- the same
          // order it already produced. Dropping the value without this would
          // silently demote those searches to "as found", because that is
          // what an unrecognised sort falls back to when it is read.
          if (from >= 4 && from < 11) {
            await m.addColumn(homeItems, homeItems.queryInverted);
            await customStatement(
              "UPDATE home_items SET query_sort = 'name', query_inverted = 1 "
              "WHERE query_sort = 'nameDescending'",
            );
          }
          // v12 let a track's translations be put in an order of their own.
          // The lyrics table has been there since the first version, so unlike
          // the home page's columns this one needs no `from` guard -- and no
          // backfill: null means "not arranged", which reads back in the
          // alphabetical order every translation has always had.
          if (from < 12) {
            await m.addColumn(lyrics, lyrics.position);
          }
          // v13 let a search gather its answers under headings and leave out
          // what is already beside it. Both default to "off", which is what
          // every existing search already did, so there is nothing to
          // backfill. Guarded like the other home columns: `createTable`
          // above builds today's shape, so adding them again would be a
          // duplicate-column error rather than a no-op.
          if (from >= 4 && from < 13) {
            await m.addColumn(homeItems, homeItems.queryGroup);
            await m.addColumn(homeItems, homeItems.queryExcludeDuplicates);
          }
          // v14 let a search be a tile that opens into its results. A search
          // at the top of a section has only ever been a tile, so those are
          // marked as one -- the flag then says what the page shows, and a
          // search carried from there into a collection arrives as the tile it
          // was. One inside a collection has only ever been a block, which is
          // what the default says.
          if (from >= 4 && from < 14) {
            await m.addColumn(homeItems, homeItems.queryAsTile);
            await customStatement(
              "UPDATE home_items SET query_as_tile = 1 "
              "WHERE kind = 'query' AND parent_id IS NULL",
            );
            // A search's picture is one whole image rather than four quarters
            // -- it has no contents to quarter -- and nothing has read the
            // mode of a search until now, so it is safe to set.
            await customStatement(
              "UPDATE home_items SET artwork_mode = 'single' "
              "WHERE kind = 'query'",
            );
          }
          // v15 added copyrights -- the franchise a character, an album or a
          // song belongs to -- and the voices behind a character. All of it is
          // new: three tables, and a nullable link on the three that can belong
          // to one, so there is nothing to backfill. An artist is not turned into
          // a character by the upgrade, whatever it is called -- that is a
          // decision for the person who knows which "Madoka" is a person.
          if (from < 15) {
            await m.createTable(copyrights);
            await m.createTable(copyrightAliases);
            await m.createTable(characterVoices);
            await m.addColumn(artists, artists.copyrightId);
            await m.addColumn(albums, albums.copyrightId);
            await m.addColumn(tracks, tracks.copyrightId);
            await m.createIndex(idxArtistsCopyright);
            await m.createIndex(idxAlbumsCopyright);
            await m.createIndex(idxTracksCopyright);
            await m.createIndex(idxCopyrightAliasesKey);
            await m.createIndex(idxCharacterVoicesActor);
          }
          // v16 added the control API's journal: what outside apps asked to
          // change, so it can be reviewed first and undone after. A new table
          // with nothing to backfill -- no app could edit anything before it.
          if (from < 16) {
            await m.createTable(controlChanges);
            await m.createIndex(idxControlChangesStatus);
          }
          // From here on, what a step adds can already be there. A library
          // opened by a build with these tables and then by 0.5.3, which knows
          // nothing of them, is marked as version 16 again with everything
          // still in it. So each step adds only what is missing -- and every
          // later one has to as well.
          //
          // v17 added a franchise's structure -- its games, seasons, acts,
          // regions -- and which songs sit in each. New tables; nothing to
          // backfill, since a franchise without parts reads as it always did.
          if (from < 17) {
            await m.createTable(copyrightParts);
            await m.createTable(copyrightPartTracks);
            await _createIndexAgain(m, idxCopyrightPartsCopyright);
            await _createIndexAgain(m, idxCopyrightPartsParent);
            await _createIndexAgain(m, idxCopyrightPartTracksTrack);
          }
          if (from < 18) {
            await m.createTable(versionGroups);
            await m.createTable(versionGroupTracks);
            await _createIndexAgain(m, idxVersionGroupTracksTrack);
          }
          if (from < 19) {
            await m.createTable(versionLooks);
          }
          // v20 put parts on the Path, and v21 gave them a picture. A parts
          // table made a few lines above has these columns already.
          if (from < 20) {
            await _addMissingColumn(m, copyrightParts, copyrightParts.height);
            await _addMissingColumn(m, copyrightParts, copyrightParts.branchOf);
          }
          if (from < 21) {
            await _addMissingColumn(m, copyrightParts, copyrightParts.imageId);
          }
          // v22: who a song is about ("theme of"), apart from who sings it.
          // A new table; nothing to backfill.
          if (from < 22) {
            await m.createTable(trackSubjects);
            await _createIndexAgain(m, idxTrackSubjectsArtist);
          }
          // v23: maps -- where a part is drawn on its parent's map, and the
          // ways between places. Nothing to backfill.
          if (from < 23) {
            await _addMissingColumn(m, copyrightParts, copyrightParts.mapShape);
            await m.createTable(partLinks);
            await _createIndexAgain(m, idxPartLinksTo);
          }
          // v24: artists can be hidden from the artists list. Nobody is yet.
          if (from < 24) {
            await _addMissingColumn(m, artists, artists.isHidden);
          }
        },
        beforeOpen: (details) async {
          // Referential integrity is off by default in SQLite.
          await customStatement('PRAGMA foreign_keys = ON');
          // WAL keeps the UI readable while a scan writes.
          await customStatement('PRAGMA journal_mode = WAL');
          await customStatement('PRAGMA synchronous = NORMAL');
          // Roughly 64 MB of page cache; the library grids read widely.
          await customStatement('PRAGMA cache_size = -64000');
          await customStatement('PRAGMA temp_store = MEMORY');

          if (details.wasCreated) return;
          await _repairCorruptIndexesIfNeeded();
          // Virtual tables and views live outside the schema drift manages,
          // so make sure they exist on every open.
          await _createSearchIndexes();
          await _createViews();
        },
      );

  /// Makes an index whether or not it is there: `createTable` leaves an existing
  /// table alone, but `createIndex` fails on an existing index.
  Future<void> _createIndexAgain(Migrator m, Index index) async {
    await customStatement('DROP INDEX IF EXISTS "${index.entityName}"');
    await m.createIndex(index);
  }

  /// Adds a column unless the table has it.
  Future<void> _addMissingColumn(
    Migrator m,
    TableInfo<Table, dynamic> table,
    GeneratedColumn<Object> column,
  ) async {
    final there = await customSelect(
      'SELECT 1 FROM pragma_table_info(?1) WHERE name = ?2',
      variables: [Variable(table.actualTableName), Variable(column.name)],
    ).get();
    if (there.isEmpty) await m.addColumn(table, column);
  }

  /// Repairs ordinary b-tree index corruption found at startup.
  ///
  /// `PRAGMA quick_check` walks every b-tree in the file -- what caught this
  /// on a database an unclean shutdown left with a torn write (see
  /// `sqlite_diagnostics.dart` for how a live query later tells that class of
  /// corruption apart from an ordinary failure). `REINDEX` rebuilds every
  /// index from its table's actual rows, repairing exactly the "wrong number
  /// of entries" and "missing from an index" damage quick_check reports,
  /// without touching the rows themselves. It knows nothing about FTS5's own
  /// shadow tables, though -- SearchIndexer.rebuildAll has that half
  /// covered, recreating them outright the next time anything writes to the
  /// search index.
  Future<void> _repairCorruptIndexesIfNeeded() async {
    Future<List<String>> check() async {
      final rows = await customSelect('PRAGMA quick_check').get();
      return rows
          .map((r) => r.data.values.first as String)
          .where((message) => message != 'ok')
          .toList();
    }

    final problems = await check();
    if (problems.isEmpty) return;

    AppLog.instance.error(
      'database integrity problems found at startup, repairing',
      tag: 'database',
      fields: {'count': problems.length, 'first': problems.first},
    );
    await customStatement('REINDEX');

    final remaining = await check();
    if (remaining.isEmpty) {
      AppLog.instance.warn('database repaired via REINDEX', tag: 'database');
    } else {
      AppLog.instance.error(
        'database still reports problems after REINDEX',
        tag: 'database',
        fields: {'count': remaining.length, 'first': remaining.first},
      );
    }
  }

  Future<void> _createSearchIndexes() async {
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS $ftsTokenTable USING fts5(
        entity_type UNINDEXED,
        entity_id   UNINDEXED,
        title,
        aliases,
        secondary,
        tokenize = 'unicode61 remove_diacritics 2'
      )
    ''');

    try {
      await customStatement('''
        CREATE VIRTUAL TABLE IF NOT EXISTS $ftsTrigramTable USING fts5(
          entity_type UNINDEXED,
          entity_id   UNINDEXED,
          haystack,
          tokenize = 'trigram'
        )
      ''');
      trigramSearchAvailable = true;
    } catch (_) {
      // Older SQLite builds lack the trigram tokenizer. Degrade, do not fail.
      trigramSearchAvailable = false;
    }
  }

  /// Drops and recreates both FTS5 search tables, discarding their on-disk
  /// structure rather than just their rows.
  ///
  /// `_createSearchIndexes` uses `IF NOT EXISTS`, so it never repairs a
  /// table that already exists but is corrupt -- an emptied `DELETE FROM`
  /// does nothing for that either, since the rows are not the part that is
  /// broken. This is the one operation that actually resets the structure;
  /// see [SearchIndexer.rebuildAll] for where it is used, and
  /// `sqlite_diagnostics.dart` for how corruption is told apart from an
  /// ordinary query failure.
  Future<void> resetSearchIndexes() async {
    await customStatement('DROP TABLE IF EXISTS $ftsTokenTable');
    await customStatement('DROP TABLE IF EXISTS $ftsTrigramTable');
    await _createSearchIndexes();
  }

  /// Writes a complete copy of the library to [path], which must not exist.
  ///
  /// One consistent moment of it, taken while the app goes on using it.
  Future<void> copyTo(String path) =>
      customStatement('VACUUM INTO ?', [path]);

  /// Folds the write-ahead log back into the database file.
  ///
  /// Closing the last connection does this too, so under normal shutdown
  /// this is redundant -- and that is the point. If the close is what hangs,
  /// the fold-back has already happened, and the file left behind is a whole
  /// database rather than one whose last few megabytes of writes live only
  /// in a sidecar. That state is how this library got a page claimed by two
  /// b-trees at once, which no amount of REINDEX can undo.
  ///
  /// TRUNCATE rather than PASSIVE: it waits for readers and empties the log
  /// afterwards, so the sidecar does not keep growing across runs.
  /// Returns what the checkpoint managed, which is the interesting part: a
  /// `busy` answer means another reader held it off and the log was left
  /// where it was, and that is invisible without asking.
  Future<WalCheckpoint> checkpoint() async {
    final row =
        await customSelect('PRAGMA wal_checkpoint(TRUNCATE)').getSingleOrNull();
    if (row == null) return const WalCheckpoint(busy: false, pages: 0, moved: 0);
    return WalCheckpoint(
      busy: (row.data['busy'] as int? ?? 0) != 0,
      pages: row.data['log'] as int? ?? -1,
      moved: row.data['checkpointed'] as int? ?? -1,
    );
  }

  /// Lets SQLite gather the statistics it plans queries by.
  ///
  /// Nothing in the app ever asked for them, and without them SQLite plans from
  /// guesses. On a large library a guess can be badly wrong: on a synthetic
  /// library of twenty thousand songs the page of one artist took seconds to
  /// build, because the planner read every "main artist" credit in the library
  /// to find each song's picture, and about a millisecond once the statistics
  /// existed. The statistics are the database's own bookkeeping -- nothing a
  /// person entered is read or changed -- and cost a few milliseconds to gather.
  ///
  /// `PRAGMA optimize` is the cheap way to ask for them. It analyses only what
  /// needs it: a table with no statistics yet, or one that has grown to 25 times
  /// what the last analysis saw. And it reads a bounded sample of a big table
  /// rather than all of it. The mask is SQLite's own idiom for a connection that
  /// was not opened to run queries first: `0x02` runs the analyses and `0x10000`
  /// looks at every table, not only the ones this connection has already planned
  /// a query over -- which is the question a button asks.
  ///
  /// What comes back is a difference, not what the pragma says it would have
  /// done. A table with no rows never gets a statistics row, so SQLite offers to
  /// analyse it again every time and could never say "nothing to do"; comparing
  /// the statistics before and after can.
  Future<OptimizeResult> optimize() async {
    final watch = Stopwatch()..start();
    final before = await _statistics();
    await customStatement('PRAGMA optimize(0x10002)');
    final after = await _statistics();

    final changed = <String>{
      for (final key in {...before.keys, ...after.keys})
        if (before[key] != after[key]) key.$1,
    }.toList()..sort();
    final result = OptimizeResult(tables: changed, elapsed: watch.elapsed);
    AppLog.instance.info(
      'optimised the database',
      tag: 'database',
      fields: {
        'tables': changed.length,
        'ms': result.elapsed.inMilliseconds,
        if (changed.isNotEmpty) 'names': changed.join(','),
      },
    );
    return result;
  }

  /// What `ANALYZE` has recorded, by table and index.
  ///
  /// Empty before the first analysis ever ran: `sqlite_stat1` does not exist
  /// until something creates it.
  Future<Map<(String, String), String>> _statistics() async {
    final exists = await customSelect(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'sqlite_stat1'",
    ).get();
    if (exists.isEmpty) return const {};
    final rows = await customSelect('SELECT tbl, idx, stat FROM sqlite_stat1').get();
    return {
      for (final row in rows)
        (row.read<String>('tbl'), row.read<String?>('idx') ?? ''): row.read<String>('stat'),
    };
  }

  /// Creates the artwork-resolution views.
  ///
  /// These encode the fallback chain in one place so every grid, list and
  /// player surface agrees on which image to show:
  ///
  ///   track  -> its own art, else its album's, else its main artist's
  ///   album  -> its own art, else its album artist's, else any track's
  Future<void> _createViews() async {
    await customStatement('DROP VIEW IF EXISTS v_track_artwork');
    await customStatement('''
      CREATE VIEW v_track_artwork AS
      SELECT
        t.id AS track_id,
        COALESCE(
          t.image_id,
          al.image_id,
          (SELECT ar.image_id FROM artists ar WHERE ar.id = al.album_artist_id),
          (SELECT ar2.image_id
             FROM track_credits tc
             JOIN artists ar2 ON ar2.id = tc.artist_id
            WHERE tc.track_id = t.id
              AND tc.role = 'mainArtist'
              AND ar2.image_id IS NOT NULL
            ORDER BY tc.sort_order, tc.id
            LIMIT 1)
        ) AS image_id
      FROM tracks t
      LEFT JOIN albums al ON al.id = t.album_id
    ''');

    await customStatement('DROP VIEW IF EXISTS v_album_artwork');
    await customStatement('''
      CREATE VIEW v_album_artwork AS
      SELECT
        a.id AS album_id,
        COALESCE(
          a.image_id,
          (SELECT ar.image_id FROM artists ar WHERE ar.id = a.album_artist_id),
          (SELECT t.image_id
             FROM tracks t
            WHERE t.album_id = a.id AND t.image_id IS NOT NULL
            ORDER BY t.disc_no, t.track_no, t.id
            LIMIT 1)
        ) AS image_id
      FROM albums a
    ''');

    await _createTagViews();
  }

  /// Creates the tag-cascade views.
  ///
  /// Tags are attached to tracks, albums, artists and playlists, and the ones
  /// on a container reach the tracks inside it: an album tagged "soundtrack"
  /// makes its tracks soundtrack tracks, and a playlist tagged "workout" makes
  /// everything it resolves to a workout track.
  ///
  /// That cascade lives here rather than in duplicated rows, which is the whole
  /// point: untagging the album untags its tracks with no bookkeeping, and
  /// nothing can drift out of step. The cost is that "the tags on this track"
  /// is a query rather than a lookup, which is what a view is for.
  ///
  /// Artist tags deliberately do *not* cascade. An artist tag says something
  /// about the artist -- "Japanese", "signed to Diverse System" -- and pushing
  /// it onto every track they ever guested on would make the track tags
  /// useless. Album and playlist tags describe a collection of music, which is
  /// what a track belongs to.
  Future<void> _createTagViews() async {
    await customStatement('DROP VIEW IF EXISTS v_playlist_tracks');
    // Recursive, because a playlist can include another. UNION rather than
    // UNION ALL: it deduplicates, which is also what stops a cycle from
    // looping forever.
    await customStatement('''
      CREATE VIEW v_playlist_tracks AS
      WITH RECURSIVE reach(playlist_id, track_id) AS (
        SELECT pi.playlist_id, pi.track_id
          FROM playlist_items pi
         WHERE pi.track_id IS NOT NULL AND pi.is_exclusion = 0
        UNION
        SELECT pi.playlist_id, r.track_id
          FROM playlist_items pi
          JOIN reach r ON r.playlist_id = pi.child_playlist_id
         WHERE pi.is_exclusion = 0
      )
      SELECT playlist_id, track_id FROM reach
    ''');

    await customStatement('DROP VIEW IF EXISTS v_track_effective_tags');
    await customStatement('''
      CREATE VIEW v_track_effective_tags AS
      SELECT track_id, tag_id, source FROM (
        SELECT tt.track_id AS track_id, tt.tag_id AS tag_id,
               'track' AS source
          FROM track_tags tt
        UNION
        SELECT t.id AS track_id, at.tag_id AS tag_id, 'album' AS source
          FROM tracks t
          JOIN album_tags at ON at.album_id = t.album_id
        UNION
        SELECT vpt.track_id AS track_id, pt.tag_id AS tag_id,
               'playlist' AS source
          FROM v_playlist_tracks vpt
          JOIN playlist_tags pt ON pt.playlist_id = vpt.playlist_id
        UNION
        -- A tag on an artist is a statement about their music, so it reaches
        -- the tracks they are credited on. Any role: a guest verse is still
        -- theirs. Without this, tagging an artist "chiptune" said nothing
        -- about a single song they made, which is not what anybody means by
        -- tagging an artist.
        SELECT tc.track_id AS track_id, art.tag_id AS tag_id, 'artist' AS source
          FROM track_credits tc
          JOIN artist_tags art ON art.artist_id = tc.artist_id
      )
    ''');

    // The franchises a song belongs to, from the three places that can say so.
    // A song says it itself, or else its album does -- the song's own word wins,
    // since a crossover track on a compilation is not that compilation's
    // franchise -- and a fictional character credited on it says it as well,
    // in any role: that is what lets a character's songs be in their franchise
    // without anybody tagging each of them by hand.
    //
    // More than one row for a song is normal (its album's franchise and a
    // character from another), and the same franchise can arrive by two routes,
    // so anything that counts songs counts DISTINCT track_id.
    await customStatement('DROP VIEW IF EXISTS v_track_copyrights');
    await customStatement('''
      CREATE VIEW v_track_copyrights AS
      SELECT t.id AS track_id,
             COALESCE(t.copyright_id, al.copyright_id) AS copyright_id,
             CASE WHEN t.copyright_id IS NOT NULL THEN 'track' ELSE 'album' END
               AS source
        FROM tracks t
        LEFT JOIN albums al ON al.id = t.album_id
       WHERE COALESCE(t.copyright_id, al.copyright_id) IS NOT NULL
      UNION
      SELECT tc.track_id AS track_id, ar.copyright_id AS copyright_id,
             'character' AS source
        FROM track_credits tc
        JOIN artists ar ON ar.id = tc.artist_id
       WHERE ar.kind = 'character' AND ar.copyright_id IS NOT NULL
    ''');

    // The franchises an album belongs to: the one it was filed under, and the
    // one of the character it is credited to -- a character's single is that
    // franchise's whether or not anybody filed it. The grid's counts, the
    // editor's counts and the list of a franchise's albums all read this, so
    // they cannot disagree about what is in it. Count DISTINCT album_id: an album
    // filed under a franchise *and* credited to its character has two rows.
    await customStatement('DROP VIEW IF EXISTS v_album_copyrights');
    await customStatement('''
      CREATE VIEW v_album_copyrights AS
      SELECT al.id AS album_id, al.copyright_id AS copyright_id,
             'album' AS source
        FROM albums al
       WHERE al.copyright_id IS NOT NULL
      UNION
      SELECT al.id AS album_id, ar.copyright_id AS copyright_id,
             'character' AS source
        FROM albums al
        JOIN artists ar ON ar.id = al.album_artist_id
       WHERE ar.kind = 'character' AND ar.copyright_id IS NOT NULL
    ''');

    // The songs of an artist: the ones they are credited on, in any role, and the
    // ones of the fictional characters they play -- so that "all tracks" on a
    // voice actor's page is all of them. The page's list, the count beside the
    // name and what a Home tile plays all read this, so they cannot disagree.
    //
    // One way only. A character is not given the songs of whoever plays it: the
    // link runs from a character to its voice and not back, and a character that
    // has stopped being one (its kind was changed away, the voice link kept) is no
    // longer anybody's role. One step only, too: a character's own characters, if
    // it had any, are not the voice's.
    //
    // One row for a song however it arrives -- credited to the voice *and* to the
    // character is still one song -- which is what UNION is for, so a count can be
    // a plain COUNT(*).
    await customStatement('DROP VIEW IF EXISTS v_artist_tracks');
    await customStatement('''
      CREATE VIEW v_artist_tracks AS
      SELECT tc.artist_id AS artist_id, tc.track_id AS track_id
        FROM track_credits tc
      UNION
      SELECT cv.actor_id AS artist_id, tc.track_id AS track_id
        FROM character_voices cv
        JOIN artists ch ON ch.id = cv.character_id AND ch.kind = 'character'
        JOIN track_credits tc ON tc.artist_id = cv.character_id
    ''');

    // The releases of an artist, the album twin of the view above: the ones they
    // are the album artist of, the ones with one of the songs on their page on
    // it -- which is what v_artist_tracks says, so a voice actor is on the album a
    // character's single came out on -- and the ones credited to a character
    // they play, whose songs may be credited to somebody else. A voice actor's
    // Releases row, the headline count on their page and the release count in a
    // search all read it, so none of them can disagree about what is in it.
    //
    // The same two rules as the songs, because it is the same idea: one way only
    // (a character's releases are its own and never its voice's) and one step
    // only. One row for an album however it arrives, which is what UNION is for.
    await customStatement('DROP VIEW IF EXISTS v_artist_albums');
    await customStatement('''
      CREATE VIEW v_artist_albums AS
      SELECT al.album_artist_id AS artist_id, al.id AS album_id
        FROM albums al
       WHERE al.album_artist_id IS NOT NULL
      UNION
      SELECT vt.artist_id AS artist_id, t.album_id AS album_id
        FROM v_artist_tracks vt
        JOIN tracks t ON t.id = vt.track_id
       WHERE t.album_id IS NOT NULL
      UNION
      SELECT cv.actor_id AS artist_id, al.id AS album_id
        FROM character_voices cv
        JOIN artists ch ON ch.id = cv.character_id AND ch.kind = 'character'
        JOIN albums al ON al.album_artist_id = cv.character_id
    ''');
  }

  /// Inserts the rows the app assumes exist: system tag categories and the
  /// default credit separators.
  /// The one section a brand-new home page starts with.
  ///
  /// Not an empty page: an empty home page and a broken one look identical,
  /// and the first thing anyone wants from a music app they have already
  /// filled is what they were last listening to. Everything about it -- its
  /// title, its layout, whether it exists at all -- can be changed or removed
  /// afterwards, so this is a starting point rather than a fixture.
  Future<void> _seedHome() async {
    await into(homeSections).insert(
      HomeSectionsCompanion.insert(
        title: 'Recently played',
        position: 1000,
        layout: const Value(HomeLayout.grid),
        source: const Value(HomeSectionSource.recentlyPlayed),
      ),
    );
  }

  Future<void> _seed() async {
    await _seedHome();
    await batch((b) {
      b.insertAll(tagCategories, [
        TagCategoriesCompanion.insert(
          name: 'Genre',
          slug: systemTagCategoryGenre,
          isSystem: const Value(true),
          sortOrder: const Value(0),
        ),
        TagCategoriesCompanion.insert(
          name: 'Language',
          slug: systemTagCategoryLanguage,
          isSystem: const Value(true),
          sortOrder: const Value(1),
        ),
        TagCategoriesCompanion.insert(
          name: 'Mood',
          slug: 'mood',
          sortOrder: const Value(2),
        ),
      ]);

      b.insertAll(separatorTokens, [
        for (var i = 0; i < defaultSeparators.length; i++)
          SeparatorTokensCompanion.insert(
            token: defaultSeparators[i].token,
            kind: Value(defaultSeparators[i].kind),
            requiresSpaces: Value(defaultSeparators[i].requiresSpaces),
            isAmbiguous: Value(defaultSeparators[i].isAmbiguous),
            isBuiltIn: const Value(true),
            sortOrder: Value(i),
          ),
      ]);
    });
  }
}

/// Reserved slug of the tag category the indexer writes genres into.
const systemTagCategoryGenre = 'genre';

/// Reserved slug of the tag category the indexer writes languages into.
const systemTagCategoryLanguage = 'language';
