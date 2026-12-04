import 'dart:convert';

import 'package:marmelade_control/marmelade_control.dart';

import '../../../domain/models/copyright_map.dart';
import '../../../domain/models/copyright_parts.dart';
import 'operation.dart';

// A franchise's maps: where each part is drawn on its parent's map, and the
// ways between places. What the copyright page's Map view shows.
//
// Drawing is arranging, so it shares filing's tier with the other part
// operations. Each is undone exactly: a shape is put back as it was, a way
// put back or taken away.

final mapOperations = <Operation>[
  const _SetShape(),
  const _Link(),
  const _Unlink(),
  // Undo only.
  const _RestoreLink(),
];

const _part = {RefKind.part};

Future<PartRow> _read(EditContext c, Ref ref) async =>
    await c.parts.part(ref.id) ?? (throw OperationError('There is no $ref.'));

/// The shape as JSON, for before and after: null when it is off the map.
Object? _shapeJson(PartRow part) {
  final shape = MapShape.tryDecode(part.mapShape);
  return shape == null ? null : jsonDecode(shape.encode());
}

const _shapeDescription =
    'Where the part is drawn on its parent\'s map (the parts with a shape and '
    'the same parent make one map; for a top-level part, the franchise\'s own '
    'map). null takes it off the map. '
    'Coordinates are in the map\'s own units, x to the right and y DOWN; the '
    'map is scaled to fit what is drawn on it, so pick a range and keep to it '
    'for all the siblings -- 0 to 1000 across works well. '
    'Either a node, a circle (for a graph of regions and the gates between '
    'them): {"node": [x, y], "size": 40} (size is its radius, default 40); '
    'or an outline, a region\'s border (for a map of areas that touch): '
    '{"outline": [[x, y], [x, y], ...], "smooth": true}, its corners in order '
    '(3 to 400 of them), drawn as straight edges, or with "smooth" as curves '
    'through the points -- good for organic shapes, and fewer points are '
    'needed. Optional on either: "border": "#RRGGBB" (else a colour of the '
    'map\'s own, a different one per place); "fill": "auto" (the place\'s '
    'picture if it has one, else a wash of its border colour; the default), '
    '"picture" (its picture, else its songs\' cover), "none" (outline only) '
    'or a colour "#RRGGBB" / "#AARRGGBB"; "label": [x, y], where its name is '
    'written (default: the middle of an outline, under a node). Later '
    'siblings are drawn over earlier ones. A place whose own parts have '
    'shapes opens onto their map; any other opens its songs.';

class _SetShape extends Operation {
  const _SetShape();

  @override
  String get name => 'part.setShape';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Draw a part on its map';
  @override
  String get description =>
      'Draws a part of a franchise on its parent\'s map -- as a node or as an '
      'outlined region -- or, with "shape": null, takes it off the map. See '
      '"shape" for the format.';
  @override
  Map<String, Object?> get properties => {
        'part': refProperty(_part, 'The part'),
        'shape': {
          'type': ['object', 'null'],
          'description': _shapeDescription,
        },
      };
  @override
  List<String> get required => const ['part', 'shape'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('part', _part);
    final current = await _read(context, ref);
    final before = {'shape': _shapeJson(current)};
    checkDrift(args, before, 'The part "${current.name}"');
    final raw = args.raw['shape'];
    MapShape? shape;
    if (raw != null) {
      try {
        shape = MapShape.parse(raw);
      } on FormatException catch (e) {
        throw OperationError('${e.message} (for "${current.name}")');
      }
    }
    final was = MapShape.tryDecode(current.mapShape);
    final noop = shape?.encode() == was?.encode();
    final what = switch (shape) {
      null => 'Take "${current.name}" off the map',
      final s when s.isNode => '${was == null ? 'Draw' : 'Redraw'} "${current.name}" on the map as a node',
      final s => '${was == null ? 'Draw' : 'Redraw'} "${current.name}" on the map as '
          '${s.smooth ? 'a smooth' : 'an'} outline of ${s.points.length} points',
    };
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: noop,
      run: (c) async {
        await c.parts.setShape(ref.id, shape);
        await c.settle();
        final after = {'shape': _shapeJson(await _read(c, ref))};
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: what.replaceFirst(RegExp(r'^(Take|Draw|Redraw)'), switch (shape) {
              null => 'Took',
              _ when was == null => 'Drew',
              _ => 'Redrew',
            }),
            target: ref,
            before: before,
            after: after,
          ),
          inverse: [
            {'op': name, 'part': '$ref', 'shape': before['shape'], '_expect': after},
          ],
        );
      },
    );
  }
}

/// What a way between two places is, for before and after: null for none.
Map<String, Object?>? _linkJson(PartLinkRow? link) => link == null
    ? null
    : {
        'from': '${Ref.part(link.fromPartId)}',
        'to': '${Ref.part(link.toPartId)}',
        'label': link.label,
        'style': link.style,
        'oneWay': link.oneWay,
      };

/// The two places [args] names, checked to be two parts of one franchise.
Future<(PartRow, PartRow)> _ends(EditContext c, Args args) async {
  final from = await _read(c, args.ref('from', _part));
  final to = await _read(c, args.ref('to', _part));
  if (from.id == to.id) throw const OperationError('A way goes between two different places.');
  if (from.copyrightId != to.copyrightId) {
    throw OperationError('"${from.name}" and "${to.name}" are parts of different franchises.');
  }
  return (from, to);
}

/// Puts back [link] -- the way that was between two places -- or takes away
/// whatever is between them now, for null.
Future<void> _restore(EditContext c, int a, int b, Map<String, Object?>? link) async {
  if (link == null) {
    await c.parts.unlink(a, b);
    return;
  }
  await c.parts.link(PartLinkRow(
    fromPartId: Ref.parse(link['from'] as String).id,
    toPartId: Ref.parse(link['to'] as String).id,
    label: link['label'] as String?,
    style: link['style'] as String? ?? 'solid',
    oneWay: link['oneWay'] == true,
  ));
}

class _Link extends Operation {
  const _Link();

  @override
  String get name => 'part.link';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Join two places';
  @override
  String get description =>
      'Draws a way between two places on a franchise\'s map: a gate, a door, '
      'a stag or tram line. It is drawn from border to border when both are '
      'on the same map (siblings with a shape). There is one way per pair of '
      'places: joining two places already joined replaces that way, '
      'whichever way round it was made. "style": "dashed" for a hidden or '
      'secret way; "oneWay": true draws an arrow from "from" to "to".';
  @override
  Map<String, Object?> get properties => {
        'from': refProperty(_part, 'One place'),
        'to': refProperty(_part, 'The other place (where a one-way way leads)'),
        'label': {
          'type': ['string', 'null'],
          'maxLength': 80,
          'description': 'Its name, written halfway along: "Gate", "Stag Station". Optional.',
        },
        'style': {
          'type': 'string',
          'enum': ['solid', 'dashed'],
          'description': 'Default "solid".',
        },
        'oneWay': {'type': 'boolean', 'description': 'Default false.'},
      };
  @override
  List<String> get required => const ['from', 'to'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final (from, to) = await _ends(context, args);
    final existing = await context.parts.linkBetween(from.id, to.id);
    final before = {'link': _linkJson(existing)};
    checkDrift(args, before, 'The way between "${from.name}" and "${to.name}"');
    final label = args.optionalText('label', max: 80)?.trim();
    final style = args.raw['style'] ?? 'solid';
    if (style != 'solid' && style != 'dashed') {
      throw const OperationError('"style" is "solid" or "dashed".');
    }
    final oneWay = args.raw['oneWay'];
    if (oneWay != null && oneWay is! bool) {
      throw const OperationError('"oneWay" is true or false.');
    }
    final link = PartLinkRow(
      fromPartId: from.id,
      toPartId: to.id,
      label: label == null || label.isEmpty ? null : label,
      style: style as String,
      oneWay: oneWay == true,
    );
    final same = existing != null &&
        existing.label == link.label &&
        existing.style == link.style &&
        existing.oneWay == link.oneWay &&
        (!link.oneWay || existing.fromPartId == link.fromPartId);
    final what = '${existing == null ? 'Join' : 'Change the way between'} '
        '"${from.name}" and "${to.name}"'
        '${link.label == null ? '' : ' ("${link.label}")'}'
        '${link.dashed ? ', dashed' : ''}${link.oneWay ? ', one way' : ''}';
    return Prepared(
      description: what,
      target: Ref.part(from.id),
      before: before,
      noop: same,
      run: (c) async {
        await c.parts.link(link);
        await c.settle();
        final after = {'link': _linkJson(await c.parts.linkBetween(from.id, to.id))};
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: what.replaceFirst(RegExp(r'^(Join|Change)'), existing == null ? 'Joined' : 'Changed'),
            target: Ref.part(from.id),
            before: before,
            after: after,
          ),
          inverse: [
            {
              'op': 'part.restoreLink',
              'from': '${Ref.part(from.id)}',
              'to': '${Ref.part(to.id)}',
              'link': before['link'],
              '_expect': after,
            },
          ],
        );
      },
    );
  }
}

class _Unlink extends Operation {
  const _Unlink();

  @override
  String get name => 'part.unlink';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Take away the way between two places';
  @override
  String get description =>
      'Takes away the way drawn between two places on a franchise\'s map, '
      'whichever way round it was made.';
  @override
  Map<String, Object?> get properties => {
        'from': refProperty(_part, 'One place'),
        'to': refProperty(_part, 'The other place'),
      };
  @override
  List<String> get required => const ['from', 'to'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final (from, to) = await _ends(context, args);
    final existing = await context.parts.linkBetween(from.id, to.id);
    final before = {'link': _linkJson(existing)};
    checkDrift(args, before, 'The way between "${from.name}" and "${to.name}"');
    final what = 'Take away the way between "${from.name}" and "${to.name}"';
    return Prepared(
      description: what,
      target: Ref.part(from.id),
      before: before,
      noop: existing == null,
      run: (c) async {
        await c.parts.unlink(from.id, to.id);
        await c.settle();
        final after = <String, Object?>{'link': null};
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: what.replaceFirst('Take', 'Took'),
            target: Ref.part(from.id),
            before: before,
            after: after,
          ),
          inverse: [
            {
              'op': 'part.restoreLink',
              'from': '${Ref.part(from.id)}',
              'to': '${Ref.part(to.id)}',
              'link': before['link'],
              '_expect': after,
            },
          ],
        );
      },
    );
  }
}

/// Undo only: puts the way between two places back as it was.
class _RestoreLink extends Operation {
  const _RestoreLink();

  @override
  bool get internal => true;
  @override
  String get name => 'part.restoreLink';
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
  @override
  String get title => 'Put a way between places back';
  @override
  String get description => 'Undo only.';
  @override
  Map<String, Object?> get properties => {
        'from': refProperty(_part, 'One place'),
        'to': refProperty(_part, 'The other place'),
        'link': {'type': ['object', 'null']},
      };
  @override
  List<String> get required => const ['from', 'to', 'link'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final (from, to) = await _ends(context, args);
    final before = {'link': _linkJson(await context.parts.linkBetween(from.id, to.id))};
    checkDrift(args, before, 'The way between "${from.name}" and "${to.name}"');
    final raw = args.raw['link'];
    final link = raw == null ? null : Map<String, Object?>.from(raw as Map);
    final what = 'Put the way between "${from.name}" and "${to.name}" back as it was';
    return Prepared(
      description: what,
      target: Ref.part(from.id),
      before: before,
      run: (c) async {
        await _restore(c, from.id, to.id, link);
        await c.settle();
        return AppliedOp(detail: OperationDetail(op: name, description: what, target: Ref.part(from.id)));
      },
    );
  }
}
