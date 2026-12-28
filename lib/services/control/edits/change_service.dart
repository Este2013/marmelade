import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:marmelade_control/marmelade_control.dart';

import '../../../app/providers.dart';
import '../../../core/logging/app_log.dart';
import '../../../data/db/database.dart';
import '../../../data/repositories/change_repository.dart';
import 'operation.dart';
import 'registry.dart';

/// The policy said no: an operation's tier is set to Off.
class PolicyRefused implements Exception {
  const PolicyRefused(this.tier, this.ops);

  final PolicyTier tier;

  /// The operation names that tier covers in the change.
  final List<String> ops;
}

/// One or more operations could not be done as asked. Nothing was written.
class ChangeProblems implements Exception {
  const ChangeProblems(this.problems);

  final List<OperationProblem> problems;

  @override
  String toString() =>
      problems.map((p) => 'ops[${p.index}] ${p.op}: ${p.message}').join('; ');
}

/// A change moved on, for the event socket and the app's snackbars.
class ChangeEvent {
  const ChangeEvent(this.change, {this.fromApp = false});

  final ChangeDto change;

  /// True when an app did it -- proposed, applied or withdrew it -- rather
  /// than the person in the app. Only those are announced back to them.
  final bool fromApp;
}

/// Runs the changes outside apps ask for, and keeps the record of them.
///
/// Every change goes the same way:
/// 1. each operation is looked up, and its tier checked against the policy
///    the person set -- Off refuses the whole change, Ask turns it into a
///    proposal, Apply lets it through;
/// 2. it is run once inside a transaction that is then rolled back, which
///    checks every argument against the library as it really is (operations
///    see what the ones before them did) and gives the sentences a person
///    reviews, without writing anything;
/// 3. if it is to happen, it is run again for real, inside one transaction
///    with its journal row, so a change is either wholly applied and recorded
///    or not at all.
///
/// Undo runs the stored inverse the same way. A step whose target changed
/// since stops it with a [DriftError], unless the person says to go ahead.
class ChangeService {
  ChangeService({
    required this.container,
    required this.registry,
    required this.policy,
  });

  /// Where the repositories and the database come from.
  final ProviderContainer container;
  final OperationRegistry registry;

  /// The person's setting for a tier, read at the moment it is needed.
  final TierPolicy Function(PolicyTier tier) policy;

  final _events = StreamController<ChangeEvent>.broadcast();

  /// Every change created, decided, applied or undone.
  Stream<ChangeEvent> get events => _events.stream;

  MarmeladeDatabase get _db => container.read(databaseProvider);
  ChangeRepository get _journal => ChangeRepository(_db);

  Future<void> dispose() => _events.close();

  // ------------------------------------------------------------- submitting

  /// A change from a client: applied, kept for review, previewed, or refused
  /// ([PolicyRefused], [ChangeProblems]).
  Future<ChangeDto> submit(ChangeRequest request, {required String client}) async {
    // Arguments starting with an underscore steer undo; a client has no
    // business sending them.
    final ops = [
      for (final op in request.ops)
        {for (final e in op.entries) if (!e.key.startsWith('_')) e.key: e.value},
    ];

    final problems = <OperationProblem>[];
    final operations = <Operation>[];
    for (var i = 0; i < ops.length; i++) {
      final name = ops[i]['op'] as String;
      final operation = registry[name];
      if (operation == null || !registry.offers(operation)) {
        problems.add((index: i, op: name, message: 'There is no operation called "$name". See GET /v1/operations.'));
      } else {
        operations.add(operation);
      }
    }
    if (problems.isNotEmpty) throw ChangeProblems(problems);

    final tier = _strictest(operations.map((o) => o.tier));
    for (final candidate in PolicyTier.values) {
      final covered = [for (final o in operations) if (o.tier == candidate) o.name];
      if (covered.isNotEmpty && policy(candidate) == TierPolicy.off) {
        throw PolicyRefused(candidate, covered);
      }
    }
    // A tier that can never be applied directly (merges, deletes) waits for
    // the person whatever its stored setting says -- the settings page cannot
    // set it to Apply, and this does not rely on that.
    final ask = operations.any((o) => policy(o.tier) == TierPolicy.ask || !o.tier.allowsApply);

    // What has to happen outside the change's transaction -- fetching a
    // picture -- happens once, here; what it found travels with the change.
    final outside = EditContext(container);
    for (var i = 0; i < ops.length; i++) {
      try {
        ops[i] = await operations[i].resolve(outside, ops[i]);
      } on OperationError catch (e) {
        throw ChangeProblems([(index: i, op: operations[i].name, message: e.message)]);
      }
    }

    // Checked and described against the library as it is, then rolled back.
    final dryRun = await _run(ops);
    final details = [for (final a in dryRun) a.detail];
    final now = DateTime.now().toUtc();

    if (request.preview) {
      return ChangeDto(
        id: 0,
        client: client,
        summary: request.summary,
        status: ask ? ChangeStatus.pending : ChangeStatus.applied,
        tier: tier,
        createdAt: now,
        ops: details,
      );
    }

    if (ask) {
      final id = await _journal.insert(
        client: client,
        summary: request.summary,
        status: ChangeStatus.pending.name,
        tier: tier.name,
        opsJson: jsonEncode(ops),
        detailJson: _detailJson(details),
      );
      return _announce(id, fromApp: true);
    }

    late int id;
    await _run(ops, commit: (applied) async {
      id = await _journal.insert(
        client: client,
        summary: request.summary,
        status: ChangeStatus.applied.name,
        tier: tier.name,
        opsJson: jsonEncode(ops),
        detailJson: _detailJson([for (final a in applied) a.detail]),
        inverseJson: _inverseJson(applied),
        appliedAt: DateTime.now().toUtc(),
      );
    });
    AppLog.instance.info('control change applied',
        tag: 'control', fields: {'id': id, 'client': client, 'ops': ops.length});
    return _announce(id, fromApp: true);
  }

  // ---------------------------------------------------- deciding, in the app

  /// Applies a pending change. If the library has moved on so that it can no
  /// longer be done, it stays pending with the reason, and [ChangeProblems]
  /// says what; it can then only be rejected.
  Future<ChangeDto> approve(int id) async {
    final row = await _pending(id);
    final ops = _decodeOps(row.opsJson);
    try {
      await _run(ops, commit: (applied) => _journal.update(
            id,
            status: ChangeStatus.applied.name,
            detailJson: _detailJson([for (final a in applied) a.detail]),
            inverseJson: _inverseJson(applied),
            clearError: true,
            decided: true,
            applied: true,
          ));
    } on ChangeProblems catch (e) {
      await _journal.update(id, status: ChangeStatus.pending.name, error: e.toString());
      unawaited(_announce(id));
      rethrow;
    }
    return _announce(id);
  }

  Future<ChangeDto> reject(int id) async {
    await _pending(id);
    await _journal.update(id, status: ChangeStatus.rejected.name, decided: true);
    return _announce(id);
  }

  /// A client takes back its own pending change.
  Future<ChangeDto> withdraw(int id, {required String client}) async {
    final row = await _pending(id);
    if (row.client != client) {
      throw const ChangeProblems([(index: 0, op: '', message: 'Only the app that proposed a change can withdraw it.')]);
    }
    await _journal.update(id, status: ChangeStatus.withdrawn.name, decided: true);
    return _announce(id, fromApp: true);
  }

  /// Undoes an applied change. [force] goes ahead even where something was
  /// edited since, which [DriftError] otherwise stops.
  Future<ChangeDto> undo(int id, {bool force = false}) async {
    final row = await _journal.get(id);
    if (row == null || row.status != ChangeStatus.applied.name) {
      throw ChangeProblems([(index: 0, op: '', message: 'Change $id is not one that can be undone.')]);
    }
    final inverse = [
      for (final op in _decodeOps(row.inverseJson ?? '[]'))
        {...op, if (force) '_force': true},
    ];
    await _run(inverse, internal: true, commit: (_) => _journal.update(
          id,
          status: ChangeStatus.undone.name,
          undone: true,
        ));
    AppLog.instance.info('control change undone',
        tag: 'control', fields: {'id': id, 'forced': force});
    return _announce(id);
  }

  // ---------------------------------------------------------------- reading

  Future<ChangeDto?> get(int id) async {
    final row = await _journal.get(id);
    return row == null ? null : toDto(row);
  }

  Future<int> count({ChangeStatus? status}) => _journal.count(status: status?.name);

  Future<List<ChangeDto>> list({ChangeStatus? status, int limit = 50, int offset = 0}) async => [
        for (final row in await _journal.list(status: status?.name, limit: limit, offset: offset))
          toDto(row),
      ];

  static ChangeDto toDto(ControlChange row) {
    final details = <OperationDetail>[];
    final detail = row.detailJson == null ? null : jsonDecode(row.detailJson!);
    if (detail is List) {
      for (final d in detail) {
        if (d is Map) details.add(OperationDetail.fromJson(Map<String, Object?>.from(d)));
      }
    } else {
      for (final op in _decodeOps(row.opsJson)) {
        details.add(OperationDetail(op: '${op['op']}', description: '${op['op']}'));
      }
    }
    return ChangeDto(
      id: row.id,
      client: row.client,
      summary: row.summary,
      status: ChangeStatus.tryParse(row.status) ?? ChangeStatus.failed,
      tier: PolicyTier.tryParse(row.tier) ?? PolicyTier.renameKindCredits,
      createdAt: row.createdAt,
      decidedAt: row.decidedAt,
      appliedAt: row.appliedAt,
      undoneAt: row.undoneAt,
      ops: details,
      error: row.error,
    );
  }

  // --------------------------------------------------------------- running

  /// Runs [ops] in one transaction. Without [commit] it is a dry run: rolled
  /// back once every operation has been checked and described. With it,
  /// [commit] runs last, inside the same transaction -- the journal row --
  /// and everything is kept.
  Future<List<AppliedOp>> _run(
    List<Map<String, Object?>> ops, {
    bool internal = false,
    Future<void> Function(List<AppliedOp> applied)? commit,
  }) async {
    final context = EditContext(container);
    final applied = <AppliedOp>[];
    try {
      await _db.transaction(() async {
        for (var i = 0; i < ops.length; i++) {
          final raw = ops[i];
          final name = '${raw['op']}';
          final operation = registry[name];
          if (operation == null || (!internal && !registry.offers(operation))) {
            throw _Stop((index: i, op: name, message: 'There is no operation called "$name".'));
          }
          try {
            await context.settle();
            final args = Args({for (final e in raw.entries) if (e.key != 'op') e.key: e.value}, context.created);
            final prepared = await operation.prepare(context, args);
            final result = prepared.isNoop
                ? AppliedOp(
                    detail: OperationDetail(
                      op: name,
                      description: prepared.description,
                      target: prepared.target,
                      before: prepared.before,
                      noop: true,
                    ),
                  )
                : await context.settle().then((_) => prepared.apply(context));
            final created = result.detail.created;
            if (created != null) context.created[i] = created;
            // A dry run describes what *would* happen -- the proposal, the
            // preview -- in the operation's own words ("Delete the
            // playlist..."); what applying says ("Deleted...") is for a
            // change that happened.
            applied.add(commit != null
                ? result
                : AppliedOp(
                    detail: OperationDetail(
                      op: result.detail.op,
                      description: prepared.description,
                      target: result.detail.target ?? prepared.target,
                      created: result.detail.created,
                      noop: result.detail.noop,
                      before: result.detail.before,
                      after: result.detail.after,
                      picture: result.detail.picture,
                    ),
                    inverse: result.inverse,
                  ));
          } on DriftError {
            rethrow;
          } on OperationError catch (e) {
            throw _Stop((index: i, op: name, message: e.message));
          }
        }
        if (commit == null) throw const _Rollback();
        await commit(applied);
      });
    } on _Rollback {
      // The dry run's own way out: everything above was undone.
    } on _Stop catch (stop) {
      throw ChangeProblems([stop.problem]);
    }
    return applied;
  }

  static PolicyTier _strictest(Iterable<PolicyTier> tiers) =>
      tiers.reduce((a, b) => a.index >= b.index ? a : b);

  Future<ControlChange> _pending(int id) async {
    final row = await _journal.get(id);
    if (row == null || row.status != ChangeStatus.pending.name) {
      throw ChangeProblems([(index: 0, op: '', message: 'Change $id is not waiting for a decision.')]);
    }
    return row;
  }

  Future<ChangeDto> _announce(int id, {bool fromApp = false}) async {
    final dto = toDto((await _journal.get(id))!);
    if (!_events.isClosed) _events.add(ChangeEvent(dto, fromApp: fromApp));
    return dto;
  }

  static String _detailJson(List<OperationDetail> details) =>
      jsonEncode([for (final d in details) d.toJson()]);

  /// The undo of a whole change: each operation's inverse, last operation
  /// first, so later steps are taken back before the ones they built on.
  static String _inverseJson(List<AppliedOp> applied) => jsonEncode([
        for (final a in applied.reversed) ...a.inverse,
      ]);

  static List<Map<String, Object?>> _decodeOps(String json) {
    final decoded = jsonDecode(json);
    return [
      if (decoded is List)
        for (final op in decoded)
          if (op is Map) Map<String, Object?>.from(op),
    ];
  }
}

class _Rollback implements Exception {
  const _Rollback();
}

class _Stop implements Exception {
  const _Stop(this.problem);

  final OperationProblem problem;
}
