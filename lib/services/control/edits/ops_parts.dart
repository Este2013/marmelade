import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/repositories/snapshot_repository.dart';
import '../../../domain/models/copyright_parts.dart';
import 'operation.dart';
import 'ops_deletes.dart' show restoreStep;

// A franchise's structure: its parts (games, seasons, acts, regions...) and
// the songs in each, in a role. What the copyright page's Chapters view shows.
//
// Arranging is filing, so it shares filing's tier; deleting a part is a
// delete, and waits for the person like every other. Each is undone exactly:
// a part's songs are put back row for row, a deleted part from a snapshot.

final partOperations = <Operation>[
  const _CreatePart(),
  const _UpdatePart(),
  const _DeletePart(),
  const _AddTracks(),
  const _RemoveTracks(),
  const _SetRole(),
  // Undo only.
  const _RestoreTracks(),
];

const _part = {RefKind.part};

/// The kinds the app draws with their own icon. Any other word works, as a
/// plain heading.
const knownPartKinds = [
  'game', 'dlc', 'season', 'movie', 'collection', 'act', 'chapter', 'campaign',
  'region', 'area', 'zone', 'realm', 'hub', 'floor', 'level', 'mode', 'volume',
];

final _date = RegExp(r'^\d{4}(-(0[1-9]|1[0-2])(-(0[1-9]|[12]\d|3[01]))?)?$');

Map<String, Object?> _word(String what, String examples) => {
      'type': 'string',
      'minLength': 1,
      'maxLength': 40,
      'description': '$what: an open word, lower case. $examples',
    };

final _kindProperty = _word('What kind of part it is',
    'Drawn with an icon: ${knownPartKinds.join(', ')}. Default "part".');
final _roleProperty = _word('What the songs are in it',
    'E.g. opening, ending, insert, theme, area, boss, final boss, battle, '
    'ambient, threat, menu, credits, character song, bonus, unused.');
final _dateProperty = {
  'type': ['string', 'null'],
  'pattern': r'^\d{4}(-\d{2}(-\d{2})?)?$',
  'description': 'When it came out, as precisely as known: "2013", "2013-04" '
      'or "2013-04-05". null clears it.',
};
final _heightProperty = {
  'type': ['number', 'null'],
  'description': "Where it sits on the franchise's Path view: higher numbers "
      'higher up. A climb counts up from its start (0, 1, 2...), a descent '
      'down (0, -1, -2...); a side branch takes a height between the stops '
      'it lies between (-1.5). Siblings at the same height are a fork: one '
      'or the other. The parts with a height and the same parent make one '
      'trail. null takes it off the Path.',
};
final _branchOfProperty = {
  'type': ['string', 'null'],
  'pattern': r'^(part:[0-9]+|\$[0-9]+)$',
  'description': 'For a side path: the stop it leaves the Path from (a '
      'secret floor off a chamber). Drawn beside the trail at its own '
      'height. null makes it a stop on the Path again.',
};

/// The part [args] names in `branchOf`, checked to be another part of
/// [copyrightId]; null when it says none.
Future<PartRow?> _branchOf(EditContext c, Args args, int copyrightId, {int? self}) async {
  final to = args.optionalRef('branchOf', _part);
  if (to == null) return null;
  if (to.id == self) throw const OperationError('A part cannot be a branch of itself.');
  final origin = await _read(c, to);
  if (origin.copyrightId != copyrightId) {
    throw OperationError('$to is a part of another franchise.');
  }
  return origin;
}

String _height(double h) => h == h.roundToDouble() ? '${h.round()}' : '$h';

Map<String, Object?> get _songsProperties => {
      'tracks': {
        'type': 'array',
        'items': refProperty({RefKind.track}, 'A song'),
        'description': "Songs to put in it, in order. Each must be one of the "
            "franchise's songs (filed under it, on an album filed under it, or "
            'sung by one of its characters).',
      },
      'albums': {
        'type': 'array',
        'items': refProperty({RefKind.album}, 'An album'),
        'description': "Albums whose songs (those that are the franchise's) to "
            'put in it, in disc and track order, after "tracks".',
      },
      'role': _roleProperty,
    };

String? _openWord(Args args, String name) {
  final value = args.optionalText(name, max: 40)?.trim().toLowerCase();
  if (value != null && value.isEmpty) {
    throw OperationError('$name cannot be empty.');
  }
  return value;
}

String? _releaseDate(Args args) {
  final value = args.optionalText('releaseDate', max: 10)?.trim();
  if (value == null || value.isEmpty) return null;
  if (!_date.hasMatch(value)) {
    throw OperationError('releaseDate must look like "2013", "2013-04" or '
        '"2013-04-05"; got "$value".');
  }
  return value;
}

/// The songs [args] names in `tracks` and `albums`, in that order, each
/// once -- checked to be [copyrightId]'s.
Future<List<int>> _songs(EditContext c, Args args, int copyrightId, String franchise) async {
  final out = <int>[];
  final seen = <int>{};
  if (args.raw['tracks'] != null) {
    final refs = args.refs('tracks', {RefKind.track});
    final ids = [for (final r in refs) r.id];
    final theirs = await c.parts.franchiseTracks(copyrightId, ids);
    final outside = [for (final r in refs) if (!theirs.contains(r.id)) '$r'];
    if (outside.isNotEmpty) {
      throw OperationError('${outside.join(', ')} ${outside.length == 1 ? 'is' : 'are'} '
          'not one of the songs of "$franchise". File ${outside.length == 1 ? 'it' : 'them'} '
          'under it first (track.setCopyright), or leave ${outside.length == 1 ? 'it' : 'them'} out.');
    }
    for (final id in ids) {
      if (seen.add(id)) out.add(id);
    }
  }
  if (args.raw['albums'] != null) {
    for (final album in args.refs('albums', {RefKind.album})) {
      await nameOf(c, album);
      final ids = await c.parts.albumTracks(copyrightId, album.id);
      if (ids.isEmpty) {
        throw OperationError('$album has no songs of "$franchise".');
      }
      for (final id in ids) {
        if (seen.add(id)) out.add(id);
      }
    }
  }
  return out;
}

/// A part's songs as rows, for an exact undo, and their fingerprint, for its
/// drift check.
Future<List<Map<String, Object?>>> _rows(EditContext c, int partId) async => [
      for (final m in await c.parts.membersOf(partId))
        {'track': m.trackId, 'role': m.role, 'order': m.sortOrder, 'note': m.note},
    ];

String _fingerprint(List<Map<String, Object?>> rows) => jsonEncode(rows);

Future<Map<String, Object?>> _restoreTracksStep(EditContext c, Ref part, List<Map<String, Object?>> rows) async => {
      'op': 'part.restoreTracks',
      'part': '$part',
      'rows': rows,
      '_expect': {'tracks': _fingerprint(await _rows(c, part.id))},
    };

Future<PartRow> _read(EditContext c, Ref ref) async =>
    await c.parts.part(ref.id) ?? (throw OperationError('There is no $ref.'));

class _CreatePart extends Operation {
  const _CreatePart();

  @override
  String get name => 'part.create';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Add a part to a franchise';
  @override
  String get description =>
      "Adds a part to a franchise's structure -- a game, a season, an act, a "
      'region, a floor -- at the top or inside another part, and optionally '
      'puts songs in it. Its ref is in the result as "created", or "\$N" later '
      'in the same change (e.g. as the parent of the next part). The '
      "franchise's page lists its songs under its parts (Chapters), and "
      'along its Path those with a height.';
  @override
  Map<String, Object?> get properties => {
        'copyright': refProperty({RefKind.copyright}, 'The franchise (or give parent)'),
        'parent': refProperty(_part, 'The part to put it inside; omit for the top'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 200},
        'kind': _kindProperty,
        'releaseDate': _dateProperty,
        'notes': {'type': 'string', 'maxLength': 20000},
        'height': _heightProperty,
        'branchOf': _branchOfProperty,
        'position': {
          'type': 'integer',
          'minimum': 0,
          'description': 'Where among its siblings, 0 first. Default: last.',
        },
        ..._songsProperties,
      };
  @override
  List<String> get required => const ['name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final partName = args.text('name', max: 200);
    final parentRef = args.optionalRef('parent', _part);
    final parent = parentRef == null ? null : await _read(context, parentRef);
    final copyrightRef = args.optionalRef('copyright', {RefKind.copyright});
    if (parent == null && copyrightRef == null) {
      throw const OperationError('Give the franchise (copyright) or the part to put it in (parent).');
    }
    final copyrightId = parent?.copyrightId ?? copyrightRef!.id;
    if (copyrightRef != null && parent != null && copyrightRef.id != parent.copyrightId) {
      throw OperationError('$parentRef is a part of copyright:${parent.copyrightId}, not $copyrightRef.');
    }
    final franchise = await nameOf(context, Ref.copyright(copyrightId));
    final kind = _openWord(args, 'kind') ?? 'part';
    final role = _openWord(args, 'role');
    final date = _releaseDate(args);
    final notes = args.optionalText('notes', max: 20000)?.trim();
    final position = args.optionalInt('position', min: 0);
    final height = args.optionalNumber('height');
    final branch = await _branchOf(context, args, copyrightId);
    final songs = await _songs(context, args, copyrightId, franchise);
    final where = parent == null ? '"$franchise"' : '"${parent.name}"';
    final what = 'Add the ${kind == 'part' ? 'part' : _lower(kind)} '
        '"$partName" to $where'
        '${songs.isEmpty ? '' : ', with ${counted(songs.length, 'song')}'}';
    return Prepared(
      description: what,
      target: Ref.copyright(copyrightId),
      before: null,
      run: (c) async {
        final id = await c.parts.create(
          copyrightId: copyrightId,
          name: partName,
          kind: kind,
          parentId: parent?.id,
          releaseDate: date,
          notes: notes == null || notes.isEmpty ? null : notes,
          position: position,
          height: height,
          branchOf: branch?.id,
        );
        if (songs.isNotEmpty) await c.parts.addTracks(id, songs, role: role);
        final made = Ref.part(id);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: what.replaceFirst('Add', 'Added'),
            target: Ref.copyright(copyrightId),
            created: made,
          ),
          inverse: [
            {
              'op': 'part.delete',
              'part': '$made',
              '_expect': {'name': partName, 'parts': 0, 'tracks': songs.length},
            },
          ],
        );
      },
    );
  }
}

class _UpdatePart extends Operation {
  const _UpdatePart();

  @override
  String get name => 'part.update';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Change a part';
  @override
  String get description =>
      'Renames a part, changes its kind, date, notes or place on the Path '
      '(height, branchOf), or moves it: inside '
      'another part ("parent"), to the top ("parent": null), or to another '
      'place among its siblings ("position"). Only what is given changes.';
  @override
  Map<String, Object?> get properties => {
        'part': refProperty(_part, 'The part'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 200},
        'kind': _kindProperty,
        'releaseDate': _dateProperty,
        'notes': {
          'type': ['string', 'null'],
          'maxLength': 20000,
          'description': 'Markdown. null or "" clears them.',
        },
        'parent': {
          'type': ['string', 'null'],
          'pattern': r'^(part:[0-9]+|\$[0-9]+)$',
          'description': 'The part to move it inside, or null for the top.',
        },
        'height': _heightProperty,
        'branchOf': _branchOfProperty,
        'position': {'type': 'integer', 'minimum': 0, 'description': 'Where among its siblings, 0 first.'},
      };
  @override
  List<String> get required => const ['part'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final siblings = [
      for (final p in await context.parts.watchParts(current.copyrightId).first)
        if (p.parentId == current.parentId) p.id,
    ];
    final before = {
      'name': current.name,
      'kind': current.kind,
      'releaseDate': current.releaseDate,
      'notes': current.notes,
      'parent': current.parentId == null ? null : '${Ref.part(current.parentId!)}',
      'position': siblings.indexOf(current.id),
      'height': current.height,
      'branchOf': current.branchOf == null ? null : '${Ref.part(current.branchOf!)}',
    };
    checkDrift(args, before, 'The part "${current.name}"');

    final newName = args.raw['name'] == null ? null : args.text('name', max: 200);
    final kind = _openWord(args, 'kind');
    final date = args.has('releaseDate') ? Value(_releaseDate(args)) : const Value<String?>.absent();
    final notes = args.has('notes')
        ? Value(args.optionalText('notes', max: 20000)?.trim().nullIfEmpty)
        : const Value<String?>.absent();
    Value<int?> parent = const Value.absent();
    if (args.has('parent')) {
      final to = args.optionalRef('parent', _part);
      if (to != null) {
        final target = await _read(context, to);
        if (target.copyrightId != current.copyrightId) {
          throw OperationError('$to is a part of another franchise.');
        }
        if ((await context.parts.subtree(ref.id)).contains(to.id)) {
          throw OperationError('"${current.name}" cannot go inside itself or a part inside it.');
        }
      }
      parent = Value(to?.id);
    }
    final position = args.optionalInt('position', min: 0);
    final height = args.has('height') ? Value(args.optionalNumber('height')) : const Value<double?>.absent();
    final Value<PartRow?> branch = args.has('branchOf')
        ? Value(await _branchOf(context, args, current.copyrightId, self: current.id))
        : const Value.absent();

    final changes = [
      if (newName != null && newName != current.name) 'rename it "$newName"',
      if (kind != null && kind != current.kind) 'make it a ${_lower(kind)}',
      if (date.present && date.value != current.releaseDate)
        date.value == null ? 'clear its date' : 'date it ${date.value}',
      if (notes.present && notes.value != current.notes) notes.value == null ? 'clear its notes' : 'change its notes',
      if (parent.present && parent.value != current.parentId)
        parent.value == null ? 'move it to the top' : 'move it into ${await nameOf(context, Ref.part(parent.value!))}',
      if (position != null && (!parent.present || parent.value == current.parentId) && position != before['position'])
        'move it to place ${position + 1}',
      if (height.present && height.value != current.height)
        height.value == null ? 'take it off the Path' : 'put it at height ${_height(height.value!)} on the Path',
      if (branch.present && branch.value?.id != current.branchOf)
        branch.value == null ? 'make it a stop on the Path' : 'make it a side branch off "${branch.value!.name}"',
    ];
    final what = 'Change the part "${current.name}": ${changes.join(', ')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: changes.isEmpty,
      run: (c) async {
        await c.parts.update(
          ref.id,
          name: newName,
          kind: kind,
          releaseDate: date,
          notes: notes,
          parentId: parent,
          position: position,
          height: height,
          branchOf: branch.present ? Value(branch.value?.id) : const Value.absent(),
        );
        await c.settle();
        final now = await _read(c, ref);
        final nowSiblings = [
          for (final p in await c.parts.watchParts(now.copyrightId).first)
            if (p.parentId == now.parentId) p.id,
        ];
        final after = {
          'name': now.name,
          'kind': now.kind,
          'releaseDate': now.releaseDate,
          'notes': now.notes,
          'parent': now.parentId == null ? null : '${Ref.part(now.parentId!)}',
          'position': nowSiblings.indexOf(now.id),
          'height': now.height,
          'branchOf': now.branchOf == null ? null : '${Ref.part(now.branchOf!)}',
        };
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Change', 'Changed'), target: ref, before: before, after: after),
          inverse: [
            {'op': name, 'part': '$ref', ...before, '_expect': after},
          ],
        );
      },
    );
  }
}

class _DeletePart extends Operation {
  const _DeletePart();

  @override
  String get name => 'part.delete';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Delete a part';
  @override
  String get description =>
      'Deletes a part of a franchise, with the parts inside it. Its songs stay '
      "in the library and in the franchise (listed under \"Not placed\" if in no "
      'other part). Always kept for the user to approve, and undoable exactly.';
  @override
  Map<String, Object?> get properties => {'part': refProperty(_part, 'The part')};
  @override
  List<String> get required => const ['part'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final size = await context.parts.sizeOf(ref.id);
    final before = {'name': current.name, 'parts': size.parts, 'tracks': size.tracks};
    checkDrift(args, before, 'The part "${current.name}"');
    final along = [
      if (size.parts > 0) '${counted(size.parts, 'part')} inside it',
      if (size.tracks > 0) 'the places of ${counted(size.tracks, 'song')} (the songs stay)',
    ];
    final what = 'Delete the part "${current.name}"${along.isEmpty ? '' : ', with ${along.join(' and ')}'}';
    final snapshot = await context.snapshots.capture(SnapshotKind.parts, [ref.id]);
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        await c.parts.delete(ref.id);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Delete', 'Deleted'), target: ref, before: before),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}

class _AddTracks extends Operation {
  const _AddTracks();

  @override
  String get name => 'part.addTracks';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Put songs in a part';
  @override
  String get description =>
      'Puts songs in a part, after the ones already there, in the order given; '
      'songs already in it keep their place. With "role", sets what they are '
      'there (all of them, including ones already in it). A song can be in '
      'several parts.';
  @override
  Map<String, Object?> get properties => {
        'part': refProperty(_part, 'The part'),
        ..._songsProperties,
      };
  @override
  List<String> get required => const ['part'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final franchise = await nameOf(context, Ref.copyright(current.copyrightId));
    final songs = await _songs(context, args, current.copyrightId, franchise);
    if (songs.isEmpty) throw const OperationError('Give tracks or albums to put in it.');
    final role = _openWord(args, 'role');
    final rows = await _rows(context, ref.id);
    final there = {for (final r in rows) r['track']: r['role']};
    final fresh = songs.where((id) => !there.containsKey(id)).length;
    final recast = role == null ? 0 : songs.where((id) => there.containsKey(id) && there[id] != role).length;
    final what = [
      if (fresh > 0) 'Put ${counted(fresh, 'song')} in "${current.name}"${role == null ? '' : ' as ${_lower(role)}'}',
      if (recast > 0) '${fresh > 0 ? 'and make' : 'Make'} ${counted(recast, 'song')} already there ${_lower(role!)}',
    ].join(' ');
    return Prepared(
      description: what.isEmpty ? 'Those songs are in "${current.name}" already' : what,
      target: ref,
      before: {'tracks': _fingerprint(rows)},
      noop: fresh == 0 && recast == 0,
      run: (c) async {
        await c.parts.addTracks(ref.id, songs, role: role);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Make', 'Made'), target: ref),
          inverse: [await _restoreTracksStep(c, ref, rows)],
        );
      },
    );
  }
}

class _RemoveTracks extends Operation {
  const _RemoveTracks();

  @override
  String get name => 'part.removeTracks';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Take songs out of a part';
  @override
  String get description =>
      'Takes songs out of a part. They stay in the library and the franchise.';
  @override
  Map<String, Object?> get properties => {
        'part': refProperty(_part, 'The part'),
        'tracks': {'type': 'array', 'items': refProperty({RefKind.track}, 'A song'), 'minItems': 1},
      };
  @override
  List<String> get required => const ['part', 'tracks'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final ids = {for (final t in args.refs('tracks', {RefKind.track})) t.id};
    final rows = await _rows(context, ref.id);
    final taken = rows.where((r) => ids.contains(r['track'])).length;
    final what = 'Take ${counted(taken, 'song')} out of "${current.name}"';
    return Prepared(
      description: taken == 0 ? 'None of those songs are in "${current.name}"' : what,
      target: ref,
      before: {'tracks': _fingerprint(rows)},
      noop: taken == 0,
      run: (c) async {
        await c.parts.removeTracks(ref.id, ids.toList());
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Take', 'Took'), target: ref),
          inverse: [await _restoreTracksStep(c, ref, rows)],
        );
      },
    );
  }
}

class _SetRole extends Operation {
  const _SetRole();

  @override
  String get name => 'part.setRole';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Say what songs are in a part';
  @override
  String get description =>
      'Sets what songs already in a part are there -- opening, boss, area -- '
      'or clears it with role null.';
  @override
  Map<String, Object?> get properties => {
        'part': refProperty(_part, 'The part'),
        'tracks': {'type': 'array', 'items': refProperty({RefKind.track}, 'A song in it'), 'minItems': 1},
        'role': {..._roleProperty, 'type': ['string', 'null']},
      };
  @override
  List<String> get required => const ['part', 'tracks', 'role'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final refs = args.refs('tracks', {RefKind.track});
    final role = _openWord(args, 'role');
    final rows = await _rows(context, ref.id);
    final there = {for (final r in rows) r['track']: r['role']};
    final missing = [for (final t in refs) if (!there.containsKey(t.id)) '$t'];
    if (missing.isNotEmpty) {
      throw OperationError('${missing.join(', ')} ${missing.length == 1 ? 'is' : 'are'} not in "${current.name}".');
    }
    final changed = refs.where((t) => there[t.id] != role).length;
    final what = role == null
        ? 'Clear what ${counted(changed, 'song')} ${changed == 1 ? 'is' : 'are'} in "${current.name}"'
        : 'Make ${counted(changed, 'song')} in "${current.name}" ${_lower(role)}';
    return Prepared(
      description: what,
      target: ref,
      before: {'tracks': _fingerprint(rows)},
      noop: changed == 0,
      run: (c) async {
        await c.parts.setRole(ref.id, [for (final t in refs) t.id], role);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref),
          inverse: [await _restoreTracksStep(c, ref, rows)],
        );
      },
    );
  }
}

/// Puts a part's songs back as they were, row for row.
class _RestoreTracks extends Operation {
  const _RestoreTracks();

  @override
  bool get internal => true;
  @override
  String get name => 'part.restoreTracks';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => "Put a part's songs back";
  @override
  String get description => 'Undoes a change to the songs in a part.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final raw = args.raw['rows'];
    if (raw is! List) throw const OperationError('Nothing to put back.');
    final rows = [for (final r in raw) Map<String, Object?>.from(r as Map)];
    final before = {'tracks': _fingerprint(await _rows(context, ref.id))};
    checkDrift(args, before, 'The songs in "${current.name}"');
    final what = 'Put the songs in "${current.name}" back as they were';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        await c.parts.replaceMembers(ref.id, [
          for (final r in rows)
            PartTrackRow(
              partId: ref.id,
              trackId: r['track'] as int,
              role: r['role'] as String?,
              sortOrder: r['order'] as int,
              note: r['note'] as String?,
            ),
        ]);
        await c.settle();
        return AppliedOp(detail: OperationDetail(op: name, description: what, target: ref));
      },
    );
  }
}

/// A kind or role inside a sentence: "the area", "the DLC".
String _lower(String word) {
  final label = partKindLabel(word);
  return label == label.toUpperCase() ? label : label[0].toLowerCase() + label.substring(1);
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}
