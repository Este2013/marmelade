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
  for (final n in _named) ...[_AddOtherName(n), _RemoveOtherName(n)],
];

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
