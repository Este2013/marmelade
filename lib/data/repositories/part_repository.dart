import 'package:drift/drift.dart';

import '../../domain/models/copyright_map.dart';
import '../../domain/models/copyright_parts.dart';
import '../db/database.dart';

/// Reads and writes a franchise's structure: its parts (games, seasons, acts,
/// regions...) and which songs sit in each, in what role.
///
/// Nothing here decides what a franchise's songs are -- that is
/// `v_track_copyrights`. Parts only arrange them; a song can be in several, or
/// in none, and the Chapters view puts the ones in none at the end.
class PartRepository {
  PartRepository({required this.db});

  final MarmeladeDatabase db;

  // ------------------------------------------------------------------ reading

  /// Every part of [copyrightId], in no particular order: [buildChapters]
  /// arranges them.
  Stream<List<PartRow>> watchParts(int copyrightId) => db
      .customSelect(
        'SELECT p.*, im.stored_path AS image_path FROM copyright_parts p '
        'LEFT JOIN images im ON im.id = p.image_id '
        'WHERE p.copyright_id = ? ORDER BY p.sort_order, p.id',
        variables: [Variable(copyrightId)],
        readsFrom: {db.copyrightParts, db.images},
      )
      .watch()
      .map((rows) => [for (final row in rows) _part(row)]);

  /// Which songs are in [copyrightId]'s parts.
  Stream<List<PartTrackRow>> watchMemberships(int copyrightId) => db
      .customSelect(
        '''
        SELECT m.part_id, m.track_id, m.role, m.sort_order, m.note
        FROM copyright_part_tracks m
        JOIN copyright_parts p ON p.id = m.part_id
        WHERE p.copyright_id = ?
        ORDER BY m.part_id, m.sort_order, m.id
        ''',
        variables: [Variable(copyrightId)],
        readsFrom: {db.copyrightParts, db.copyrightPartTracks},
      )
      .watch()
      .map((rows) => [
            for (final row in rows)
              PartTrackRow(
                partId: row.read<int>('part_id'),
                trackId: row.read<int>('track_id'),
                role: row.read<String?>('role'),
                sortOrder: row.read<int>('sort_order'),
                note: row.read<String?>('note'),
              ),
          ]);

  Future<PartRow?> part(int id) async {
    final row = await db
        .customSelect(
          'SELECT p.*, im.stored_path AS image_path FROM copyright_parts p '
          'LEFT JOIN images im ON im.id = p.image_id WHERE p.id = ?',
          variables: [Variable(id)],
        )
        .getSingleOrNull();
    return row == null ? null : _part(row);
  }

  /// The songs in [partId], in order.
  Future<List<PartTrackRow>> membersOf(int partId) async => [
        for (final row in await db.customSelect(
          'SELECT * FROM copyright_part_tracks WHERE part_id = ? ORDER BY sort_order, id',
          variables: [Variable(partId)],
        ).get())
          PartTrackRow(
            partId: partId,
            trackId: row.read<int>('track_id'),
            role: row.read<String?>('role'),
            sortOrder: row.read<int>('sort_order'),
            note: row.read<String?>('note'),
          ),
      ];

  /// [partId] and every part inside it, however deep.
  Future<Set<int>> subtree(int partId) async {
    final rows = await db.customSelect(
      '''
      WITH RECURSIVE t(id) AS (
        SELECT ?1
        UNION SELECT p.id FROM copyright_parts p JOIN t ON p.parent_id = t.id
      )
      SELECT id FROM t
      ''',
      variables: [Variable(partId)],
    ).get();
    return {for (final r in rows) r.read<int>('id')};
  }

  /// How many parts are inside [partId] and how many songs are in it and
  /// them: what deleting it would take along.
  Future<({int parts, int tracks})> sizeOf(int partId) async {
    final ids = await subtree(partId);
    final tracks = await db
        .customSelect('SELECT COUNT(*) AS n FROM copyright_part_tracks WHERE part_id IN (${ids.join(',')})')
        .getSingle();
    return (parts: ids.length - 1, tracks: tracks.read<int>('n'));
  }

  /// Those of [trackIds] that are [copyrightId]'s songs.
  Future<Set<int>> franchiseTracks(int copyrightId, Iterable<int> trackIds) async {
    final ids = trackIds.toSet();
    if (ids.isEmpty) return {};
    final rows = await db.customSelect(
      'SELECT track_id FROM v_track_copyrights '
      'WHERE copyright_id = ? AND track_id IN (${ids.join(',')})',
      variables: [Variable(copyrightId)],
    ).get();
    return {for (final r in rows) r.read<int>('track_id')};
  }

  /// [albumId]'s songs that are [copyrightId]'s, in disc and track order.
  Future<List<int>> albumTracks(int copyrightId, int albumId) async {
    final rows = await db.customSelect(
      '''
      SELECT t.id FROM tracks t
      JOIN v_track_copyrights vc ON vc.track_id = t.id AND vc.copyright_id = ?
      WHERE t.album_id = ?
      ORDER BY COALESCE(t.disc_no, 1), COALESCE(t.track_no, 1 << 30), lower(t.title), t.id
      ''',
      variables: [Variable(copyrightId), Variable(albumId)],
    ).get();
    return [for (final r in rows) r.read<int>('id')];
  }

  /// The ways between [copyrightId]'s places, in the order they were made.
  Stream<List<PartLinkRow>> watchLinks(int copyrightId) => db
      .customSelect(
        _linksSql,
        variables: [Variable(copyrightId)],
        readsFrom: {db.partLinks, db.copyrightParts},
      )
      .watch()
      .map((rows) => [for (final row in rows) _link(row)]);

  Future<List<PartLinkRow>> linksOf(int copyrightId) async => [
        for (final row in await db.customSelect(
          _linksSql,
          variables: [Variable(copyrightId)],
        ).get())
          _link(row),
      ];

  /// The way between [a] and [b], whichever way round it was made.
  Future<PartLinkRow?> linkBetween(int a, int b) async {
    final row = await db.customSelect(
      'SELECT * FROM part_links WHERE (from_part_id = ?1 AND to_part_id = ?2) '
      'OR (from_part_id = ?2 AND to_part_id = ?1) LIMIT 1',
      variables: [Variable(a), Variable(b)],
    ).getSingleOrNull();
    return row == null ? null : _link(row);
  }

  static const _linksSql = '''
      SELECT l.* FROM part_links l
      JOIN copyright_parts p ON p.id = l.from_part_id
      WHERE p.copyright_id = ?
      ORDER BY l.id
      ''';

  // ------------------------------------------------------------------ writing

  /// Draws [partId] on its parent's map as [shape] (see [MapShape]), or
  /// takes it off the map for null.
  Future<void> setShape(int partId, MapShape? shape) =>
      (db.update(db.copyrightParts)..where((p) => p.id.equals(partId))).write(
        CopyrightPartsCompanion(
          mapShape: Value(shape?.encode()),
          source: const Value('user'),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

  /// Makes [link] the way between its two places, replacing whatever way
  /// was between them, either way round.
  Future<void> link(PartLinkRow link) => db.transaction(() async {
        await unlink(link.fromPartId, link.toPartId);
        await db.into(db.partLinks).insert(PartLinksCompanion.insert(
              fromPartId: link.fromPartId,
              toPartId: link.toPartId,
              label: Value(link.label),
              style: Value(link.style),
              oneWay: Value(link.oneWay),
            ));
      });

  /// Takes away the way between [a] and [b], whichever way round. Returns
  /// whether there was one.
  Future<bool> unlink(int a, int b) async {
    final gone = await (db.delete(db.partLinks)
          ..where((l) =>
              (l.fromPartId.equals(a) & l.toPartId.equals(b)) |
              (l.fromPartId.equals(b) & l.toPartId.equals(a))))
        .go();
    return gone > 0;
  }

  /// Makes a part, last among its siblings unless [position] (0 is first)
  /// says otherwise.
  Future<int> create({
    required int copyrightId,
    required String name,
    String kind = 'part',
    int? parentId,
    String? releaseDate,
    String? notes,
    String source = 'user',
    int? position,
    double? height,
    int? branchOf,
  }) {
    return db.transaction(() async {
      final order = await _slot(copyrightId, parentId, position);
      return db.into(db.copyrightParts).insert(CopyrightPartsCompanion.insert(
            copyrightId: copyrightId,
            name: name,
            kind: Value(kind),
            parentId: Value(parentId),
            sortOrder: Value(order),
            releaseDate: Value(releaseDate),
            notes: Value(notes),
            source: Value(source),
            height: Value(height),
            branchOf: Value(branchOf),
          ));
    });
  }

  /// Changes what is given. [parentId] and [position] together move it: to the
  /// end of its new siblings, or to [position] among them.
  Future<void> update(
    int id, {
    String? name,
    String? kind,
    Value<int?> parentId = const Value.absent(),
    Value<String?> releaseDate = const Value.absent(),
    Value<String?> notes = const Value.absent(),
    Value<double?> height = const Value.absent(),
    Value<int?> branchOf = const Value.absent(),
    int? position,
  }) {
    return db.transaction(() async {
      final current = await part(id);
      if (current == null) return;
      final parent = parentId.present ? parentId.value : current.parentId;
      final moves = parent != current.parentId || position != null;
      await (db.update(db.copyrightParts)..where((p) => p.id.equals(id))).write(
        CopyrightPartsCompanion(
          name: name == null ? const Value.absent() : Value(name),
          kind: kind == null ? const Value.absent() : Value(kind),
          parentId: parentId,
          releaseDate: releaseDate,
          notes: notes,
          height: height,
          branchOf: branchOf,
          // Edited by hand now, so a rule leaves it alone.
          source: const Value('user'),
          sortOrder: moves
              ? Value(await _slot(current.copyrightId, parent, position, except: id))
              : const Value.absent(),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
    });
  }

  /// Deletes [id], the parts inside it and their songs' places in them. The
  /// songs themselves stay.
  Future<void> delete(int id) =>
      (db.delete(db.copyrightParts)..where((p) => p.id.equals(id))).go();

  /// Puts [trackIds] in [partId], after what is there, in the order given.
  /// Songs already in it keep their place; [role], when given, is set on all
  /// of them. Returns how many were new.
  Future<int> addTracks(
    int partId,
    List<int> trackIds, {
    String? role,
    String source = 'user',
  }) {
    return db.transaction(() async {
      final existing = {for (final m in await membersOf(partId)) m.trackId: m};
      final last = await db.customSelect(
        'SELECT MAX(sort_order) AS n FROM copyright_part_tracks WHERE part_id = ?',
        variables: [Variable(partId)],
      ).getSingle();
      var next = (last.read<int?>('n') ?? -1) + 1;
      var added = 0;
      final seen = <int>{};
      for (final trackId in trackIds) {
        if (!seen.add(trackId)) continue;
        if (existing.containsKey(trackId)) {
          if (role != null && existing[trackId]!.role != role) {
            await (db.update(db.copyrightPartTracks)
                  ..where((m) => m.partId.equals(partId) & m.trackId.equals(trackId)))
                .write(CopyrightPartTracksCompanion(role: Value(role)));
          }
          continue;
        }
        await db.into(db.copyrightPartTracks).insert(CopyrightPartTracksCompanion.insert(
              partId: partId,
              trackId: trackId,
              role: Value(role),
              sortOrder: Value(next++),
              source: Value(source),
            ));
        added++;
      }
      return added;
    });
  }

  /// Sets the role of [trackIds] in [partId]: null clears it.
  Future<void> setRole(int partId, List<int> trackIds, String? role) =>
      (db.update(db.copyrightPartTracks)
            ..where((m) => m.partId.equals(partId) & m.trackId.isIn(trackIds)))
          .write(CopyrightPartTracksCompanion(role: Value(role)));

  /// Takes [trackIds] out of [partId]. Returns how many were in it.
  Future<int> removeTracks(int partId, List<int> trackIds) =>
      (db.delete(db.copyrightPartTracks)
            ..where((m) => m.partId.equals(partId) & m.trackId.isIn(trackIds)))
          .go();

  /// Makes [rows] the whole of [partId]'s songs, as they are: for undo.
  Future<void> replaceMembers(int partId, List<PartTrackRow> rows) {
    return db.transaction(() async {
      await (db.delete(db.copyrightPartTracks)..where((m) => m.partId.equals(partId))).go();
      for (final row in rows) {
        await db.into(db.copyrightPartTracks).insert(CopyrightPartTracksCompanion.insert(
              partId: partId,
              trackId: row.trackId,
              role: Value(row.role),
              sortOrder: Value(row.sortOrder),
              note: Value(row.note),
            ));
      }
    });
  }

  // ------------------------------------------------------------------ helpers

  /// The sort order for a part going to [position] among [parentId]'s
  /// children (the end when null), making room by moving the ones after it.
  Future<int> _slot(int copyrightId, int? parentId, int? position, {int? except}) async {
    final siblings = await db.customSelect(
      'SELECT id FROM copyright_parts WHERE copyright_id = ? AND parent_id IS ? '
      '${except == null ? '' : 'AND id != $except '}'
      'ORDER BY sort_order, id',
      variables: [Variable(copyrightId), Variable(parentId)],
    ).get();
    final ids = [for (final r in siblings) r.read<int>('id')];
    final at = position == null ? ids.length : position.clamp(0, ids.length);
    // Renumber the siblings around the gap: orders stay 0..n, so the next
    // move has a clean slate.
    for (var i = 0; i < ids.length; i++) {
      final order = i < at ? i : i + 1;
      await db.customStatement(
        'UPDATE copyright_parts SET sort_order = ? WHERE id = ?',
        [order, ids[i]],
      );
    }
    return at;
  }

  static PartLinkRow _link(QueryRow row) => PartLinkRow(
        fromPartId: row.read<int>('from_part_id'),
        toPartId: row.read<int>('to_part_id'),
        label: row.read<String?>('label'),
        style: row.read<String>('style'),
        oneWay: row.read<bool>('one_way'),
      );

  static PartRow _part(QueryRow row) => PartRow(
        id: row.read<int>('id'),
        copyrightId: row.read<int>('copyright_id'),
        parentId: row.read<int?>('parent_id'),
        kind: row.read<String>('kind'),
        name: row.read<String>('name'),
        sortOrder: row.read<int>('sort_order'),
        releaseDate: row.read<String?>('release_date'),
        notes: row.read<String?>('notes'),
        source: row.read<String>('source'),
        height: row.read<double?>('height'),
        branchOf: row.read<int?>('branch_of'),
        imageId: row.read<int?>('image_id'),
        imagePath: row.data.containsKey('image_path') ? row.read<String?>('image_path') : null,
        mapShape: row.read<String?>('map_shape'),
      );
}
