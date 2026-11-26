import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/repositories/snapshot_repository.dart';
import 'operation.dart';
import 'ops_deletes.dart' show restoreStep;

// Merges: the duplicates of an artist or an album folded into one. In the
// merge/split/delete tier -- always a proposal the person approves -- and
// undone exactly: the rows around every artist (or album) involved are
// captured before, and put back, ids and all, on undo.

final mergeOperations = <Operation>[
  const _MergeArtists(),
  const _MergeAlbums(),
];

/// "37 credits, 2 other names, 1 link": what a merge would move, counted
/// from the capture taken before it.
String _moving(Snapshot s, Set<int> merged, List<(String table, String column, String noun)> parts) {
  final counts = [
    for (final (table, column, noun) in parts)
      if ((s.rows[table] ?? const []).where((r) => merged.contains(r[column])).length case final n when n > 0)
        counted(n, noun),
  ];
  return counts.isEmpty ? 'nothing else' : counts.join(', ');
}

class _MergeArtists extends Operation {
  const _MergeArtists();

  @override
  String get name => 'artist.merge';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Merge duplicate artists';
  @override
  String get description =>
      'Folds duplicates of an artist into one: their credits, albums, other '
      'names, links, tags, groups and voices move to "keep", their names are '
      'kept as other names, and the duplicates are removed. Always kept for the '
      'user to approve, and undoable exactly.';
  @override
  Map<String, Object?> get properties => {
        'keep': refProperty({RefKind.artist}, 'The artist to keep'),
        'merge': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 20,
          'items': refProperty({RefKind.artist}, 'A duplicate to fold into it'),
        },
      };
  @override
  List<String> get required => const ['keep', 'merge'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final keep = args.ref('keep', {RefKind.artist});
    final merge = args.refs('merge', {RefKind.artist}).toSet().toList();
    if (merge.contains(keep)) throw const OperationError('An artist cannot be merged into itself.');
    final keepName = await nameOf(context, keep);
    final names = [for (final m in merge) await nameOf(context, m)];
    final snapshot = await context.snapshots.capture(SnapshotKind.artists, [keep.id, for (final m in merge) m.id]);
    final merged = {for (final m in merge) m.id};
    final moving = _moving(snapshot, merged, const [
      ('track_credits', 'artist_id', 'credit'),
      ('album_credits', 'artist_id', 'album credit'),
      ('artist_aliases', 'artist_id', 'other name'),
      ('artist_links', 'artist_id', 'link'),
      ('artist_tags', 'artist_id', 'tag'),
    ]);
    final albums = (snapshot.refs['albums.album_artist_id'] ?? const []).where((p) => merged.contains(p[1])).length;
    final what = 'Merge ${names.map((n) => '"$n"').join(', ')} into "$keepName": '
        '$moving${albums > 0 ? ', ${counted(albums, 'album')}' : ''} move to "$keepName"';
    return Prepared(
      description: what,
      target: keep,
      before: null,
      run: (c) async {
        await c.edits.mergeArtists(keep.id, [for (final m in merge) m.id]);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Merge', 'Merged'), target: keep),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}

class _MergeAlbums extends Operation {
  const _MergeAlbums();

  @override
  String get name => 'album.merge';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Merge duplicate albums';
  @override
  String get description =>
      'Folds duplicates of an album into one: their tracks move to "keep", '
      'their titles are kept as other names, and what "keep" lacks (picture, '
      'year, album artist...) is filled in from them. Always kept for the user '
      'to approve, and undoable exactly.';
  @override
  Map<String, Object?> get properties => {
        'keep': refProperty({RefKind.album}, 'The album to keep'),
        'merge': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 20,
          'items': refProperty({RefKind.album}, 'A duplicate to fold into it'),
        },
      };
  @override
  List<String> get required => const ['keep', 'merge'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final keep = args.ref('keep', {RefKind.album});
    final merge = args.refs('merge', {RefKind.album}).toSet().toList();
    if (merge.contains(keep)) throw const OperationError('An album cannot be merged into itself.');
    final keepTitle = await nameOf(context, keep);
    final titles = [for (final m in merge) await nameOf(context, m)];
    final snapshot = await context.snapshots.capture(SnapshotKind.albums, [keep.id, for (final m in merge) m.id]);
    final merged = {for (final m in merge) m.id};
    final tracks = (snapshot.refs['tracks.album_id'] ?? const []).where((p) => merged.contains(p[1])).length;
    final what = 'Merge ${titles.map((t) => '"$t"').join(', ')} into the album "$keepTitle": '
        '${counted(tracks, 'track')} move to it';
    return Prepared(
      description: what,
      target: keep,
      before: null,
      run: (c) async {
        for (final m in merge) {
          await c.edits.mergeAlbums(fromId: m.id, intoId: keep.id);
          await c.settle();
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Merge', 'Merged'), target: keep),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}
