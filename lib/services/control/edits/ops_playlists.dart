import 'package:marmelade_control/marmelade_control.dart';

import '../../../domain/models/library_views.dart' show PlaylistCard;
import 'operation.dart';

// Playlists: the person's own collections, so the `collections` tier.

final playlistOperations = <Operation>[
  const _RenamePlaylist(),
];

Future<PlaylistCard> readPlaylist(EditContext c, Ref ref) async =>
    await c.playlists.watchPlaylist(ref.id).first ??
    (throw OperationError('There is no $ref.'));

class _RenamePlaylist extends Operation {
  const _RenamePlaylist();

  @override
  String get name => 'playlist.rename';
  @override
  PolicyTier get tier => PolicyTier.collections;
  @override
  String get title => 'Rename a playlist';
  @override
  String get description => 'Gives a playlist a new name.';
  @override
  Map<String, Object?> get properties => {
        'playlist': refProperty({RefKind.playlist}, 'The playlist'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 200},
      };
  @override
  List<String> get required => const ['playlist', 'name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final newName = args.text('name', max: 200);
    final playlist = await readPlaylist(context, ref);
    final before = {'name': playlist.name};
    checkDrift(args, before, 'The playlist\'s name');
    return Prepared(
      description: 'Rename the playlist "${playlist.name}" to "$newName"',
      target: ref,
      before: before,
      noop: playlist.name == newName,
      run: (c) async {
        await c.playlists.rename(ref.id, newName);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Renamed the playlist "${playlist.name}" to "$newName"',
            target: ref,
            before: before,
            after: {'name': newName},
          ),
          inverse: [
            {
              'op': name,
              'playlist': '$ref',
              'name': playlist.name,
              '_expect': {'name': newName},
            },
          ],
        );
      },
    );
  }
}
