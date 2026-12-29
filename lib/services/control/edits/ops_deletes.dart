import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/repositories/snapshot_repository.dart';
import '../../../domain/text/normalize.dart';
import 'operation.dart';
import 'ops_playlists.dart' show readPlaylist;

// Deleting, and the one step every delete's (and merge's) undo goes through:
// putting back the rows captured just before.
//
// Deletes are in the merge/split/delete tier, so an app can only ever propose
// one; the person approves it in the app. Each is undone exactly: the deleted
// thing comes back under its old id, with everything that pointed at it.
//
// `playlist.delete` and `tag.delete` were undo-only steps before (taking back
// a playlist or tag an app made). They keep their names and their `_expect`
// checks, so undoing a change recorded back then still works.

final deleteOperations = <Operation>[
  const _DeletePlaylist(),
  const _DeleteTag(),
  const _DeleteFranchise(),
  const _CreateFranchise(),
  // Undo only.
  const _RestoreSnapshot(),
];

/// The undo step for a delete or a merge: put [snapshot] back, unless what it
/// would touch changed since [after] was taken (the `_expect` check).
Future<Map<String, Object?>> restoreStep(EditContext c, Snapshot snapshot) async => {
      'op': 'snapshot.restore',
      'snapshot': snapshot.toJson(),
      '_expect': {'state': await c.snapshots.probe(snapshot)},
    };

class _RestoreSnapshot extends Operation {
  const _RestoreSnapshot();

  @override
  bool get internal => true;
  @override
  String get name => 'snapshot.restore';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Put back what was there';
  @override
  String get description => 'Undoes a delete or a merge, exactly.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final raw = args.raw['snapshot'];
    if (raw is! Map) throw const OperationError('Nothing to put back.');
    final snapshot = Snapshot.fromJson(Map<String, Object?>.from(raw));
    final before = {'state': await context.snapshots.probe(snapshot)};
    checkDrift(args, before, 'What the change touched');
    final what = switch (snapshot.kind) {
      SnapshotKind.artists => 'artists',
      SnapshotKind.albums => 'albums',
      SnapshotKind.playlists => 'playlists',
      SnapshotKind.tags => 'tags',
      SnapshotKind.copyrights => 'franchises',
      SnapshotKind.parts => 'parts',
      SnapshotKind.versions => 'version groups',
      SnapshotKind.tracks => 'songs',
    };
    return Prepared(
      description: 'Put back ${counted(snapshot.ids.length, what.substring(0, what.length - 1))} as they were',
      target: null,
      before: before,
      run: (c) async {
        try {
          await c.snapshots.restore(snapshot);
        } on SnapshotConflict catch (e) {
          throw OperationError('It cannot be put back: ${e.message}');
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Put back ${snapshot.ids.length} $what as they were'),
        );
      },
    );
  }
}

class _DeletePlaylist extends Operation {
  const _DeletePlaylist();

  @override
  String get name => 'playlist.delete';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Delete a playlist';
  @override
  String get description =>
      'Deletes a playlist -- a folder with the playlists in it. Always kept for '
      'the user to approve, and undoable: it comes back exactly as it was.';
  @override
  Map<String, Object?> get properties => {'playlist': refProperty({RefKind.playlist}, 'The playlist')};
  @override
  List<String> get required => const ['playlist'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final playlist = await readPlaylist(context, ref);
    final entries = (await context.playlists.watchEntries(ref.id).first).length;
    // The shape an old undo of playlist.create expects, kept.
    final before = {'name': playlist.name, 'entries': entries};
    checkDrift(args, before, 'The playlist "${playlist.name}"');
    final snapshot = await context.snapshots.capture(SnapshotKind.playlists, [ref.id]);
    final inside = snapshot.ids.length - 1;
    final what = 'Delete the playlist "${playlist.name}"'
        '${inside > 0 ? ' and the ${counted(inside, 'playlist')} in it' : ''}'
        '${playlist.trackCount > 0 ? ' (${counted(playlist.trackCount, 'track')})' : ''}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        await c.playlists.delete(ref.id);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Delete', 'Deleted'), target: ref, before: before),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}

class _DeleteTag extends Operation {
  const _DeleteTag();

  @override
  String get name => 'tag.delete';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Delete a tag';
  @override
  String get description =>
      'Deletes a tag and takes it off everything it is on. Always kept for the '
      'user to approve, and undoable: it comes back on all of it.';
  @override
  Map<String, Object?> get properties => {'tag': refProperty({RefKind.tag}, 'The tag')};
  @override
  List<String> get required => const ['tag'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('tag', {RefKind.tag});
    final tagName = await nameOf(context, ref);
    final uses = await context.tags.attachmentCount(ref.id);
    // The shape an old undo of tag.create expects, kept.
    final before = {'uses': uses};
    checkDrift(args, before, 'The tag "$tagName"');
    final snapshot = await context.snapshots.capture(SnapshotKind.tags, [ref.id]);
    final what = 'Delete the tag "$tagName"${uses > 0 ? ' (on ${counted(uses, 'thing')})' : ''}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        await c.tags.deleteTag(ref.id);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Delete', 'Deleted'), target: ref, before: before),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}

/// How many artists, albums and songs are filed under a franchise, from a
/// capture of it.
int _filed(Snapshot s) => s.refs.values.fold(0, (sum, list) => sum + list.length);

class _DeleteFranchise extends Operation {
  const _DeleteFranchise();

  @override
  String get name => 'copyright.delete';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Delete a franchise';
  @override
  String get description =>
      'Deletes a franchise. Its characters, albums and songs stay in the '
      'library, no longer filed under it. Always kept for the user to approve, '
      'and undoable: it comes back with everything filed under it again.';
  @override
  Map<String, Object?> get properties => {'copyright': refProperty({RefKind.copyright}, 'The franchise')};
  @override
  List<String> get required => const ['copyright'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('copyright', {RefKind.copyright});
    final franchiseName = await nameOf(context, ref);
    final snapshot = await context.snapshots.capture(SnapshotKind.copyrights, [ref.id]);
    final filed = _filed(snapshot);
    final before = {'name': franchiseName, 'filed': filed};
    checkDrift(args, before, 'The franchise "$franchiseName"');
    final what = 'Delete the franchise "$franchiseName"'
        '${filed > 0 ? ' (${counted(filed, 'thing')} filed under it stay, unfiled)' : ''}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        await c.copyrights.delete(ref.id);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Delete', 'Deleted'), target: ref, before: before),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}

class _CreateFranchise extends Operation {
  const _CreateFranchise();

  @override
  String get name => 'copyright.create';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Create a franchise';
  @override
  String get description =>
      'Makes a franchise -- a game, an anime, a series -- that albums, songs '
      'and characters can be filed under. If one of that name exists, that one '
      'is used. Its ref is in the result as "created", or "\$N" later in the '
      'same change (e.g. album.setCopyright with copyright "\$0").';
  @override
  Map<String, Object?> get properties => {
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 300},
        'description': {'type': 'string', 'maxLength': 20000},
      };
  @override
  List<String> get required => const ['name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final franchiseName = args.text('name', max: 300);
    final description = args.optionalText('description', max: 20000)?.trim();
    final existing = [
      for (final f in await context.copyrights.find(franchiseName))
        if (normalizeKey(f.name) == normalizeKey(franchiseName)) f.id,
    ];
    final what = existing.isEmpty ? 'Create the franchise "$franchiseName"' : 'Use the existing franchise "$franchiseName"';
    return Prepared(
      description: what,
      target: existing.isEmpty ? null : Ref.copyright(existing.first),
      before: {'exists': existing.isNotEmpty},
      run: (c) async {
        final id = await c.copyrights.create(franchiseName) ??
            (throw OperationError('"$franchiseName" is not a name a franchise can have.'));
        final made = Ref.copyright(id);
        // create() hands back the existing franchise when the name is taken.
        if (existing.contains(id)) {
          return AppliedOp(detail: OperationDetail(op: name, description: what, target: made, created: made, noop: true));
        }
        if (description != null && description.isNotEmpty) {
          await c.copyrights.save(id, name: franchiseName, description: description);
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Created the franchise "$franchiseName"', target: made, created: made),
          inverse: [
            {'op': 'copyright.delete', 'copyright': '$made', '_expect': {'filed': 0}},
          ],
        );
      },
    );
  }
}
