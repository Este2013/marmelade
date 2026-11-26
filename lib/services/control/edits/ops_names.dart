import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/db/database.dart' show AliasKind;
import '../../../data/repositories/edit_repository.dart' show AliasRow;
import '../../../domain/text/normalize.dart';
import 'operation.dart';

// Other names: aliases, romanisations, native spellings. One shape for the
// four kinds of thing that have them, each through its own repository
// methods.

/// How each kind reads its name and other names, and adds and removes one.
class _Named {
  const _Named({
    required this.kind,
    required this.noun,
    required this.read,
    required this.add,
    required this.remove,
  });

  final RefKind kind;
  final String noun;
  final Future<({String name, List<AliasRow> aliases})?> Function(EditContext c, int id) read;
  final Future<void> Function(EditContext c, int id, String alias, AliasKind kind, String? locale) add;
  final Future<void> Function(EditContext c, int aliasId) remove;
}

final _named = <_Named>[
  _Named(
    kind: RefKind.artist,
    noun: 'artist',
    read: (c, id) async {
      final a = await c.edits.watchArtist(id).first;
      return a == null ? null : (name: a.name, aliases: a.aliases);
    },
    add: (c, id, alias, kind, locale) => c.edits.addArtistAlias(id, alias, kind: kind, locale: locale),
    remove: (c, aliasId) => c.edits.removeArtistAlias(aliasId),
  ),
  _Named(
    kind: RefKind.album,
    noun: 'album',
    read: (c, id) async {
      final a = await c.edits.watchAlbum(id).first;
      return a == null ? null : (name: a.title, aliases: a.aliases);
    },
    add: (c, id, alias, kind, locale) => c.edits.addAlbumAlias(id, alias, kind: kind, locale: locale),
    remove: (c, aliasId) => c.edits.removeAlbumAlias(aliasId),
  ),
  _Named(
    kind: RefKind.track,
    noun: 'track',
    read: (c, id) async {
      final t = await c.edits.watchTrack(id).first;
      return t == null ? null : (name: t.title, aliases: t.aliases);
    },
    add: (c, id, alias, kind, locale) => c.edits.addTrackAlias(id, alias, kind: kind, locale: locale),
    remove: (c, aliasId) => c.edits.removeTrackAlias(aliasId),
  ),
  _Named(
    kind: RefKind.copyright,
    noun: 'franchise',
    read: (c, id) async {
      final f = await c.copyrights.watchCopyrightEdit(id).first;
      return f == null ? null : (name: f.name, aliases: f.aliases);
    },
    add: (c, id, alias, kind, locale) => c.copyrights.addAlias(id, alias, kind: kind, locale: locale),
    remove: (c, aliasId) => c.copyrights.removeAlias(aliasId),
  ),
];

/// The kinds of other name a client may set. `formerName` is left out on
/// purpose: renaming records it by itself.
const _offeredKinds = [
  AliasKind.alias,
  AliasKind.romanization,
  AliasKind.nativeScript,
  AliasKind.abbreviation,
  AliasKind.misspelling,
  AliasKind.sortName,
];

String _kindWords(AliasKind kind) => switch (kind) {
      AliasKind.alias => '',
      AliasKind.romanization => ' (romanisation)',
      AliasKind.nativeScript => ' (native script)',
      AliasKind.abbreviation => ' (abbreviation)',
      AliasKind.misspelling => ' (misspelling)',
      AliasKind.formerName => ' (former name)',
      AliasKind.sortName => ' (sort name)',
    };

final nameOperations = <Operation>[
  for (final n in _named) ...[_AddOtherName(n), _RemoveOtherName(n), _SetOtherNames(n)],
];

/// An entity's other names as they are now, for a rename to put back.
Future<List<AliasRow>> otherNamesOf(EditContext c, Ref ref) async {
  final n = _named.firstWhere((n) => n.kind == ref.kind);
  return (await _read(n, c, ref)).aliases;
}

List<String> _keys(List<AliasRow> aliases) =>
    [for (final a in aliases) normalizeKey(a.alias)]..sort();

/// The undo of a rename, as far as other names go.
///
/// Renaming keeps the old name as a former name and drops any other name
/// equal to the new one -- and renaming *back*, the first step of the undo,
/// does the same the other way round. So after that step the names are
/// [after] without the old name and with the new one; this step then puts
/// [before] back exactly. Null when a rename leaves them as they were (a
/// change of case, say).
Map<String, Object?>? restoreOtherNames(
  Ref ref, {
  required List<AliasRow> before,
  required List<AliasRow> after,
  required String oldName,
  required String newName,
}) {
  final oldKey = normalizeKey(oldName);
  final newKey = normalizeKey(newName);
  // Same key, so not a rename as far as other names go: the repository left
  // them alone.
  if (oldKey == newKey) return null;
  // Always needed otherwise, even when the keys come out the same: renaming
  // back keeps the new name as a *former* name, and an alias the forward
  // rename swallowed may have been a plain alias with a language -- same key,
  // different row.
  final expected = _keys(after)..remove(oldKey);
  if (newKey.isNotEmpty && !expected.contains(newKey)) expected.add(newKey);
  expected.sort();
  return {
    'op': '${ref.kind.name}.setOtherNames',
    ref.kind.name: '$ref',
    'names': [
      for (final a in before) {'name': a.alias, 'kind': a.kind.name, if (a.locale != null) 'locale': a.locale},
    ],
    '_expect': {'names': expected},
  };
}

Future<({String name, List<AliasRow> aliases})> _read(_Named n, EditContext c, Ref ref) async =>
    await n.read(c, ref.id) ?? (throw OperationError('There is no $ref.'));

AliasRow? _find(List<AliasRow> aliases, String name) {
  final key = normalizeKey(name);
  for (final a in aliases) {
    if (normalizeKey(a.alias) == key) return a;
  }
  return null;
}

class _AddOtherName extends Operation {
  const _AddOtherName(this.n);

  final _Named n;

  @override
  String get name => '${n.kind.name}.addOtherName';
  @override
  PolicyTier get tier => PolicyTier.notesNamesLinks;
  @override
  String get title => 'Add another name to a ${n.noun}';
  @override
  String get description =>
      'Adds a name the ${n.noun} is also known by -- an alias, a romanisation, '
      'the name in its own script -- so searching for it finds the ${n.noun}. '
      'Nothing happens if it already has that name.';
  @override
  Map<String, Object?> get properties => {
        n.kind.name: refProperty({n.kind}, 'The ${n.noun}'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 300},
        'kind': {
          'type': 'string',
          'enum': [for (final k in _offeredKinds) k.name],
          'default': 'alias',
        },
        'locale': {
          'type': 'string',
          'description': 'Language of the name, e.g. "ja", "ja-Latn".',
        },
      };
  @override
  List<String> get required => [n.kind.name, 'name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref(n.kind.name, {n.kind});
    final alias = args.text('name', max: 300);
    final kind = args.choice('kind', _offeredKinds, fallback: AliasKind.alias);
    final locale = args.optionalText('locale', max: 35);
    final current = await _read(n, context, ref);
    final existing = _find(current.aliases, alias);
    final before = {'present': existing != null};
    checkDrift(args, before, '${current.name}\'s other names');
    if (normalizeKey(alias) == normalizeKey(current.name)) {
      throw OperationError('"$alias" is already the ${n.noun}\'s name.');
    }
    return Prepared(
      description: 'Add "$alias"${_kindWords(kind)} to ${current.name}\'s other names',
      target: ref,
      before: before,
      noop: existing != null,
      run: (c) async {
        await n.add(c, ref.id, alias, kind, locale);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Added "$alias"${_kindWords(kind)} to ${current.name}\'s other names',
            target: ref,
            before: before,
            after: {'present': true},
          ),
          inverse: [
            {
              'op': '${n.kind.name}.removeOtherName',
              n.kind.name: '$ref',
              'name': alias,
              '_expect': {'present': true},
            },
          ],
        );
      },
    );
  }
}

class _RemoveOtherName extends Operation {
  const _RemoveOtherName(this.n);

  final _Named n;

  @override
  String get name => '${n.kind.name}.removeOtherName';
  @override
  PolicyTier get tier => PolicyTier.notesNamesLinks;
  @override
  String get title => 'Remove another name from a ${n.noun}';
  @override
  String get description =>
      'Removes one of the names the ${n.noun} is also known by. The name is '
      'matched the way search matches it: case, accents and spacing aside.';
  @override
  Map<String, Object?> get properties => {
        n.kind.name: refProperty({n.kind}, 'The ${n.noun}'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 300},
      };
  @override
  List<String> get required => [n.kind.name, 'name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref(n.kind.name, {n.kind});
    final alias = args.text('name', max: 300);
    final current = await _read(n, context, ref);
    final existing = _find(current.aliases, alias);
    final before = {'present': existing != null};
    checkDrift(args, before, '${current.name}\'s other names');
    if (existing == null) {
      // An undo whose name is already gone has nothing left to do; a client
      // asking for a name that was never there is told so.
      if (args.expect != null) {
        return Prepared(description: 'Remove "$alias"', target: ref, before: before, noop: true, run: null);
      }
      throw OperationError('"$alias" is not one of ${current.name}\'s other names.');
    }
    return Prepared(
      description: 'Remove "${existing.alias}" from ${current.name}\'s other names',
      target: ref,
      before: {...before, 'kind': existing.kind.name, 'locale': existing.locale},
      run: (c) async {
        await n.remove(c, existing.id);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Removed "${existing.alias}" from ${current.name}\'s other names',
            target: ref,
            before: before,
            after: {'present': false},
          ),
          inverse: [
            {
              'op': '${n.kind.name}.addOtherName',
              n.kind.name: '$ref',
              'name': existing.alias,
              // A kind a client may not set (a former name) is put back as
              // a plain alias rather than refused.
              'kind': _offeredKinds.contains(existing.kind) ? existing.kind.name : 'alias',
              if (existing.locale != null) 'locale': existing.locale,
              '_expect': {'present': false},
            },
          ],
        );
      },
    );
  }
}

/// Undo only: makes an entity's other names exactly a given list again --
/// what a rename's undo needs, since renaming adds and removes names by
/// itself.
class _SetOtherNames extends Operation {
  const _SetOtherNames(this.n);

  final _Named n;

  @override
  bool get internal => true;
  @override
  String get name => '${n.kind.name}.setOtherNames';
  @override
  PolicyTier get tier => PolicyTier.notesNamesLinks;
  @override
  String get title => 'Put other names back';
  @override
  String get description => 'Undoes the other-name changes a rename makes.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref(n.kind.name, {n.kind});
    final current = await _read(n, context, ref);
    final before = {'names': _keys(current.aliases)};
    checkDrift(args, before, "${current.name}'s other names");
    final wanted = [
      for (final w in (args.raw['names'] as List? ?? const []))
        (
          name: '${(w as Map)['name']}',
          kind: AliasKind.values.firstWhere((k) => k.name == w['kind'], orElse: () => AliasKind.alias),
          locale: w['locale'] as String?,
        ),
    ];
    return Prepared(
      description: "Put ${current.name}'s other names back",
      target: ref,
      before: before,
      run: (c) async {
        final wantedByKey = {for (final w in wanted) normalizeKey(w.name): w};
        for (final a in current.aliases) {
          final w = wantedByKey[normalizeKey(a.alias)];
          if (w == null || w.kind != a.kind || w.locale != a.locale || w.name != a.alias) {
            await n.remove(c, a.id);
          }
        }
        await c.settle();
        final left = {for (final a in (await _read(n, c, ref)).aliases) normalizeKey(a.alias)};
        for (final w in wanted) {
          if (!left.contains(normalizeKey(w.name))) await n.add(c, ref.id, w.name, w.kind, w.locale);
        }
        return AppliedOp(detail: OperationDetail(op: name, description: "Put ${current.name}'s other names back", target: ref));
      },
    );
  }
}
