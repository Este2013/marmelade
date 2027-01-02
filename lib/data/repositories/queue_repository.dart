import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

import '../db/database.dart';
import '../../l10n/tr.dart';

/// One entry in the play queue, with just enough track detail to render it.
class QueueEntry {
  const QueueEntry({
    required this.itemId,
    required this.trackId,
    required this.position,
    required this.title,
    required this.artistLine,
    required this.durationMs,
    required this.source,
    this.albumTitle,
    this.imagePath,
    this.sourceRefId,
    this.unshuffledPosition,
    this.isMissing = false,
    this.isAway = false,
    this.isFavorite = false,
  });

  /// Row id in `queue_items`, so a specific entry can be removed even when the
  /// same track appears several times.
  final int itemId;

  final int trackId;
  final int position;

  /// Where it was before the queue was shuffled, or null when it was not.
  final int? unshuffledPosition;

  final String title;
  final String artistLine;
  final int durationMs;

  /// A [QueueSource] name, so the UI can say where the track came from.
  final String source;

  final String? albumTitle;
  final String? imagePath;
  final int? sourceRefId;
  final bool isMissing;

  /// On another device, and left out when it is its turn.
  final bool isAway;

  final bool isFavorite;

  Duration get duration => Duration(milliseconds: durationMs);

  /// This entry, with what is drawn from the track taken from [fresh].
  ///
  /// What says *where* the entry is -- its row, its place in the order, where
  /// it came from -- stays as it was. A refresh answers "what do these tracks
  /// look like now", not "what is in the queue now": every change to the queue
  /// itself reloads it on its own, and a refresh that took the order too would
  /// be racing those.
  QueueEntry describedBy(QueueEntry fresh) => QueueEntry(
        itemId: itemId,
        trackId: trackId,
        position: position,
        unshuffledPosition: unshuffledPosition,
        source: source,
        sourceRefId: sourceRefId,
        title: fresh.title,
        artistLine: fresh.artistLine,
        durationMs: fresh.durationMs,
        albumTitle: fresh.albumTitle,
        imagePath: fresh.imagePath,
        isMissing: fresh.isMissing,
        isAway: fresh.isAway,
        isFavorite: fresh.isFavorite,
      );

  /// This entry, at another place in the order.
  QueueEntry _at(int position, {required int? unshuffledPosition}) => QueueEntry(
        itemId: itemId,
        trackId: trackId,
        position: position,
        unshuffledPosition: unshuffledPosition,
        source: source,
        sourceRefId: sourceRefId,
        title: title,
        artistLine: artistLine,
        durationMs: durationMs,
        albumTitle: albumTitle,
        imagePath: imagePath,
        isMissing: isMissing,
        isAway: isAway,
        isFavorite: isFavorite,
      );

  /// Whether [other] draws the same thing from its track as this one does.
  bool isDescribedLike(QueueEntry other) =>
      title == other.title &&
      artistLine == other.artistLine &&
      durationMs == other.durationMs &&
      albumTitle == other.albumTitle &&
      imagePath == other.imagePath &&
      isMissing == other.isMissing &&
      isAway == other.isAway &&
      isFavorite == other.isFavorite;
}

/// Reads and writes the persisted play queue.
///
/// Positions are sparse - multiples of [_positionStride] - so inserting a
/// "play next" entry is one row write rather than renumbering the tail.
class QueueRepository {
  QueueRepository(this.db);

  final MarmeladeDatabase db;

  static const _positionStride = 1000;

  /// Loads the queue in order.
  Future<List<QueueEntry>> load() async {
    final rows = await db.customSelect(
      '''
      SELECT
        q.id AS item_id, q.track_id AS track_id, q.position AS position,
        q.unshuffled_position AS unshuffled_position,
        q.source AS source, q.source_ref_id AS source_ref_id,
        t.title AS title, t.is_favorite AS is_favorite, COALESCE(t.duration_ms, 0) AS duration_ms,
        alb.title AS album_title,
        ti.stored_path AS image_path,
        (SELECT group_concat(ar.name, ', ') FROM track_credits tc
          JOIN artists ar ON ar.id = tc.artist_id
         WHERE tc.track_id = t.id AND tc.role = 'mainArtist') AS artist_line,
        (SELECT COUNT(*) FROM media_files mf
          WHERE mf.track_id = t.id AND mf.status = 'present') AS present_files,
        EXISTS (SELECT 1 FROM media_files mf
                 WHERE mf.track_id = t.id AND mf.status = 'away') AS is_away
      FROM queue_items q
      JOIN tracks t ON t.id = q.track_id
      LEFT JOIN albums alb ON alb.id = t.album_id
      LEFT JOIN v_track_artwork vt ON vt.track_id = t.id
      LEFT JOIN images ti ON ti.id = vt.image_id
      ORDER BY q.position, q.id
      ''',
    ).get();

    return [
      for (final row in rows)
        QueueEntry(
          itemId: row.read<int>('item_id'),
          trackId: row.read<int>('track_id'),
          position: row.read<int>('position'),
          unshuffledPosition: row.read<int?>('unshuffled_position'),
          title: row.read<String>('title'),
          artistLine: row.read<String?>('artist_line') ?? tr('Unknown artist'),
          durationMs: row.read<int>('duration_ms'),
          source: row.read<String>('source'),
          albumTitle: row.read<String?>('album_title'),
          imagePath: row.read<String?>('image_path'),
          isFavorite: row.read<bool>('is_favorite'),
          sourceRefId: row.read<int?>('source_ref_id'),
          isMissing: row.read<int>('present_files') == 0 && !row.read<bool>('is_away'),
            isAway: row.read<int>('present_files') == 0 && row.read<bool>('is_away'),
        ),
    ];
  }

  /// Emits whenever the queue changes.
  ///
  /// Carries the row count rather than nothing, so listeners can be driven by a
  /// stream with a real value type.
  Stream<int> watchChanges() =>
      db.select(db.queueItems).watch().map((rows) => rows.length);

  /// Emits whenever something a queue row is drawn from changes.
  ///
  /// A row shows a track's title, its artists, its album, its picture and
  /// whether its file is there, so those are the tables listened to. Not
  /// `queue_items` itself: the player already reloads after each change it
  /// makes to the queue, and what it would learn here it knows.
  ///
  /// Carries nothing, and says nothing about *what* changed -- a table-level
  /// signal cannot -- so a listener has to read the queue again to find out.
  Stream<void> watchDescriptions() => db
      .tableUpdates(TableUpdateQuery.onAllTables([
        db.tracks,
        db.albums,
        db.artists,
        db.trackCredits,
        db.images,
        db.mediaFiles,
      ]))
      .map<void>((_) {});

  /// Replaces the whole queue, in a random order when [shuffled].
  ///
  /// [unshuffled] then gives the order of [trackIds].
  Future<void> replaceWith(
    List<int> trackIds, {
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) async {
    await db.transaction(() async {
      await db.delete(db.queueItems).go();
      await _appendInternal(trackIds, source, sourceRefId, startAt: 0, shuffled: shuffled);
    });
  }

  /// Adds to the end of the queue.
  Future<void> append(
    List<int> trackIds, {
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) async {
    if (trackIds.isEmpty) return;
    await db.transaction(() async {
      final last = await _maxPosition();
      await _appendInternal(
        trackIds,
        source,
        sourceRefId,
        startAt: last + _positionStride,
      );
    });
  }

  /// Inserts immediately after [afterPosition], for "play next".
  ///
  /// Uses the gap between neighbouring positions, so nothing else has to move.
  /// Only when the gap is exhausted are positions rewritten.
  Future<void> insertNext(
    List<int> trackIds, {
    required int afterPosition,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) async {
    if (trackIds.isEmpty) return;
    await db.transaction(() async {
      final nextRow = await db.customSelect(
        'SELECT MIN(position) AS p FROM queue_items WHERE position > ?',
        variables: [Variable(afterPosition)],
      ).getSingle();
      final next = nextRow.read<int?>('p');

      // Room for the whole insert, plus one so positions stay distinct.
      final needed = trackIds.length + 1;
      if (next == null) {
        await _appendInternal(
          trackIds,
          source,
          sourceRefId,
          startAt: afterPosition + _positionStride,
        );
        return;
      }
      if (next - afterPosition < needed) {
        await _renumber();
        return insertNext(
          trackIds,
          afterPosition: afterPosition,
          source: source,
          sourceRefId: sourceRefId,
        );
      }

      final step = (next - afterPosition) ~/ needed;
      for (var i = 0; i < trackIds.length; i++) {
        await db.into(db.queueItems).insert(QueueItemsCompanion.insert(
              trackId: trackIds[i],
              position: afterPosition + step * (i + 1),
              source: Value(source),
              sourceRefId: Value(sourceRefId),
            ));
      }
    });
  }

  Future<void> _appendInternal(
    List<int> trackIds,
    QueueSource source,
    int? sourceRefId, {
    required int startAt,
    bool shuffled = false,
  }) async {
    final places = [for (var i = 0; i < trackIds.length; i++) i];
    if (shuffled) places.shuffle(Random());
    // One statement for all of them: a library of ten thousand songs is
    // otherwise as many rows to put together where the screen is drawn.
    await db.customInsert(
      '''
      INSERT INTO queue_items
        (track_id, position, unshuffled_position, source, source_ref_id, added_at)
      SELECT json_extract(value, '\$[0]'), json_extract(value, '\$[1]'),
             json_extract(value, '\$[2]'), ?2, ?3, ?4
      FROM json_each(?1)
      ''',
      variables: [
        Variable(jsonEncode([
          for (var slot = 0; slot < places.length; slot++)
            [
              trackIds[places[slot]],
              startAt + slot * _positionStride,
              shuffled ? startAt + places[slot] * _positionStride : null,
            ],
        ])),
        Variable(source.name),
        Variable<int>(sourceRefId),
        Variable(DateTime.now().toUtc()),
      ],
      updates: {db.queueItems},
    );
  }

  /// Removes one entry.
  Future<void> remove(int itemId) =>
      (db.delete(db.queueItems)..where((t) => t.id.equals(itemId))).go();

  /// Removes several entries.
  Future<void> removeAll(Iterable<int> itemIds) async {
    if (itemIds.isEmpty) return;
    await (db.delete(db.queueItems)..where((t) => t.id.isIn(itemIds))).go();
  }

  Future<void> clear() => db.delete(db.queueItems).go();

  /// Moves an entry to sit just before [beforeItemId], or to the end.
  Future<void> move(int itemId, {int? beforeItemId}) async {
    await db.transaction(() async {
      if (beforeItemId == null) {
        final last = await _maxPosition();
        await (db.update(db.queueItems)..where((t) => t.id.equals(itemId)))
            .write(QueueItemsCompanion(position: Value(last + _positionStride)));
        return;
      }

      final target = await (db.select(db.queueItems)
            ..where((t) => t.id.equals(beforeItemId)))
          .getSingleOrNull();
      if (target == null) return;

      final previousRow = await db.customSelect(
        'SELECT MAX(position) AS p FROM queue_items '
        'WHERE position < ? AND id != ?',
        variables: [Variable(target.position), Variable(itemId)],
      ).getSingle();
      final previous = previousRow.read<int?>('p') ?? (target.position - 2 * _positionStride);

      if (target.position - previous < 2) {
        await _renumber();
        return move(itemId, beforeItemId: beforeItemId);
      }

      await (db.update(db.queueItems)..where((t) => t.id.equals(itemId)))
          .write(QueueItemsCompanion(
        position: Value(previous + (target.position - previous) ~/ 2),
      ));
    });
  }

  /// [queue] shuffled once, with each entry remembering its previous place.
  ///
  /// "Shuffle once" rather than a shuffle mode: the queue is genuinely
  /// reordered, so what plays next is visible in the queue view instead of
  /// being decided invisibly at each track change. [unshuffled] puts it back.
  ///
  /// [keepItemId] stays where it is, so shuffling does not interrupt the track
  /// currently playing.
  ///
  /// Only works out the order. [saveOrder] writes it down, which takes longer
  /// than a tap should have to wait for.
  static List<QueueEntry> shuffled(List<QueueEntry> queue, {int? keepItemId}) {
    final movable = [for (final e in queue) if (e.itemId != keepItemId) e]
      ..shuffle(Random());
    var cursor = 0;
    return [
      // The kept entry holds its slot; everything else fills the rest in the
      // shuffled order.
      for (var slot = 0; slot < queue.length; slot++)
        () {
          final entry =
              queue[slot].itemId == keepItemId ? queue[slot] : movable[cursor++];
          return entry._at(
            slot * _positionStride,
            // Recorded once, so a second shuffle does not lose the original.
            unshuffledPosition: entry.unshuffledPosition ?? entry.position,
          );
        }(),
    ];
  }

  /// [queue] in the order from before it was shuffled.
  static List<QueueEntry> unshuffled(List<QueueEntry> queue) => [
        for (final e in queue)
          e._at(e.unshuffledPosition ?? e.position, unshuffledPosition: null),
      ]..sort((a, b) {
          final byPosition = a.position.compareTo(b.position);
          return byPosition != 0 ? byPosition : a.itemId.compareTo(b.itemId);
        });

  /// Writes down the places the entries of [queue] have.
  ///
  /// In one statement. One for each entry took seconds with a large library.
  Future<void> saveOrder(List<QueueEntry> queue) => db.customUpdate(
        '''
        UPDATE queue_items
        SET position = o.position, unshuffled_position = o.unshuffled
        FROM (
          SELECT json_extract(value, '\$[0]') AS id,
                 json_extract(value, '\$[1]') AS position,
                 json_extract(value, '\$[2]') AS unshuffled
          FROM json_each(?1)
        ) AS o
        WHERE queue_items.id = o.id
        ''',
        variables: [
          Variable(jsonEncode([
            for (final e in queue) [e.itemId, e.position, e.unshuffledPosition],
          ])),
        ],
        updates: {db.queueItems},
      );

  /// Whether the queue is currently shuffled.
  Future<bool> isShuffled() async {
    final row = await db.customSelect(
      'SELECT COUNT(*) AS c FROM queue_items '
      'WHERE unshuffled_position IS NOT NULL',
    ).getSingle();
    return row.read<int>('c') > 0;
  }

  /// Rewrites every position to restore even spacing.
  Future<void> _renumber() async {
    final items = await (db.select(db.queueItems)
          ..orderBy([
            (t) => OrderingTerm(expression: t.position),
            (t) => OrderingTerm(expression: t.id),
          ]))
        .get();
    for (var i = 0; i < items.length; i++) {
      await (db.update(db.queueItems)..where((t) => t.id.equals(items[i].id)))
          .write(QueueItemsCompanion(position: Value(i * _positionStride)));
    }
  }

  Future<int> _maxPosition() async {
    final row = await db
        .customSelect('SELECT COALESCE(MAX(position), 0) AS p FROM queue_items')
        .getSingle();
    return row.read<int>('p');
  }
}
