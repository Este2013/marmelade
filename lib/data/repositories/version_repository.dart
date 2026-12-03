import 'package:drift/drift.dart';

import '../../domain/models/versions.dart';
import '../db/database.dart';

/// Reads and writes version groups: songs that are versions of one another.
///
/// Nothing here is tied to a franchise or an album -- a song's instrumental on
/// a single, a remix on someone else's album, the same recording on a best-of
/// all group the same way.
class VersionRepository {
  VersionRepository({required this.db});

  final MarmeladeDatabase db;

  // ------------------------------------------------------------------ reading

  /// The groups holding any of [copyrightId]'s songs, and everything in them
  /// (including songs from outside the franchise).
  Stream<(List<VersionGroupRow>, List<VersionMemberRow>)> watchForCopyright(int copyrightId) => _watch(
        'SELECT m.group_id FROM version_group_tracks m '
        'JOIN v_track_copyrights vc ON vc.track_id = m.track_id WHERE vc.copyright_id = ?',
        [Variable(copyrightId)],
        {db.tracks, db.albums, db.trackCredits, db.artists},
      );

  /// The groups holding any of [albumId]'s songs, and everything in them.
  Stream<(List<VersionGroupRow>, List<VersionMemberRow>)> watchForAlbum(int albumId) => _watch(
        'SELECT m.group_id FROM version_group_tracks m '
        'JOIN tracks t ON t.id = m.track_id WHERE t.album_id = ?',
        [Variable(albumId)],
        {db.tracks},
      );

  /// The groups [trackId] is in, and everything in them.
  Stream<(List<VersionGroupRow>, List<VersionMemberRow>)> watchForTrack(int trackId) => _watch(
        'SELECT group_id FROM version_group_tracks WHERE track_id = ?',
        [Variable(trackId)],
        const {},
      );

  Stream<(List<VersionGroupRow>, List<VersionMemberRow>)> _watch(
    String groupIds,
    List<Variable> variables,
    Set<ResultSetImplementation> alsoReads,
  ) {
    return db
        .customSelect(
          '''
          SELECT g.id, g.kind, g.name, g.notes, g.source,
                 m.track_id, m.variant, m.sort_order, m.note
          FROM version_groups g
          JOIN version_group_tracks m ON m.group_id = g.id
          WHERE g.id IN ($groupIds)
          ORDER BY g.id, m.sort_order, m.id
          ''',
          variables: variables,
          readsFrom: {db.versionGroups, db.versionGroupTracks, ...alsoReads},
        )
        .watch()
        .map((rows) {
      final groups = <int, VersionGroupRow>{};
      final members = <VersionMemberRow>[];
      for (final row in rows) {
        final id = row.read<int>('id');
        groups.putIfAbsent(id, () => _group(row));
        members.add(VersionMemberRow(
          groupId: id,
          trackId: row.read<int>('track_id'),
          variant: row.read<String?>('variant'),
          sortOrder: row.read<int>('sort_order'),
          note: row.read<String?>('note'),
        ));
      }
      return (groups.values.toList(), members);
    });
  }

  /// For every song in a `versions` group, how many songs that group has: what
  /// a song's menu needs to offer its other versions without a query of its
  /// own. Small -- one row per grouped song.
  Stream<Map<int, int>> watchIndex() => db
      .customSelect(
        '''
        SELECT m.track_id, COUNT(*) OVER (PARTITION BY m.group_id) AS n
        FROM version_group_tracks m
        JOIN version_groups g ON g.id = m.group_id
        WHERE g.kind = '$versionsKind'
        ''',
        readsFrom: {db.versionGroups, db.versionGroupTracks},
      )
      .watch()
      .map((rows) => {for (final r in rows) r.read<int>('track_id'): r.read<int>('n')});

  Future<VersionGroupRow?> group(int id) async {
    final row = await db
        .customSelect('SELECT * FROM version_groups WHERE id = ?', variables: [Variable(id)])
        .getSingleOrNull();
    return row == null ? null : _group(row);
  }

  /// The songs in [groupId], in order.
  Future<List<VersionMemberRow>> membersOf(int groupId) async => [
        for (final row in await db.customSelect(
          'SELECT * FROM version_group_tracks WHERE group_id = ? ORDER BY sort_order, id',
          variables: [Variable(groupId)],
        ).get())
          VersionMemberRow(
            groupId: groupId,
            trackId: row.read<int>('track_id'),
            variant: row.read<String?>('variant'),
            sortOrder: row.read<int>('sort_order'),
            note: row.read<String?>('note'),
          ),
      ];

  /// For each of [trackIds] in a group of [kind] (other than [except]), that
  /// group.
  Future<Map<int, VersionGroupRow>> groupsOf(
    Iterable<int> trackIds, {
    String kind = versionsKind,
    int? except,
  }) async {
    final ids = trackIds.toSet();
    if (ids.isEmpty) return {};
    final rows = await db.customSelect(
      'SELECT m.track_id, g.* FROM version_group_tracks m '
      'JOIN version_groups g ON g.id = m.group_id '
      'WHERE g.kind = ? AND m.track_id IN (${ids.join(',')})'
      '${except == null ? '' : ' AND g.id != $except'}',
      variables: [Variable(kind)],
    ).get();
    return {for (final r in rows) r.read<int>('track_id'): _group(r)};
  }

  /// Every song, as the suggestions read it: title, album, who is credited on
  /// it or its album, length, and the `versions` group it is in already.
  Future<List<VersionCandidate>> candidates() async {
    final artists = <int, Set<int>>{};
    for (final r in await db.customSelect(
      'SELECT tc.track_id AS id, tc.artist_id FROM track_credits tc '
      'UNION SELECT t.id, ac.artist_id FROM tracks t JOIN album_credits ac ON ac.album_id = t.album_id',
    ).get()) {
      artists.putIfAbsent(r.read<int>('id'), () => {}).add(r.read<int>('artist_id'));
    }
    final rows = await db.customSelect(
      '''
      SELECT t.id, t.title, t.album_id, t.duration_ms,
             (SELECT m.group_id FROM version_group_tracks m
              JOIN version_groups g ON g.id = m.group_id
              WHERE m.track_id = t.id AND g.kind = '$versionsKind' LIMIT 1) AS group_id
      FROM tracks t
      ''',
    ).get();
    return [
      for (final r in rows)
        VersionCandidate(
          id: r.read<int>('id'),
          title: r.read<String>('title'),
          albumId: r.read<int?>('album_id'),
          artistIds: artists[r.read<int>('id')] ?? const {},
          durationMs: r.read<int?>('duration_ms') ?? 0,
          groupId: r.read<int?>('group_id'),
        ),
    ];
  }

  /// How each kind of version looks, by [versionLookKey].
  Stream<Map<String, VersionLook>> watchLooks() => db.select(db.versionLooks).watch().map(
        (rows) => {
          for (final r in rows) r.labelKey: VersionLook(icon: r.icon, picture: r.picture),
        },
      );

  // ------------------------------------------------------------------ writing

  /// Says how [label] looks wherever it is collapsed to a square: [icon] by
  /// name, or [picture] ([lookFromArtist] / [lookFromAlbum]). Neither puts
  /// it back to its initials.
  Future<void> setLook(String label, {String? icon, String? picture}) async {
    final key = versionLookKey(label);
    if (icon == null && picture == null) {
      await (db.delete(db.versionLooks)..where((l) => l.labelKey.equals(key))).go();
      return;
    }
    await db.into(db.versionLooks).insertOnConflictUpdate(VersionLooksCompanion.insert(
          labelKey: key,
          label: label.trim(),
          icon: Value(icon),
          picture: Value(picture),
          updatedAt: Value(DateTime.now().toUtc()),
        ));
  }

  Future<int> create({
    required String name,
    String kind = versionsKind,
    String? notes,
    String source = 'user',
  }) =>
      db.into(db.versionGroups).insert(VersionGroupsCompanion.insert(
            name: name,
            kind: Value(kind),
            notes: Value(notes),
            source: Value(source),
          ));

  Future<void> update(
    int id, {
    String? name,
    String? kind,
    Value<String?> notes = const Value.absent(),
  }) =>
      (db.update(db.versionGroups)..where((g) => g.id.equals(id))).write(VersionGroupsCompanion(
        name: name == null ? const Value.absent() : Value(name),
        kind: kind == null ? const Value.absent() : Value(kind),
        notes: notes,
        source: const Value('user'),
        updatedAt: Value(DateTime.now().toUtc()),
      ));

  /// Deletes the group. Its songs stay.
  Future<void> delete(int id) => (db.delete(db.versionGroups)..where((g) => g.id.equals(id))).go();

  /// Puts [members] -- (track, version) -- in [groupId] after what is there, in
  /// the order given. A song already in it keeps its place, and takes the
  /// version given when [relabel]. Returns how many were new.
  Future<int> addTracks(
    int groupId,
    List<(int, String?)> members, {
    bool relabel = true,
    String source = 'user',
  }) {
    return db.transaction(() async {
      final existing = {for (final m in await membersOf(groupId)) m.trackId: m};
      var next = existing.values.fold<int>(-1, (n, m) => m.sortOrder > n ? m.sortOrder : n) + 1;
      var added = 0;
      final seen = <int>{};
      for (final (trackId, variant) in members) {
        if (!seen.add(trackId)) continue;
        final there = existing[trackId];
        if (there != null) {
          if (relabel && there.variant != variant) await setVariant(groupId, [trackId], variant);
          continue;
        }
        await db.into(db.versionGroupTracks).insert(VersionGroupTracksCompanion.insert(
              groupId: groupId,
              trackId: trackId,
              variant: Value(variant),
              sortOrder: Value(next++),
              source: Value(source),
            ));
        added++;
      }
      return added;
    });
  }

  /// Says which version [trackIds] are in [groupId]; null makes them the
  /// original.
  Future<void> setVariant(int groupId, List<int> trackIds, String? variant) =>
      (db.update(db.versionGroupTracks)
            ..where((m) => m.groupId.equals(groupId) & m.trackId.isIn(trackIds)))
          .write(VersionGroupTracksCompanion(variant: Value(variant)));

  /// Takes [trackIds] out of [groupId]. Returns how many were in it.
  Future<int> removeTracks(int groupId, List<int> trackIds) =>
      (db.delete(db.versionGroupTracks)
            ..where((m) => m.groupId.equals(groupId) & m.trackId.isIn(trackIds)))
          .go();

  /// Makes [rows] the whole of [groupId]'s songs, as they are: for undo.
  Future<void> replaceMembers(int groupId, List<VersionMemberRow> rows) {
    return db.transaction(() async {
      await (db.delete(db.versionGroupTracks)..where((m) => m.groupId.equals(groupId))).go();
      for (final row in rows) {
        await db.into(db.versionGroupTracks).insert(VersionGroupTracksCompanion.insert(
              groupId: groupId,
              trackId: row.trackId,
              variant: Value(row.variant),
              sortOrder: Value(row.sortOrder),
              note: Value(row.note),
            ));
      }
    });
  }

  static VersionGroupRow _group(QueryRow row) => VersionGroupRow(
        id: row.read<int>('id'),
        kind: row.read<String>('kind'),
        name: row.read<String>('name'),
        notes: row.read<String?>('notes'),
        source: row.read<String>('source'),
      );
}
