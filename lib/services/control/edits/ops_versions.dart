import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/repositories/snapshot_repository.dart';
import '../../../domain/models/versions.dart';
import 'operation.dart';
import 'ops_deletes.dart' show restoreStep;

// Version groups: songs that are versions of one another -- an original, its
// instrumental, its remixes, the same recording on another album. Anywhere in
// the library: nothing here is tied to a franchise or an album.
//
// Grouping is filing, so it shares filing's tier; deleting a group waits for
// the person like every other delete. Each is undone exactly.

final versionOperations = <Operation>[
  const _CreateGroup(),
  const _UpdateGroup(),
  const _DeleteGroup(),
  const _AddTracks(),
  const _RemoveTracks(),
  const _SetVariant(),
  // Undo only.
  const _RestoreTracks(),
];

const _group = {RefKind.versions};

final _variantProperty = {
  'type': ['string', 'null'],
  'minLength': 1,
  'maxLength': 80,
  'description': 'Which version it is, as a short label: "Instrumental", '
      '"Music Box", "Kubbi Remix", "Live", "Shopkeeper". null (or left out) '
      'for the original; a group can have more than one original when the '
      'same recording came out twice.',
};

Map<String, Object?> get _tracksProperty => {
      'type': 'array',
      'minItems': 1,
      'items': {
        'anyOf': [
          refProperty({RefKind.track}, 'A song'),
          {
            'type': 'object',
            'properties': {
              'track': refProperty({RefKind.track}, 'A song'),
              'variant': _variantProperty,
            },
            'required': ['track'],
            'additionalProperties': false,
          },
        ],
      },
      'description': 'Songs, in order: a ref, or {track, variant} to say which '
          'version it is.',
    };

final _kindProperty = {
  'type': 'string',
  'minLength': 1,
  'maxLength': 40,
  'description': '"versions" (default): a song\'s versions, shown together on '
      'its page and in a franchise\'s Versions view; a song is in at most one '
      'such group. "thread": a looser family heard through a soundtrack (a '
      'leitmotif), in order; a song can be in several.',
};

/// One song named in `tracks`: its id, and its version when one was said
/// (null for the original; absent when the item was a bare ref).
typedef _Song = ({int id, Value<String?> variant});

Future<List<_Song>> _songs(EditContext c, Args args) async {
  final raw = args.raw['tracks'];
  if (raw is! List || raw.isEmpty) throw const OperationError('Give the songs, in "tracks".');
  final out = <_Song>[];
  final seen = <int>{};
  for (final item in raw) {
    final Ref? ref;
    var variant = const Value<String?>.absent();
    if (item is Map) {
      ref = Ref.tryParse(item['track']);
      if (item.containsKey('variant')) {
        final v = item['variant'];
        if (v != null && v is! String) throw const OperationError('A variant is text, or null for the original.');
        final text = (v as String?)?.trim();
        if (text != null && text.isEmpty) throw const OperationError('A variant cannot be empty: null is the original.');
        if (text != null && text.length > 80) throw const OperationError('A variant is at most 80 characters.');
        variant = Value(text);
      }
    } else {
      ref = Ref.tryParse(item);
    }
    if (ref == null || ref.kind != RefKind.track) {
      throw OperationError('Each of "tracks" is a track ref, or {track, variant}; got ${jsonEncode(item)}.');
    }
    if (seen.add(ref.id)) out.add((id: ref.id, variant: variant));
  }
  final found = {for (final t in await c.library.tracksByIds([for (final s in out) s.id])) t.id};
  final missing = [for (final s in out) if (!found.contains(s.id)) 'track:${s.id}'];
  if (missing.isNotEmpty) throw OperationError('There is no ${missing.join(', ')}.');
  return out;
}

/// Refuses songs that are versions of another song already: a song is a
/// version of one song.
Future<void> _oneSongEach(EditContext c, String kind, Iterable<int> ids, {int? group}) async {
  if (kind != versionsKind) return;
  final elsewhere = await c.versions.groupsOf(ids, except: group);
  if (elsewhere.isEmpty) return;
  final said = [
    for (final MapEntry(key: track, value: g) in elsewhere.entries) 'track:$track is in versions:${g.id} ("${g.name}")',
  ];
  throw OperationError('${said.join('; ')} already, and a song is a version of one song. '
      'Add the others to that group instead, or take ${elsewhere.length == 1 ? 'it' : 'them'} '
      'out of it first (versions.removeTracks).');
}

Future<List<Map<String, Object?>>> _rows(EditContext c, int groupId) async => [
      for (final m in await c.versions.membersOf(groupId))
        {'track': m.trackId, 'variant': m.variant, 'order': m.sortOrder, 'note': m.note},
    ];

String _fingerprint(List<Map<String, Object?>> rows) => jsonEncode(rows);

Future<Map<String, Object?>> _restoreTracksStep(EditContext c, Ref group, List<Map<String, Object?>> rows) async => {
      'op': 'versions.restoreTracks',
      'versions': '$group',
      'rows': rows,
      '_expect': {'tracks': _fingerprint(await _rows(c, group.id))},
    };

Future<VersionGroupRow> _read(EditContext c, Ref ref) async =>
    await c.versions.group(ref.id) ?? (throw OperationError('There is no $ref.'));

String? _kind(Args args) {
  final value = args.optionalText('kind', max: 40)?.trim().toLowerCase();
  if (value != null && value.isEmpty) throw const OperationError('kind cannot be empty.');
  return value;
}

/// "the original and 2 versions", "3 versions".
String _songsSaid(List<String?> variants) {
  final originals = variants.where((v) => v == null).length;
  final others = variants.length - originals;
  return [
    if (originals == 1) 'the original',
    if (originals > 1) counted(originals, 'original'),
    if (others > 0) counted(others, 'version'),
  ].join(' and ');
}

class _CreateGroup extends Operation {
  const _CreateGroup();

  @override
  String get name => 'versions.create';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Group songs as versions of one another';
  @override
  String get description =>
      'Makes a version group: songs that are versions of one song -- the '
      'original, its instrumental, remixes, a music-box or live version, the '
      'same recording on another album. They can be from any album or artist. '
      'Each song can say which version it is ("variant"; none for the '
      'original). Its ref is in the result as "created". The app shows a '
      "song's other versions on its page, and a franchise's songs side by side "
      'in its Versions view. versions/suggestions proposes groups from titles.';
  @override
  Map<String, Object?> get properties => {
        'tracks': _tracksProperty,
        'name': {
          'type': 'string',
          'minLength': 1,
          'maxLength': 200,
          'description': "The song's name without a version in it. Default: "
              "read off the original's title (or the first song's).",
        },
        'kind': _kindProperty,
        'notes': {'type': 'string', 'maxLength': 20000},
      };
  @override
  List<String> get required => const ['tracks'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final songs = await _songs(context, args);
    final kind = _kind(args) ?? versionsKind;
    await _oneSongEach(context, kind, [for (final s in songs) s.id]);
    final variants = [for (final s in songs) s.variant.present ? s.variant.value : null];
    var groupName = args.raw['name'] == null ? null : args.text('name', max: 200).trim();
    if (groupName == null || groupName.isEmpty) {
      final titles = {for (final t in await context.library.tracksByIds([for (final s in songs) s.id])) t.id: t.title};
      final original = songs.where((s) => !s.variant.present || s.variant.value == null).firstOrNull ?? songs.first;
      groupName = parseVersionTitle(titles[original.id]!).base;
      if (groupName.isEmpty) groupName = titles[original.id]!;
    }
    final notes = args.optionalText('notes', max: 20000)?.trim();
    final what = '${kind == versionsKind ? 'Group' : 'Make a ${kind.toLowerCase()} of'} '
        '${counted(songs.length, 'song')} as "$groupName"'
        '${kind == versionsKind ? ': ${_songsSaid(variants)}' : ''}';
    final name0 = groupName;
    return Prepared(
      description: what,
      target: null,
      before: null,
      run: (c) async {
        final id = await c.versions.create(
          name: name0,
          kind: kind,
          notes: notes == null || notes.isEmpty ? null : notes,
        );
        await c.versions.addTracks(id, [for (final (i, s) in songs.indexed) (s.id, variants[i])]);
        final made = Ref.versions(id);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: what.replaceFirst(RegExp('^Group'), 'Grouped').replaceFirst('Make a', 'Made a'),
            target: made,
            created: made,
          ),
          inverse: [
            {
              'op': 'versions.delete',
              'versions': '$made',
              '_expect': {'name': name0, 'tracks': songs.length},
            },
          ],
        );
      },
    );
  }
}

class _UpdateGroup extends Operation {
  const _UpdateGroup();

  @override
  String get name => 'versions.update';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Change a version group';
  @override
  String get description => "Renames a version group, or changes its kind or notes. Only what is given changes.";
  @override
  Map<String, Object?> get properties => {
        'versions': refProperty(_group, 'The group'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 200},
        'kind': _kindProperty,
        'notes': {
          'type': ['string', 'null'],
          'maxLength': 20000,
          'description': 'Markdown. null or "" clears them.',
        },
      };
  @override
  List<String> get required => const ['versions'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('versions', _group);
    final current = await _read(context, ref);
    final before = {'name': current.name, 'kind': current.kind, 'notes': current.notes};
    checkDrift(args, before, 'The group "${current.name}"');
    final newName = args.raw['name'] == null ? null : args.text('name', max: 200).trim();
    final kind = _kind(args);
    final notes = args.has('notes') ? Value(args.optionalText('notes', max: 20000)?.trim()) : const Value<String?>.absent();
    final clearedNotes = notes.present && (notes.value?.isEmpty ?? true) ? const Value<String?>(null) : notes;
    if (kind != null && kind != current.kind) {
      await _oneSongEach(context, kind, [for (final m in await context.versions.membersOf(ref.id)) m.trackId], group: ref.id);
    }
    final changes = [
      if (newName != null && newName.isNotEmpty && newName != current.name) 'rename it "$newName"',
      if (kind != null && kind != current.kind) 'make it a ${kind == versionsKind ? 'group of versions' : kind}',
      if (clearedNotes.present && clearedNotes.value != current.notes)
        clearedNotes.value == null ? 'clear its notes' : 'change its notes',
    ];
    final what = 'Change the group "${current.name}": ${changes.join(', ')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: changes.isEmpty,
      run: (c) async {
        await c.versions.update(
          ref.id,
          name: newName == null || newName.isEmpty ? null : newName,
          kind: kind,
          notes: clearedNotes,
        );
        await c.settle();
        final now = await _read(c, ref);
        final after = {'name': now.name, 'kind': now.kind, 'notes': now.notes};
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Change', 'Changed'), target: ref, before: before, after: after),
          inverse: [
            {'op': name, 'versions': '$ref', ...before, '_expect': after},
          ],
        );
      },
    );
  }
}

class _DeleteGroup extends Operation {
  const _DeleteGroup();

  @override
  String get name => 'versions.delete';
  @override
  PolicyTier get tier => PolicyTier.mergeSplitDelete;
  @override
  String get title => 'Ungroup versions';
  @override
  String get description =>
      'Deletes a version group. Its songs stay in the library, no longer '
      'listed as versions of one another. Always kept for the user to approve, '
      'and undoable exactly.';
  @override
  Map<String, Object?> get properties => {'versions': refProperty(_group, 'The group')};
  @override
  List<String> get required => const ['versions'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('versions', _group);
    final current = await _read(context, ref);
    final count = (await context.versions.membersOf(ref.id)).length;
    final before = {'name': current.name, 'tracks': count};
    checkDrift(args, before, 'The group "${current.name}"');
    final what = 'Ungroup "${current.name}" (${counted(count, 'song')}; the songs stay)';
    final snapshot = await context.snapshots.capture(SnapshotKind.versions, [ref.id]);
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        await c.versions.delete(ref.id);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Ungroup', 'Ungrouped'), target: ref, before: before),
          inverse: [await restoreStep(c, snapshot)],
        );
      },
    );
  }
}

class _AddTracks extends Operation {
  const _AddTracks();

  @override
  String get name => 'versions.addTracks';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Add songs to a version group';
  @override
  String get description =>
      'Adds songs to a version group, after the ones there, in the order given. '
      'A song already in it keeps its place, and takes the variant given with '
      'it ({track, variant}); a bare ref leaves its variant alone.';
  @override
  Map<String, Object?> get properties => {
        'versions': refProperty(_group, 'The group'),
        'tracks': _tracksProperty,
      };
  @override
  List<String> get required => const ['versions', 'tracks'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('versions', _group);
    final current = await _read(context, ref);
    final songs = await _songs(context, args);
    final rows = await _rows(context, ref.id);
    final there = {for (final r in rows) r['track'] as int: r['variant'] as String?};
    final fresh = [for (final s in songs) if (!there.containsKey(s.id)) s];
    final relabel = [
      for (final s in songs)
        if (there.containsKey(s.id) && s.variant.present && s.variant.value != there[s.id]) s,
    ];
    await _oneSongEach(context, current.kind, [for (final s in fresh) s.id], group: ref.id);
    final what = [
      if (fresh.isNotEmpty)
        'Add ${counted(fresh.length, 'song')} to "${current.name}"'
            '${current.kind == versionsKind ? ' (${_songsSaid([for (final s in fresh) s.variant.present ? s.variant.value : null])})' : ''}',
      if (relabel.isNotEmpty) '${fresh.isEmpty ? 'Relabel' : 'and relabel'} ${counted(relabel.length, 'song')} there',
    ].join(' ');
    return Prepared(
      description: what.isEmpty ? 'Those songs are in "${current.name}" already' : what,
      target: ref,
      before: {'tracks': _fingerprint(rows)},
      noop: fresh.isEmpty && relabel.isEmpty,
      run: (c) async {
        await c.versions.addTracks(ref.id, [for (final s in fresh) (s.id, s.variant.present ? s.variant.value : null)], relabel: false);
        for (final s in relabel) {
          await c.versions.setVariant(ref.id, [s.id], s.variant.value);
        }
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Add', 'Added').replaceFirst('Relabel', 'Relabelled').replaceFirst('and relabel ', 'and relabelled '), target: ref),
          inverse: [await _restoreTracksStep(c, ref, rows)],
        );
      },
    );
  }
}

class _RemoveTracks extends Operation {
  const _RemoveTracks();

  @override
  String get name => 'versions.removeTracks';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Take songs out of a version group';
  @override
  String get description => 'Takes songs out of a version group. They stay in the library.';
  @override
  Map<String, Object?> get properties => {
        'versions': refProperty(_group, 'The group'),
        'tracks': {'type': 'array', 'items': refProperty({RefKind.track}, 'A song'), 'minItems': 1},
      };
  @override
  List<String> get required => const ['versions', 'tracks'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('versions', _group);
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
        await c.versions.removeTracks(ref.id, ids.toList());
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Take', 'Took'), target: ref),
          inverse: [await _restoreTracksStep(c, ref, rows)],
        );
      },
    );
  }
}

class _SetVariant extends Operation {
  const _SetVariant();

  @override
  String get name => 'versions.setVariant';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Say which version songs are';
  @override
  String get description =>
      'Says which version songs already in a group are -- "Instrumental", '
      '"Music Box" -- or makes them the original with variant null.';
  @override
  Map<String, Object?> get properties => {
        'versions': refProperty(_group, 'The group'),
        'tracks': {'type': 'array', 'items': refProperty({RefKind.track}, 'A song in it'), 'minItems': 1},
        'variant': _variantProperty,
      };
  @override
  List<String> get required => const ['versions', 'tracks', 'variant'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('versions', _group);
    final current = await _read(context, ref);
    final refs = args.refs('tracks', {RefKind.track});
    final variant = args.optionalText('variant', max: 80)?.trim();
    if (variant != null && variant.isEmpty) throw const OperationError('variant cannot be empty: null is the original.');
    final rows = await _rows(context, ref.id);
    final there = {for (final r in rows) r['track'] as int: r['variant'] as String?};
    final missing = [for (final t in refs) if (!there.containsKey(t.id)) '$t'];
    if (missing.isNotEmpty) {
      throw OperationError('${missing.join(', ')} ${missing.length == 1 ? 'is' : 'are'} not in "${current.name}".');
    }
    final changed = refs.where((t) => there[t.id] != variant).length;
    final what = variant == null
        ? 'Make ${counted(changed, 'song')} the original of "${current.name}"'
        : 'Make ${counted(changed, 'song')} of "${current.name}" the $variant version';
    return Prepared(
      description: what,
      target: ref,
      before: {'tracks': _fingerprint(rows)},
      noop: changed == 0,
      run: (c) async {
        await c.versions.setVariant(ref.id, [for (final t in refs) t.id], variant);
        await c.settle();
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Make', 'Made'), target: ref),
          inverse: [await _restoreTracksStep(c, ref, rows)],
        );
      },
    );
  }
}

/// Puts a group's songs back as they were, row for row.
class _RestoreTracks extends Operation {
  const _RestoreTracks();

  @override
  bool get internal => true;
  @override
  String get name => 'versions.restoreTracks';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => "Put a version group's songs back";
  @override
  String get description => 'Undoes a change to the songs in a version group.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('versions', _group);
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
        await c.versions.replaceMembers(ref.id, [
          for (final r in rows)
            VersionMemberRow(
              groupId: ref.id,
              trackId: r['track'] as int,
              variant: r['variant'] as String?,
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
