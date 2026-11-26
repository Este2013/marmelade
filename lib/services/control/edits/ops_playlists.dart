import 'package:marmelade_control/marmelade_control.dart';

import '../../../domain/models/library_views.dart' show PlaylistCard;
import 'operation.dart';

// Playlists: the person's own collections, so the `collections` tier.
//
// Only hand-made ("manual") playlists take tracks from an app. A smart
// playlist's tracks come from its query, and a folder holds playlists.

final playlistOperations = <Operation>[
  const _CreatePlaylist(),
  const _RenamePlaylist(),
  const _SetDescription(),
  const _AddItems(),
  const _RemoveTracks(),
  const _MoveTrack(),
  // Undo only.
  const _DeletePlaylist(),
  const _RemoveEntries(),
  const _RestoreEntries(),
  const _MoveEntry(),
];

Future<PlaylistCard> readPlaylist(EditContext c, Ref ref) async =>
    await c.playlists.watchPlaylist(ref.id).first ??
    (throw OperationError('There is no $ref.'));

Future<PlaylistCard> _manual(EditContext c, Ref ref) async {
  final playlist = await readPlaylist(c, ref);
  if (playlist.kind != 'manual') {
    throw OperationError(playlist.kind == 'folder'
        ? '"${playlist.name}" is a folder of playlists; it holds no tracks of its own.'
        : '"${playlist.name}" is a smart playlist: its tracks come from its query.');
  }
  return playlist;
}

Map<String, Object?> _playlistRef(String key) =>
    {key: refProperty({RefKind.playlist}, 'The playlist')};

abstract class _PlaylistOp extends Operation {
  const _PlaylistOp();
  @override
  PolicyTier get tier => PolicyTier.collections;
}

class _CreatePlaylist extends _PlaylistOp {
  const _CreatePlaylist();

  @override
  String get name => 'playlist.create';
  @override
  String get title => 'Create a playlist';
  @override
  String get description =>
      'Makes a new hand-made playlist, optionally inside a folder. Its ref is '
      'in the result as "created"; later operations of the same change can '
      'refer to it as "\$N", N being this operation\'s index.';
  @override
  Map<String, Object?> get properties => {
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 200},
        'description': {'type': 'string', 'maxLength': 2000},
        'parent': refProperty({RefKind.playlist}, 'A folder to put it in'),
      };
  @override
  List<String> get required => const ['name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final playlistName = args.text('name', max: 200);
    final description = args.optionalText('description');
    final parent = args.optionalRef('parent', {RefKind.playlist});
    String? parentName;
    if (parent != null) {
      final folder = await readPlaylist(context, parent);
      if (folder.kind != 'folder') {
        throw OperationError('"${folder.name}" is not a folder; playlists go inside folders.');
      }
      parentName = folder.name;
    }
    final where = parentName == null ? '' : ' in "$parentName"';
    return Prepared(
      description: 'Create the playlist "$playlistName"$where',
      target: null,
      before: null,
      run: (c) async {
        final id = await c.playlists.create(
          playlistName,
          parentId: parent?.id,
          description: description == null || description.trim().isEmpty ? null : description.trim(),
        );
        if (id == null) {
          throw const OperationError('The playlist could not be made there: folders nest at most eight deep.');
        }
        final made = Ref.playlist(id);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Created the playlist "$playlistName"$where',
            target: made,
            created: made,
            after: {'name': playlistName},
          ),
          inverse: [
            {
              'op': 'playlist.delete',
              'playlist': '$made',
              '_expect': {'name': playlistName, 'entries': 0},
            },
          ],
        );
      },
    );
  }
}

class _DeletePlaylist extends _PlaylistOp {
  const _DeletePlaylist();

  @override
  bool get internal => true;
  @override
  String get name => 'playlist.delete';
  @override
  String get title => 'Delete a playlist an app made';
  @override
  String get description => 'Undoes playlist.create.';
  @override
  Map<String, Object?> get properties => _playlistRef('playlist');

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final playlist = await readPlaylist(context, ref);
    final entries = (await context.playlists.watchEntries(ref.id).first).length;
    final before = {'name': playlist.name, 'entries': entries};
    checkDrift(args, before, 'The playlist "${playlist.name}"');
    return Prepared(
      description: 'Delete the playlist "${playlist.name}"',
      target: ref,
      before: before,
      run: (c) async {
        await c.playlists.delete(ref.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Deleted the playlist "${playlist.name}"', target: ref, before: before),
        );
      },
    );
  }
}

class _RenamePlaylist extends _PlaylistOp {
  const _RenamePlaylist();

  @override
  String get name => 'playlist.rename';
  @override
  String get title => 'Rename a playlist';
  @override
  String get description => 'Gives a playlist a new name.';
  @override
  Map<String, Object?> get properties => {
        ..._playlistRef('playlist'),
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
            {'op': name, 'playlist': '$ref', 'name': playlist.name, '_expect': {'name': newName}},
          ],
        );
      },
    );
  }
}

class _SetDescription extends _PlaylistOp {
  const _SetDescription();

  @override
  String get name => 'playlist.setDescription';
  @override
  String get title => 'Describe a playlist';
  @override
  String get description => 'Sets the text shown under a playlist\'s name. An empty description removes it.';
  @override
  Map<String, Object?> get properties => {
        ..._playlistRef('playlist'),
        'description': {'type': 'string', 'maxLength': 2000},
      };
  @override
  List<String> get required => const ['playlist', 'description'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final text = args.text('description', allowEmpty: true).trim();
    final wanted = text.isEmpty ? null : text;
    final playlist = await readPlaylist(context, ref);
    final before = {'description': playlist.description};
    checkDrift(args, before, 'The description of "${playlist.name}"');
    final what = wanted == null
        ? 'Remove the description of "${playlist.name}"'
        : 'Describe "${playlist.name}"';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: playlist.description == wanted,
      run: (c) async {
        await c.playlists.setDescription(ref.id, wanted);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: {'description': wanted}),
          inverse: [
            {'op': name, 'playlist': '$ref', 'description': playlist.description ?? '', '_expect': {'description': wanted}},
          ],
        );
      },
    );
  }
}

class _AddItems extends _PlaylistOp {
  const _AddItems();

  @override
  String get name => 'playlist.addItems';
  @override
  String get title => 'Add to a playlist';
  @override
  String get description =>
      'Adds tracks, and whole albums in their running order, to the end of a '
      'hand-made playlist, in the order given. A track already in it is added '
      'again: playlists may repeat.';
  @override
  Map<String, Object?> get properties => {
        ..._playlistRef('playlist'),
        'items': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 2000,
          'items': refProperty({RefKind.track, RefKind.album}, 'A track or an album'),
        },
      };
  @override
  List<String> get required => const ['playlist', 'items'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final items = args.refs('items', {RefKind.track, RefKind.album});
    if (items.length > 2000) throw const OperationError('At most 2000 items at once.');
    final playlist = await _manual(context, ref);
    for (final item in items) {
      await nameOf(context, item);
    }
    final tracks = items.where((i) => i.kind == RefKind.track).length;
    final albums = items.length - tracks;
    final what = [
      if (albums > 0) counted(albums, 'album'),
      if (tracks > 0) counted(tracks, 'track'),
    ].join(' and ');
    return Prepared(
      description: 'Add $what to "${playlist.name}"',
      target: ref,
      before: null,
      run: (c) async {
        final before = {for (final e in await c.playlists.watchEntries(ref.id).first) e.itemId};
        // Consecutive tracks go in one call; an album is added whole.
        final run = <int>[];
        Future<void> flush() async {
          if (run.isEmpty) return;
          await c.playlists.addTracks(ref.id, [...run]);
          run.clear();
        }

        for (final item in items) {
          if (item.kind == RefKind.track) {
            run.add(item.id);
          } else {
            await flush();
            await c.playlists.addAlbum(ref.id, item.id);
          }
        }
        await flush();
        await c.settle();
        final added = [
          for (final e in await c.playlists.watchEntries(ref.id).first)
            if (!before.contains(e.itemId)) e.itemId,
        ];
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Added ${counted(added.length, 'track')} to "${playlist.name}"',
            target: ref,
            after: {'added': added.length},
          ),
          inverse: [
            {'op': 'playlist.removeEntries', 'playlist': '$ref', 'entries': added, '_expect': {'present': true}},
          ],
        );
      },
    );
  }
}

class _RemoveEntries extends _PlaylistOp {
  const _RemoveEntries();

  @override
  bool get internal => true;
  @override
  String get name => 'playlist.removeEntries';
  @override
  String get title => 'Remove rows an app added';
  @override
  String get description => 'Undoes playlist.addItems.';
  @override
  Map<String, Object?> get properties => {
        ..._playlistRef('playlist'),
        'entries': {'type': 'array', 'items': {'type': 'integer'}},
      };

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final playlist = await readPlaylist(context, ref);
    final wanted = [for (final e in (args.raw['entries'] as List? ?? const [])) e as int];
    final present = {for (final e in await context.playlists.watchEntries(ref.id).first) e.itemId};
    final before = {'present': wanted.every(present.contains)};
    checkDrift(args, before, 'The tracks added to "${playlist.name}"');
    return Prepared(
      description: 'Remove ${counted(wanted.length, 'track')} from "${playlist.name}"',
      target: ref,
      before: before,
      noop: wanted.isEmpty,
      run: (c) async {
        for (final id in wanted) {
          if (present.contains(id)) await c.playlists.removeEntry(id);
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Removed ${counted(wanted.length, 'track')} from "${playlist.name}"', target: ref),
        );
      },
    );
  }
}

class _RemoveTracks extends _PlaylistOp {
  const _RemoveTracks();

  @override
  String get name => 'playlist.removeTracks';
  @override
  String get title => 'Remove tracks from a playlist';
  @override
  String get description =>
      'Takes tracks out of a hand-made playlist -- every time each appears.';
  @override
  Map<String, Object?> get properties => {
        ..._playlistRef('playlist'),
        'tracks': {
          'type': 'array',
          'minItems': 1,
          'items': refProperty({RefKind.track}, 'A track'),
        },
      };
  @override
  List<String> get required => const ['playlist', 'tracks'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final tracks = {for (final t in args.refs('tracks', {RefKind.track})) t.id};
    final playlist = await _manual(context, ref);
    final entries = await context.playlists.watchEntries(ref.id).first;
    final removing = [
      for (var i = 0; i < entries.length; i++)
        if (tracks.contains(entries[i].trackId)) (index: i, entry: entries[i]),
    ];
    if (removing.isEmpty) {
      throw OperationError('None of those tracks are in "${playlist.name}".');
    }
    final remaining = entries.length - removing.length;
    return Prepared(
      description: 'Remove ${counted(removing.length, 'track')} from "${playlist.name}"',
      target: ref,
      before: {'entries': entries.length},
      run: (c) async {
        for (final r in removing) {
          await c.playlists.removeEntry(r.entry.itemId);
        }
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Removed ${counted(removing.length, 'track')} from "${playlist.name}"',
            target: ref,
            before: {'entries': entries.length},
            after: {'entries': remaining},
          ),
          inverse: [
            {
              'op': 'playlist.restoreEntries',
              'playlist': '$ref',
              'entries': [
                for (final r in removing) {'track': r.entry.trackId, 'index': r.index},
              ],
              '_expect': {'entries': remaining},
            },
          ],
        );
      },
    );
  }
}

class _RestoreEntries extends _PlaylistOp {
  const _RestoreEntries();

  @override
  bool get internal => true;
  @override
  String get name => 'playlist.restoreEntries';
  @override
  String get title => 'Put removed tracks back';
  @override
  String get description => 'Undoes playlist.removeTracks, at the places they were.';
  @override
  Map<String, Object?> get properties => _playlistRef('playlist');

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final playlist = await readPlaylist(context, ref);
    final wanted = [
      for (final e in (args.raw['entries'] as List? ?? const []))
        (track: (e as Map)['track'] as int, index: e['index'] as int),
    ]..sort((a, b) => a.index.compareTo(b.index));
    final current = await context.playlists.watchEntries(ref.id).first;
    final before = {'entries': current.length};
    checkDrift(args, before, 'The tracks of "${playlist.name}"');
    return Prepared(
      description: 'Put ${counted(wanted.length, 'track')} back in "${playlist.name}"',
      target: ref,
      before: before,
      run: (c) async {
        // In order of where they were, so each lands at its old place.
        for (final w in wanted) {
          await c.settle();
          final known = {for (final e in await c.playlists.watchEntries(ref.id).first) e.itemId};
          await c.playlists.addTracks(ref.id, [w.track]);
          await c.settle();
          final added = (await c.playlists.watchEntries(ref.id).first)
              .firstWhere((e) => !known.contains(e.itemId));
          await c.playlists.moveEntry(ref.id, added.itemId, w.index);
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Put ${counted(wanted.length, 'track')} back in "${playlist.name}"', target: ref),
        );
      },
    );
  }
}

class _MoveTrack extends _PlaylistOp {
  const _MoveTrack();

  @override
  String get name => 'playlist.moveTrack';
  @override
  String get title => 'Move a track within a playlist';
  @override
  String get description =>
      'Moves a track of a hand-made playlist to another place, counted from 0. '
      'A track that appears more than once moves its first appearance.';
  @override
  Map<String, Object?> get properties => {
        ..._playlistRef('playlist'),
        'track': refProperty({RefKind.track}, 'The track'),
        'to': {'type': 'integer', 'minimum': 0},
      };
  @override
  List<String> get required => const ['playlist', 'track', 'to'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final track = args.ref('track', {RefKind.track});
    final playlist = await _manual(context, ref);
    final entries = await context.playlists.watchEntries(ref.id).first;
    final to = args.integer('to', min: 0, max: entries.isEmpty ? 0 : entries.length - 1);
    final from = entries.indexWhere((e) => e.trackId == track.id);
    if (from < 0) throw OperationError('That track is not in "${playlist.name}".');
    final title = await nameOf(context, track);
    final item = entries[from].itemId;
    return Prepared(
      description: 'Move "$title" from place ${from + 1} to place ${to + 1} in "${playlist.name}"',
      target: ref,
      before: {'index': from},
      noop: from == to,
      run: (c) async {
        await c.playlists.moveEntry(ref.id, item, to);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Moved "$title" from place ${from + 1} to place ${to + 1} in "${playlist.name}"',
            target: ref,
            before: {'index': from},
            after: {'index': to},
          ),
          inverse: [
            {'op': 'playlist.moveEntry', 'playlist': '$ref', 'entry': item, 'to': from, '_expect': {'index': to}},
          ],
        );
      },
    );
  }
}

class _MoveEntry extends _PlaylistOp {
  const _MoveEntry();

  @override
  bool get internal => true;
  @override
  String get name => 'playlist.moveEntry';
  @override
  String get title => 'Move a row back';
  @override
  String get description => 'Undoes playlist.moveTrack.';
  @override
  Map<String, Object?> get properties => _playlistRef('playlist');

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('playlist', {RefKind.playlist});
    final playlist = await readPlaylist(context, ref);
    final item = args.integer('entry');
    final to = args.integer('to', min: 0);
    final entries = await context.playlists.watchEntries(ref.id).first;
    final index = entries.indexWhere((e) => e.itemId == item);
    final before = {'index': index};
    checkDrift(args, before, 'The order of "${playlist.name}"');
    if (index < 0) throw OperationError('That row is no longer in "${playlist.name}".');
    return Prepared(
      description: 'Move a track back to place ${to + 1} in "${playlist.name}"',
      target: ref,
      before: before,
      noop: index == to,
      run: (c) async {
        await c.playlists.moveEntry(ref.id, item, to.clamp(0, entries.length - 1));
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Moved a track back to place ${to + 1} in "${playlist.name}"', target: ref),
        );
      },
    );
  }
}
