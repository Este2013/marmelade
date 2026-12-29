import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../db/database.dart';
import '../indexer/search_indexer.dart';

/// What can be captured and restored.
enum SnapshotKind { artists, albums, playlists, tags, copyrights, parts, versions, tracks }

/// Rows of [table] that belong to the captured entities: those whose
/// [columns] (any of them) hold one of the ids, and -- for Home tiles -- of
/// one [homeKind].
class _Rows {
  const _Rows(this.table, this.columns, {this.homeKind, this.via});

  final String table;
  final List<String> columns;
  final String? homeKind;

  /// For rows one step further out -- a franchise's parts' songs: the
  /// [columns] hold ids that this query (with `?` for the captured ids) finds,
  /// rather than the captured ids themselves.
  final String? via;

  String where(String ids) {
    final within = via == null ? ids : via!.replaceAll('?', ids);
    return [
      '(${columns.map((c) => '$c IN ($within)').join(' OR ')})',
      if (homeKind != null) "kind = '$homeKind'",
    ].join(' AND ');
  }
}

/// A column on another table that points at the entities and is set to null
/// or moved, rather than deleted, when they go: `albums.album_artist_id`.
/// Captured as (row id, value) and put back by row id.
class _Ref {
  const _Ref(this.table, this.column);

  final String table;
  final String column;

  String get key => '$table.$column';
}

class _Spec {
  const _Spec(this.table, {this.rows = const [], this.refs = const []});

  /// The entities' own table, keyed by `id`.
  final String table;
  final List<_Rows> rows;
  final List<_Ref> refs;
}

/// Every foreign key to these five tables is in here: a test reads
/// `PRAGMA foreign_key_list` across the schema and fails when one is not, so
/// a column added later cannot be silently left out of an undo.
const _specs = <SnapshotKind, _Spec>{
  SnapshotKind.artists: _Spec('artists', rows: [
    _Rows('track_credits', ['artist_id']),
    _Rows('album_credits', ['artist_id']),
    _Rows('artist_memberships', ['group_id', 'member_id']),
    _Rows('character_voices', ['character_id', 'actor_id']),
    _Rows('track_subjects', ['artist_id']),
    _Rows('artist_aliases', ['artist_id']),
    _Rows('artist_links', ['artist_id']),
    _Rows('artist_tags', ['artist_id']),
    _Rows('home_items', ['ref_id'], homeKind: 'artist'),
  ], refs: [
    _Ref('albums', 'album_artist_id'),
  ]),
  SnapshotKind.albums: _Spec('albums', rows: [
    _Rows('album_aliases', ['album_id']),
    _Rows('album_tags', ['album_id']),
    _Rows('album_credits', ['album_id']),
    _Rows('home_items', ['ref_id'], homeKind: 'album'),
  ], refs: [
    _Ref('tracks', 'album_id'),
  ]),
  SnapshotKind.playlists: _Spec('playlists', rows: [
    _Rows('playlist_items', ['playlist_id', 'child_playlist_id']),
    _Rows('playlist_track_order', ['playlist_id']),
    _Rows('playlist_tags', ['playlist_id']),
    _Rows('home_items', ['ref_id'], homeKind: 'playlist'),
  ]),
  SnapshotKind.tags: _Spec('tags', rows: [
    _Rows('tag_aliases', ['tag_id']),
    _Rows('track_tags', ['tag_id']),
    _Rows('album_tags', ['tag_id']),
    _Rows('artist_tags', ['tag_id']),
    _Rows('playlist_tags', ['tag_id']),
  ], refs: [
    _Ref('tags', 'parent_tag_id'),
  ]),
  SnapshotKind.copyrights: _Spec('copyrights', rows: [
    _Rows('copyright_aliases', ['copyright_id']),
    _Rows('home_items', ['ref_id'], homeKind: 'copyright'),
    _Rows('copyright_parts', ['copyright_id']),
    _Rows('copyright_part_tracks', ['part_id'],
        via: 'SELECT id FROM copyright_parts WHERE copyright_id IN (?)'),
    _Rows('part_links', ['from_part_id', 'to_part_id'],
        via: 'SELECT id FROM copyright_parts WHERE copyright_id IN (?)'),
  ], refs: [
    _Ref('artists', 'copyright_id'),
    _Ref('albums', 'copyright_id'),
    _Ref('tracks', 'copyright_id'),
  ]),
  // A part's descendants are captured as parts, as a playlist's are.
  SnapshotKind.parts: _Spec('copyright_parts', rows: [
    _Rows('copyright_part_tracks', ['part_id']),
    // The ways to and from it on its map.
    _Rows('part_links', ['from_part_id', 'to_part_id']),
  ], refs: [
    // Side branches leaving from it, which lose only that link.
    _Ref('copyright_parts', 'branch_of'),
  ]),
  SnapshotKind.versions: _Spec('version_groups', rows: [
    _Rows('version_group_tracks', ['group_id']),
  ]),
  SnapshotKind.tracks: _Spec('tracks', rows: [
    _Rows('track_aliases', ['track_id']),
    _Rows('track_credits', ['track_id']),
    _Rows('track_tags', ['track_id']),
    _Rows('track_subjects', ['track_id']),
    _Rows('copyright_part_tracks', ['track_id']),
    _Rows('version_group_tracks', ['track_id']),
    _Rows('lyrics', ['track_id']),
    _Rows('play_history', ['track_id']),
    _Rows('queue_items', ['track_id']),
    _Rows('playlist_items', ['track_id']),
    _Rows('playlist_track_order', ['track_id']),
    _Rows('pending_credits', ['track_id']),
    _Rows('home_items', ['ref_id'], homeKind: 'track'),
  ], refs: [
    _Ref('media_files', 'track_id'),
  ]),
};

/// The (table, column) pairs a kind's capture covers, for the coverage test.
Set<(String, String)> snapshotCoverage(SnapshotKind kind) {
  final spec = _specs[kind]!;
  return {
    for (final r in spec.rows)
      for (final c in r.columns) (r.table, c),
    for (final r in spec.refs) (r.table, r.column),
  };
}

/// The table a kind's entities live in.
String snapshotTable(SnapshotKind kind) => _specs[kind]!.table;

/// Every row around some entities, as it was: enough to put them back exactly.
class Snapshot {
  const Snapshot({
    required this.kind,
    required this.ids,
    required this.schemaVersion,
    required this.entities,
    required this.rows,
    required this.refs,
  });

  final SnapshotKind kind;

  /// The entities captured. For playlists, with their descendants.
  final List<int> ids;
  final int schemaVersion;

  /// The entities' own rows, by id.
  final List<Map<String, Object?>> entities;

  /// Related rows, by table.
  final Map<String, List<Map<String, Object?>>> rows;

  /// Pointing columns, `table.column` -> [(row id, value)].
  final Map<String, List<List<Object?>>> refs;

  /// sha256 of the canonical form: equal when, and only when, every captured
  /// row and value is the same.
  String get fingerprint => sha256.convert(utf8.encode(jsonEncode(_canonical()))).toString();

  /// Like [fingerprint], but blind to bookkeeping: when rows were touched
  /// (`updated_at`, `added_at`), the verified mark, and the ids of the rows
  /// around the entities. What undo's drift check compares.
  ///
  /// Undo takes a change back last operation first, so by the time a merge
  /// or delete is put back, the steps after it in the same change have been
  /// undone already. Those undos restore content, not bookkeeping: renaming
  /// back stamps `updated_at` again and marks the row verified, a link taken
  /// off and put back gets a new id. Compared exactly, that reads as an edit
  /// made since, and the person would be asked to force an undo nobody
  /// interfered with. An edit somebody did make changes content, and is
  /// still caught.
  String get contentFingerprint =>
      sha256.convert(utf8.encode(jsonEncode(_canonical(content: true)))).toString();

  static const _bookkeeping = {'updated_at', 'added_at', 'is_verified'};

  Map<String, Object?> _canonical({bool content = false}) {
    List<Map<String, Object?>> sorted(List<Map<String, Object?>> list, {bool related = false}) {
      final copy = [
        for (final m in list)
          Map.fromEntries(m.entries
              .where((e) => !content || !(_bookkeeping.contains(e.key) || (related && e.key == 'id')))
              .toList()
            ..sort((a, b) => a.key.compareTo(b.key))),
      ];
      copy.sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
      return copy;
    }

    return {
      'kind': kind.name,
      'ids': [...ids]..sort(),
      'entities': sorted(entities),
      'rows': {for (final k in (rows.keys.toList()..sort())) k: sorted(rows[k]!, related: true)},
      'refs': {
        for (final k in (refs.keys.toList()..sort()))
          k: ([...refs[k]!]..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)))),
      },
    };
  }

  Map<String, Object?> toJson() => {
        'v': 1,
        'kind': kind.name,
        'ids': ids,
        'schema': schemaVersion,
        'entities': entities,
        'rows': rows,
        'refs': refs,
      };

  static Snapshot fromJson(Map<String, Object?> json) => Snapshot(
        kind: SnapshotKind.values.byName(json['kind'] as String),
        ids: [for (final id in json['ids'] as List) id as int],
        schemaVersion: json['schema'] as int? ?? 0,
        entities: [for (final e in json['entities'] as List) Map<String, Object?>.from(e as Map)],
        rows: {
          for (final e in (json['rows'] as Map).entries)
            '${e.key}': [for (final r in e.value as List) Map<String, Object?>.from(r as Map)],
        },
        refs: {
          for (final e in (json['refs'] as Map).entries)
            '${e.key}': [for (final r in e.value as List) List<Object?>.from(r as List)],
        },
      );
}

/// Captures the exact rows around artists, albums, playlists, tags or
/// franchises, and puts them back with their original ids.
///
/// What makes the control API's merges and deletes undoable. The library's
/// own repositories can't do it: none recreates a row under its old id, some
/// columns have no writer at all, and a merge drops rows that collide on a
/// unique key. This works at the row level instead, from a table spec that a
/// test holds to every foreign key in the schema.
///
/// It is the one repository that writes rows wholesale, and it only ever
/// writes back what it read.
class SnapshotRepository {
  SnapshotRepository({required this.db, required this.searchIndexer});

  final MarmeladeDatabase db;
  final SearchIndexer searchIndexer;

  /// Captures [ids] of [kind]; for playlists, their descendants too.
  Future<Snapshot> capture(SnapshotKind kind, Iterable<int> ids) async {
    final spec = _specs[kind]!;
    var all = ids.toSet();
    if (kind == SnapshotKind.playlists || kind == SnapshotKind.parts) {
      all = await _withDescendants(spec.table, all);
    }
    final list = all.toList()..sort();
    final inList = list.isEmpty ? '-1' : list.join(',');

    Future<List<Map<String, Object?>>> select(String sql) async => [
          for (final row in await db.customSelect(sql).get()) {for (final e in row.data.entries) e.key: _plain(e.value)},
        ];

    final entities = await select('SELECT * FROM ${spec.table} WHERE id IN ($inList) ORDER BY id');
    final rows = <String, List<Map<String, Object?>>>{};
    for (final part in spec.rows) {
      final found = await select('SELECT * FROM ${part.table} WHERE ${part.where(inList)}');
      final into = rows.putIfAbsent(part.table, () => []);
      for (final row in found) {
        // A row can match two parts (a membership between two captured
        // artists): keep it once.
        if (!into.any((r) => _sameRow(part.table, r, row))) into.add(row);
      }
    }
    final refs = <String, List<List<Object?>>>{};
    for (final ref in spec.refs) {
      refs[ref.key] = [
        for (final row in await db
            .customSelect('SELECT id, ${ref.column} AS v FROM ${ref.table} WHERE ${ref.column} IN ($inList) ORDER BY id')
            .get())
          [row.data['id'], row.data['v']],
      ];
    }
    return Snapshot(
      kind: kind,
      ids: list,
      schemaVersion: db.schemaVersion,
      entities: entities,
      rows: rows,
      refs: refs,
    );
  }

  /// A fingerprint of everything [restore] would touch, as it is now: the
  /// same capture again, plus the current values of the pointing columns on
  /// every row the snapshot would reset.
  ///
  /// Taken right after a change and again at undo: when they differ,
  /// something was edited in between, and restoring would undo that edit too.
  /// Bookkeeping is left out (see [Snapshot.contentFingerprint]).
  Future<String> probe(Snapshot snapshot) async {
    final now = await capture(snapshot.kind, snapshot.ids);
    final spec = _specs[snapshot.kind]!;
    final pointed = <String, List<Object?>>{};
    for (final ref in spec.refs) {
      final ids = [for (final pair in snapshot.refs[ref.key] ?? const <List<Object?>>[]) pair[0]];
      if (ids.isEmpty) continue;
      pointed[ref.key] = [
        for (final row in await db
            .customSelect('SELECT id, ${ref.column} AS v FROM ${ref.table} WHERE id IN (${ids.join(',')}) ORDER BY id')
            .get())
          [row.data['id'], row.data['v']],
      ];
    }
    return sha256.convert(utf8.encode(jsonEncode([now.contentFingerprint, pointed]))).toString();
  }

  /// Puts [snapshot] back: the entities as they were, under their ids; the
  /// rows around them exactly as captured (anything around them now that
  /// was not, removed); the pointing columns back to their captured values.
  ///
  /// Throws [SnapshotConflict] when it cannot -- a name another row has
  /// taken since, say -- and then changes nothing.
  Future<void> restore(Snapshot snapshot) async {
    final spec = _specs[snapshot.kind]!;
    final inList = snapshot.ids.isEmpty ? '-1' : snapshot.ids.join(',');
    final touched = <String>{spec.table};
    try {
      await db.transaction(() async {
        // Rows go back in whatever order; the foreign keys are checked once,
        // at the end, when everything is in place.
        await db.customStatement('PRAGMA defer_foreign_keys = ON');

        for (final part in spec.rows) {
          await db.customStatement('DELETE FROM ${part.table} WHERE ${part.where(inList)}');
          touched.add(part.table);
        }

        for (final row in snapshot.entities) {
          final id = row['id'];
          final exists = await db
              .customSelect('SELECT 1 FROM ${spec.table} WHERE id = ?', variables: [Variable(id)])
              .getSingleOrNull();
          if (exists != null) {
            // Updated in place rather than replaced: a REPLACE deletes the
            // row first, and its foreign-key cascades would take everything
            // pointing at it along.
            final columns = [for (final c in row.keys) if (c != 'id') c];
            await db.customStatement(
              'UPDATE ${spec.table} SET ${columns.map((c) => '$c = ?').join(', ')} WHERE id = ?',
              [for (final c in columns) _sql(row[c]), id],
            );
          } else {
            await _insert(spec.table, row);
          }
        }

        for (final entry in snapshot.rows.entries) {
          for (final row in entry.value) {
            await _insert(entry.key, row, replace: true);
          }
          touched.add(entry.key);
        }

        for (final ref in spec.refs) {
          final captured = snapshot.refs[ref.key] ?? const [];
          final keep = {for (final pair in captured) pair[0]};
          // Anything pointing at the entities now that did not then: let go.
          final now = await db
              .customSelect('SELECT id FROM ${ref.table} WHERE ${ref.column} IN ($inList)')
              .get();
          for (final row in now) {
            if (!keep.contains(row.data['id'])) {
              await db.customStatement('UPDATE ${ref.table} SET ${ref.column} = NULL WHERE id = ?', [row.data['id']]);
            }
          }
          for (final pair in captured) {
            await db.customStatement('UPDATE ${ref.table} SET ${ref.column} = ? WHERE id = ?', [pair[1], pair[0]]);
          }
          touched.add(ref.table);
        }
      });
    } on SnapshotConflict {
      rethrow;
    } catch (e) {
      if ('$e'.contains('UNIQUE constraint failed')) {
        throw SnapshotConflict('Something with the same name exists now ($e).');
      }
      rethrow;
    }
    db.notifyUpdates({for (final t in touched) TableUpdate(t)});
    await _reindex(snapshot);
  }

  Future<void> _insert(String table, Map<String, Object?> row, {bool replace = false}) {
    final columns = row.keys.toList();
    return db.customStatement(
      'INSERT ${replace ? 'OR REPLACE ' : ''}INTO $table (${columns.join(', ')}) '
      'VALUES (${List.filled(columns.length, '?').join(', ')})',
      [for (final c in columns) _sql(row[c])],
    );
  }

  Future<void> _reindex(Snapshot snapshot) async {
    final entity = switch (snapshot.kind) {
      SnapshotKind.artists => SearchEntity.artist,
      SnapshotKind.albums => SearchEntity.album,
      SnapshotKind.playlists => SearchEntity.playlist,
      SnapshotKind.tags => SearchEntity.tag,
      SnapshotKind.copyrights => SearchEntity.copyright,
      SnapshotKind.tracks => SearchEntity.track,
      // Not searched for.
      SnapshotKind.parts || SnapshotKind.versions => null,
    };
    if (entity == null) return;
    for (final id in snapshot.ids) {
      final exists = await db
          .customSelect('SELECT 1 FROM ${snapshotTable(snapshot.kind)} WHERE id = ?', variables: [Variable(id)])
          .getSingleOrNull();
      if (exists == null) {
        await searchIndexer.removeEntity(entity, id);
      } else {
        await searchIndexer.reindexEntity(entity, id);
      }
    }
    switch (snapshot.kind) {
      case SnapshotKind.artists:
        await searchIndexer.reindexWorkOf(snapshot.ids);
        for (final id in snapshot.ids) {
          await searchIndexer.reindexArtistNeighbours(id);
        }
      case SnapshotKind.albums:
        for (final id in snapshot.ids) {
          await searchIndexer.reindexTracksOfAlbum(id);
        }
      case SnapshotKind.tags:
        // An artist's search text names the tags on it.
        final artists = {
          for (final row in snapshot.rows['artist_tags'] ?? const <Map<String, Object?>>[]) row['artist_id'] as int,
        };
        for (final id in artists) {
          await searchIndexer.reindexEntity(SearchEntity.artist, id);
        }
      case SnapshotKind.copyrights:
        final characters = {
          for (final pair in snapshot.refs['artists.copyright_id'] ?? const <List<Object?>>[]) pair[0] as int,
        };
        for (final id in characters) {
          await searchIndexer.reindexEntity(SearchEntity.artist, id);
        }
      case SnapshotKind.playlists:
      case SnapshotKind.parts:
      case SnapshotKind.versions:
      case SnapshotKind.tracks:
        break;
    }
  }

  Future<Set<int>> _withDescendants(String table, Set<int> ids) async {
    final all = {...ids};
    var frontier = {...ids};
    while (frontier.isNotEmpty) {
      final rows = await db
          .customSelect('SELECT id FROM $table WHERE parent_id IN (${frontier.join(',')})')
          .get();
      frontier = {for (final r in rows) r.data['id'] as int}..removeAll(all);
      all.addAll(frontier);
    }
    return all;
  }

  /// Rows of these tables without an `id` column are keyed by their own key.
  static bool _sameRow(String table, Map<String, Object?> a, Map<String, Object?> b) {
    if (a.containsKey('id')) return a['id'] == b['id'];
    return jsonEncode(a) == jsonEncode(b);
  }

  /// JSON-safe: blobs are carried as base64 with a marker.
  static Object? _plain(Object? value) =>
      value is Uint8List ? {'\$blob': base64Encode(value)} : value;

  static Object? _sql(Object? value) =>
      value is Map && value.containsKey('\$blob') ? base64Decode(value['\$blob'] as String) : value;
}

/// A restore that would clash with something made since.
class SnapshotConflict implements Exception {
  const SnapshotConflict(this.message);

  final String message;

  @override
  String toString() => message;
}
