import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/repositories/library_repository.dart' show FavouriteKind;
import '../../../data/repositories/tag_repository.dart' show TagTarget;
import 'operation.dart';

// Tags and favourites: the person's own collections, so the `collections`
// tier.

final tagOperations = <Operation>[
  const _CreateTag(),
  const _RenameTag(),
  const _AttachTag(),
  const _DetachTag(),
  const _SetFavourite(),
  // Undo only.
  const _DeleteTag(),
];

const _taggable = {RefKind.track, RefKind.album, RefKind.artist, RefKind.playlist};

TagTarget _targetOf(Ref ref) => switch (ref.kind) {
      RefKind.track => TagTarget.track,
      RefKind.album => TagTarget.album,
      RefKind.artist => TagTarget.artist,
      RefKind.playlist => TagTarget.playlist,
      _ => throw OperationError('$ref cannot carry a tag.'),
    };

abstract class _CollectionOp extends Operation {
  const _CollectionOp();
  @override
  PolicyTier get tier => PolicyTier.collections;
}

class _CreateTag extends _CollectionOp {
  const _CreateTag();

  @override
  String get name => 'tag.create';
  @override
  String get title => 'Create a tag';
  @override
  String get description =>
      'Makes a tag. If one with that name exists already (case and accents '
      'aside), that one is used and nothing is made. Its ref is in the result '
      'as "created" either way.';
  @override
  Map<String, Object?> get properties => {
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 100},
      };
  @override
  List<String> get required => const ['name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final tagName = args.text('name', max: 100);
    final existing = await context.tags.findTagId(tagName);
    return Prepared(
      description: existing == null ? 'Create the tag "$tagName"' : 'Use the existing tag "$tagName"',
      target: existing == null ? null : Ref.tag(existing),
      before: {'exists': existing != null},
      run: (c) async {
        if (existing != null) {
          final ref = Ref.tag(existing);
          return AppliedOp(
            detail: OperationDetail(op: name, description: 'Used the existing tag "$tagName"', target: ref, created: ref, noop: true),
          );
        }
        final made = Ref.tag(await c.tags.upsertTag(tagName));
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Created the tag "$tagName"', target: made, created: made),
          inverse: [
            {'op': 'tag.delete', 'tag': '$made', '_expect': {'uses': 0}},
          ],
        );
      },
    );
  }
}

class _DeleteTag extends _CollectionOp {
  const _DeleteTag();

  @override
  bool get internal => true;
  @override
  String get name => 'tag.delete';
  @override
  String get title => 'Delete a tag an app made';
  @override
  String get description => 'Undoes tag.create.';
  @override
  Map<String, Object?> get properties => {'tag': refProperty({RefKind.tag}, 'The tag')};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('tag', {RefKind.tag});
    final tagName = await nameOf(context, ref);
    final before = {'uses': await context.tags.attachmentCount(ref.id)};
    checkDrift(args, before, 'The tag "$tagName"');
    return Prepared(
      description: 'Delete the tag "$tagName"',
      target: ref,
      before: before,
      run: (c) async {
        await c.tags.deleteTag(ref.id);
        return AppliedOp(detail: OperationDetail(op: name, description: 'Deleted the tag "$tagName"', target: ref));
      },
    );
  }
}

class _RenameTag extends _CollectionOp {
  const _RenameTag();

  @override
  String get name => 'tag.rename';
  @override
  String get title => 'Rename a tag';
  @override
  String get description => 'Gives a tag a new name, everywhere it is used.';
  @override
  Map<String, Object?> get properties => {
        'tag': refProperty({RefKind.tag}, 'The tag'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 100},
      };
  @override
  List<String> get required => const ['tag', 'name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('tag', {RefKind.tag});
    final newName = args.text('name', max: 100);
    final old = await nameOf(context, ref);
    final before = {'name': old};
    checkDrift(args, before, 'The tag\'s name');
    final clash = await context.tags.findTagId(newName);
    if (clash != null && clash != ref.id) {
      throw OperationError('There is already a tag called "$newName" (tag:$clash).');
    }
    return Prepared(
      description: 'Rename the tag "$old" to "$newName"',
      target: ref,
      before: before,
      noop: old == newName,
      run: (c) async {
        await c.tags.renameTag(ref.id, newName);
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Renamed the tag "$old" to "$newName"', target: ref, before: before, after: {'name': newName}),
          inverse: [
            {'op': name, 'tag': '$ref', 'name': old, '_expect': {'name': newName}},
          ],
        );
      },
    );
  }
}

/// Who carries a tag among [targets]: `{"all": bool, "none": bool}`, for
/// drift checks on undo.
Future<Map<String, Object?>> _carrying(EditContext c, int tagId, List<Ref> targets) async {
  var all = true;
  var none = true;
  for (final t in targets) {
    final has = await c.tags.hasOwn(_targetOf(t), t.id, tagId);
    all &= has;
    none &= !has;
  }
  return {'all': all, 'none': none};
}

class _AttachTag extends _CollectionOp {
  const _AttachTag();

  @override
  String get name => 'tag.attach';
  @override
  String get title => 'Tag things';
  @override
  String get description =>
      'Puts a tag on tracks, albums, artists or playlists. Give the tag as a '
      'ref, or by name -- a name with no tag yet makes one. Tagging an album '
      'or a playlist tags its tracks through it.';
  @override
  Map<String, Object?> get properties => {
        'tag': refProperty({RefKind.tag}, 'The tag'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 100, 'description': 'The tag by name, instead of "tag".'},
        'targets': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 2000,
          'items': refProperty(_taggable, 'What to tag'),
        },
      };
  @override
  List<String> get required => const ['targets'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final targets = args.refs('targets', _taggable);
    final byRef = args.optionalRef('tag', {RefKind.tag});
    final byName = args.optionalText('name', max: 100)?.trim();
    if ((byRef == null) == (byName == null || byName.isEmpty)) {
      throw const OperationError('Give the tag either as "tag" (a ref) or as "name", not both.');
    }
    final existing = byRef?.id ?? await context.tags.findTagId(byName!);
    final tagName = byRef != null ? await nameOf(context, byRef) : byName!;
    for (final t in targets) {
      await nameOf(context, t);
    }
    final already = existing == null ? const <Ref>[] : [
      for (final t in targets)
        if (await context.tags.hasOwn(_targetOf(t), t.id, existing)) t,
    ];
    final adding = [for (final t in targets) if (!already.contains(t)) t];
    final made = existing == null ? ' (a new tag)' : '';
    return Prepared(
      description: 'Tag ${counted(adding.length, 'thing')} "$tagName"$made',
      target: existing == null ? null : Ref.tag(existing),
      before: existing == null ? {'all': false, 'none': true} : await _carrying(context, existing, targets),
      noop: adding.isEmpty,
      run: (c) async {
        final tagId = existing ?? await c.tags.upsertTag(tagName);
        for (final t in adding) {
          await c.tags.attach(_targetOf(t), t.id, tagId);
        }
        final tag = Ref.tag(tagId);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Tagged ${counted(adding.length, 'thing')} "$tagName"$made',
            target: tag,
            created: existing == null ? tag : null,
            after: {'tagged': [for (final t in adding) '$t']},
          ),
          inverse: [
            {
              'op': 'tag.detach',
              'tag': '$tag',
              'targets': [for (final t in adding) '$t'],
              '_expect': {'all': true},
            },
            if (existing == null) {'op': 'tag.delete', 'tag': '$tag', '_expect': {'uses': 0}},
          ],
        );
      },
    );
  }
}

class _DetachTag extends _CollectionOp {
  const _DetachTag();

  @override
  String get name => 'tag.detach';
  @override
  String get title => 'Untag things';
  @override
  String get description =>
      'Takes a tag off tracks, albums, artists or playlists. Only a tag a thing '
      'carries itself comes off; one it has through its album or a playlist '
      'is removed from that instead.';
  @override
  Map<String, Object?> get properties => {
        'tag': refProperty({RefKind.tag}, 'The tag'),
        'targets': {
          'type': 'array',
          'minItems': 1,
          'items': refProperty(_taggable, 'What to untag'),
        },
      };
  @override
  List<String> get required => const ['tag', 'targets'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final tag = args.ref('tag', {RefKind.tag});
    final targets = args.refs('targets', _taggable);
    final tagName = await nameOf(context, tag);
    final before = await _carrying(context, tag.id, targets);
    checkDrift(args, before, 'The tag "$tagName" on those');
    final removing = [
      for (final t in targets)
        if (await context.tags.hasOwn(_targetOf(t), t.id, tag.id)) t,
    ];
    if (removing.isEmpty && args.expect == null) {
      throw OperationError('None of those carry the tag "$tagName" themselves.');
    }
    return Prepared(
      description: 'Untag ${counted(removing.length, 'thing')} "$tagName"',
      target: tag,
      before: before,
      noop: removing.isEmpty,
      run: (c) async {
        for (final t in removing) {
          await c.tags.detach(_targetOf(t), t.id, tag.id);
        }
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: 'Untagged ${counted(removing.length, 'thing')} "$tagName"',
            target: tag,
            before: before,
            after: {'untagged': [for (final t in removing) '$t']},
          ),
          inverse: [
            {
              'op': 'tag.attach',
              'tag': '$tag',
              'targets': [for (final t in removing) '$t'],
              '_expect': {'none': true},
            },
          ],
        );
      },
    );
  }
}

class _SetFavourite extends _CollectionOp {
  const _SetFavourite();

  @override
  String get name => 'favourite.set';
  @override
  String get title => 'Favourite or unfavourite';
  @override
  String get description => 'Marks a track, an album or an artist as a favourite, or not.';
  @override
  Map<String, Object?> get properties => {
        'target': refProperty({RefKind.track, RefKind.album, RefKind.artist}, 'What to mark'),
        'on': {'type': 'boolean'},
      };
  @override
  List<String> get required => const ['target', 'on'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final target = args.ref('target', {RefKind.track, RefKind.album, RefKind.artist});
    final on = args.boolean('on');
    final kind = switch (target.kind) {
      RefKind.track => FavouriteKind.track,
      RefKind.album => FavouriteKind.album,
      _ => FavouriteKind.artist,
    };
    final title = await nameOf(context, target);
    final current = await context.library.isFavourite(kind, target.id) ?? false;
    final before = {'favourite': current};
    checkDrift(args, before, '"$title"');
    final what = on ? 'Make "$title" a favourite' : 'Remove "$title" from favourites';
    return Prepared(
      description: what,
      target: target,
      before: before,
      noop: current == on,
      run: (c) async {
        await c.library.setFavourite(kind, target.id, on);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: on ? 'Made "$title" a favourite' : 'Removed "$title" from favourites',
            target: target,
            before: before,
            after: {'favourite': on},
          ),
          inverse: [
            {'op': name, 'target': '$target', 'on': current, '_expect': {'favourite': on}},
          ],
        );
      },
    );
  }
}
