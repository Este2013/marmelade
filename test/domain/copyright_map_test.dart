import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/models/copyright_map.dart';
import 'package:marmelade/domain/models/copyright_parts.dart';
import 'package:marmelade/domain/models/library_views.dart';

/// Maps: places drawn as nodes or outlines on their parent's map, the ways
/// between them, and maps inside places.
void main() {
  TrackRow song(int id) =>
      TrackRow(id: id, title: 'Song $id', credits: const [], durationMs: 1000);
  List<TrackRow> songs(Iterable<int> ids) => [for (final id in ids) song(id)];

  const node = '{"node": [0, 0]}';
  String at(double x, double y) => '{"node": [$x, $y]}';
  const square = '{"outline": [[0, 0], [100, 0], [100, 100], [0, 100]]}';

  PartRow part(int id, String name, {int? parent, int order = 0, String? shape}) =>
      PartRow(
        id: id,
        copyrightId: 1,
        name: name,
        parentId: parent,
        sortOrder: order,
        mapShape: shape,
      );

  PartTrackRow inPart(int partId, int trackId, {int order = 0, String? role}) =>
      PartTrackRow(partId: partId, trackId: trackId, sortOrder: order, role: role);

  group('a shape', () {
    test('reads a node and an outline, and writes back what it read', () {
      final n = MapShape.parse({'node': [10, 20], 'size': 30, 'border': '#3a7bd5', 'label': [10, 60]});
      expect(n.isNode, isTrue);
      expect(n.anchor, const MapPoint(10, 20));
      expect(n.size, 30);
      expect(n.border, 0xFF3A7BD5);
      expect(n.bounds, (-20.0, -10.0, 40.0, 50.0));
      expect(n.toJson(), {'node': [10.0, 20.0], 'size': 30.0, 'border': '#3A7BD5', 'label': [10.0, 60.0]});

      final o = MapShape.parse({
        'outline': [[0, 0], [100, 0], [100, 50], [0, 50]],
        'smooth': true,
        'fill': '#80FF0000',
      });
      expect(o.isNode, isFalse);
      expect(o.smooth, isTrue);
      expect(o.anchor, const MapPoint(50, 25), reason: 'its centre of area');
      expect(o.fill, const MapColorFill(0x80FF0000));
      expect(MapShape.tryDecode(o.encode()), o);
      expect(MapShape.parse({'node': [0, 0]}).toJson(), {'node': [0.0, 0.0]},
          reason: 'what was left to the default stays out');
    });

    test('says what is wrong with one that does not read', () {
      String problem(Object? value) {
        try {
          MapShape.parse(value);
        } on FormatException catch (e) {
          return e.message;
        }
        return 'read fine';
      }

      expect(problem([1, 2]), contains('object'));
      expect(problem({'node': [0, 0], 'outline': []}), contains('either'));
      expect(problem({'outline': [[0, 0], [1, 1]]}), contains('at least 3'));
      expect(problem({'outline': [[0, 0], [1, 1], [2, 2]]}), contains('enclose'));
      expect(problem({'node': [0]}), contains('[x, y]'));
      expect(problem({'node': [0, 0], 'size': -1}), contains('above 0'));
      expect(problem({'node': [0, 0], 'smooth': true}), contains('outline'));
      expect(problem({'node': [0, 0], 'border': 'blue'}), contains('colour'));
      expect(problem({'node': [0, 0], 'fill': 'gradient'}), contains('"fill"'));
      expect(problem({'node': [0, 0], 'colour': '#fff'}), contains('no "colour"'));
      expect(problem({'node': [double.nan, 0]}), contains('number'));
      expect(problem({'node': [1e9, 0]}), contains('too far'));
      expect(MapShape.tryDecode('not json'), isNull);
    });
  });

  group('a map', () {
    test('each parent with drawn parts is a map of them, in the order of '
        'the parts; the songs on no place close the list', () {
      final map = buildMap(
        parts: [
          part(1, 'Outskirts', shape: at(0, 0)),
          part(2, 'Industrial Complex', order: 1, shape: at(200, 0)),
          part(3, 'Undrawn', order: 2),
        ],
        memberships: [inPart(1, 10), inPart(2, 11), inPart(3, 12)],
        tracks: songs([10, 11, 12, 13]),
        links: const [PartLinkRow(fromPartId: 1, toPartId: 2, label: 'Gate')],
      );
      expect(map.roots.single.partId, isNull);
      final top = map.roots.single;
      expect([for (final r in top.regions) r.name], ['Outskirts', 'Industrial Complex']);
      expect(top.links.single.label, 'Gate');
      List<int> ids(List<int>? cells) => [for (final i in cells!) map.tracks[i].id];
      expect(ids(map.cellsOf(1)), [10]);
      expect(ids(map.cellsOf(MapLayout.restId)), [12, 13],
          reason: 'an undrawn part is no place on the map');
      expect(map.cellsOf(3), isNull);
    });

    test('a place with drawn parts inside goes into their map; it holds '
        'their songs too, and playing goes on with the place', () {
      final map = buildMap(
        parts: [
          part(1, 'Hollow Knight'),
          part(2, 'Forgotten Crossroads', parent: 1, shape: square),
          part(3, 'Greenpath', parent: 1, order: 1, shape: square),
          part(4, 'Ancestral Mound', parent: 2, shape: node),
          part(5, 'Black Egg Temple', parent: 2, order: 1),
        ],
        memberships: [
          inPart(2, 10),
          inPart(4, 11),
          inPart(5, 12),
          inPart(3, 13),
        ],
        tracks: songs([10, 11, 12, 13]),
      );
      expect([for (final l in map.roots) l.name], ['Hollow Knight'],
          reason: 'the map inside a place is reached through it');
      final crossroads = map.regionOf(2)!;
      expect(crossroads.entersMap, isTrue);
      expect(map.regionOf(3)!.entersMap, isFalse);
      List<int> ids(List<int> cells) => [for (final i in cells) map.tracks[i].id];
      expect(ids(crossroads.cells), [10, 11, 12],
          reason: 'its own, then the places inside it, drawn or not');
      expect(ids(map.levelOf(2)!.regions.single.cells), [11]);
      expect(map.trailTo(2).map((l) => l.name), ['Hollow Knight', 'Forgotten Crossroads']);
      expect(map.mapHolding(4)!.partId, 2);

      final greenpath = map.regionOf(3)!.cells.single;
      expect(map.queueFor(greenpath), [greenpath]);
      expect(ids(map.queueFor(crossroads.cells[1])), [10, 11, 12]);
      expect(ids(map.cellsOf(1)!), [10, 11, 12, 13],
          reason: 'the part a map is in opens to all its songs');
    });

    test('ways are drawn only between places on the same map', () {
      final map = buildMap(
        parts: [
          part(1, 'A', shape: node),
          part(2, 'B', order: 1, shape: at(100, 0)),
          part(3, 'A1', parent: 1, shape: node),
        ],
        memberships: const [],
        tracks: const [],
        links: const [
          PartLinkRow(fromPartId: 1, toPartId: 2),
          PartLinkRow(fromPartId: 3, toPartId: 2),
          PartLinkRow(fromPartId: 1, toPartId: 1),
        ],
      );
      expect(map.levelOf(1)!.links, isEmpty);
      expect(map.roots.single.links.single.joins(2, 1), isTrue);
      expect(map.roots.single.regions.first.cells, isEmpty,
          reason: 'a place with no songs is still drawn');
    });

    test('nothing drawn, or nothing that reads, is no map', () {
      expect(
        buildMap(parts: [part(1, 'A')], memberships: const [], tracks: songs([1])).isEmpty,
        isTrue,
      );
      expect(
        buildMap(parts: [part(1, 'A', shape: '{oops')], memberships: const [], tracks: const [])
            .isEmpty,
        isTrue,
      );
    });

    test('a map inside a part that is not drawn anywhere is shown at the top', () {
      final map = buildMap(
        parts: [
          part(1, 'Celeste'),
          part(2, 'Forsaken City', parent: 1, shape: node),
          part(3, 'Strawberry Jam', order: 1),
          part(4, 'Beginner Lobby', parent: 3, shape: node),
        ],
        memberships: const [],
        tracks: const [],
      );
      expect([for (final l in map.roots) l.name], ['Celeste', 'Strawberry Jam']);
    });
  });
}
