import 'package:drift/drift.dart';

import '../db/database.dart';

/// The control API's journal: every change an outside app asked for, from
/// proposal to applied to undone. See [ControlChanges].
///
/// Only writes bookkeeping. The edits themselves go through the library's own
/// repositories; this records that they happened and how to take them back.
class ChangeRepository {
  ChangeRepository(this.db);

  final MarmeladeDatabase db;

  Future<int> insert({
    required String client,
    required String status,
    required String tier,
    required String opsJson,
    String? summary,
    String? detailJson,
    String? inverseJson,
    String? error,
    DateTime? appliedAt,
  }) =>
      db.into(db.controlChanges).insert(ControlChangesCompanion.insert(
            client: client,
            summary: Value(summary),
            status: status,
            tier: tier,
            opsJson: opsJson,
            detailJson: Value(detailJson),
            inverseJson: Value(inverseJson),
            error: Value(error),
            appliedAt: Value(appliedAt),
            decidedAt: Value(appliedAt),
          ));

  Future<ControlChange?> get(int id) =>
      (db.select(db.controlChanges)..where((c) => c.id.equals(id)))
          .getSingleOrNull();

  /// Newest first, optionally only one [status].
  Future<List<ControlChange>> list({
    String? status,
    int limit = 50,
    int offset = 0,
  }) {
    final query = db.select(db.controlChanges)
      ..orderBy([(c) => OrderingTerm.desc(c.id)])
      ..limit(limit, offset: offset);
    if (status != null) query.where((c) => c.status.equals(status));
    return query.get();
  }

  Future<int> count({String? status}) async {
    final count = db.controlChanges.id.count();
    final query = db.selectOnly(db.controlChanges)..addColumns([count]);
    if (status != null) query.where(db.controlChanges.status.equals(status));
    return (await query.getSingle()).read(count) ?? 0;
  }

  /// The list the Activity section shows: whatever is pending first, then the
  /// rest; newest first within each.
  Stream<List<ControlChange>> watchActivity({int limit = 50}) {
    final query = db.select(db.controlChanges)
      ..orderBy([
        (c) => OrderingTerm(
              expression: c.status.equals('pending'),
              mode: OrderingMode.desc,
            ),
        (c) => OrderingTerm.desc(c.id),
      ])
      ..limit(limit);
    return query.watch();
  }

  /// How many wait for the person, for the badge.
  Stream<int> watchPendingCount() {
    final count = db.controlChanges.id.count();
    final query = db.selectOnly(db.controlChanges)
      ..addColumns([count])
      ..where(db.controlChanges.status.equals('pending'));
    return query.watchSingle().map((row) => row.read(count) ?? 0);
  }

  /// Moves a change on. Only the fields given are written; [decided],
  /// [applied] and [undone] stamp the matching date with now.
  Future<void> update(
    int id, {
    required String status,
    String? detailJson,
    String? inverseJson,
    String? error,
    bool clearError = false,
    bool decided = false,
    bool applied = false,
    bool undone = false,
  }) {
    final now = DateTime.now().toUtc();
    return (db.update(db.controlChanges)..where((c) => c.id.equals(id))).write(
      ControlChangesCompanion(
        status: Value(status),
        detailJson: detailJson == null ? const Value.absent() : Value(detailJson),
        inverseJson:
            inverseJson == null ? const Value.absent() : Value(inverseJson),
        error: clearError
            ? const Value(null)
            : (error == null ? const Value.absent() : Value(error)),
        decidedAt: decided ? Value(now) : const Value.absent(),
        appliedAt: applied ? Value(now) : const Value.absent(),
        undoneAt: undone ? Value(now) : const Value.absent(),
      ),
    );
  }
}
