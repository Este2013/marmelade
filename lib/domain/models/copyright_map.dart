import '../../l10n/tr.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'copyright_parts.dart';
import 'library_views.dart';

/// A point on a map, in the map's own units: x to the right, y down. A map is
/// scaled to fit what is drawn on it, so the units are whatever the person
/// drawing it chose (0 to 1000 across reads well).
class MapPoint {
  const MapPoint(this.x, this.y);

  final double x;
  final double y;

  List<double> toJson() => [x, y];

  @override
  bool operator ==(Object other) =>
      other is MapPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => '($x, $y)';
}

/// What a region is filled with.
sealed class MapFill {
  const MapFill();

  /// The place's picture when it has one, else a wash of its border colour.
  static const auto = _AutoFill();

  /// The place's picture, else its songs' cover.
  static const picture = _PictureFill();

  /// Nothing: an outline only.
  static const none = _NoFill();

  Object toJson();
}

class _AutoFill extends MapFill {
  const _AutoFill();
  @override
  Object toJson() => 'auto';
}

class _PictureFill extends MapFill {
  const _PictureFill();
  @override
  Object toJson() => 'picture';
}

class _NoFill extends MapFill {
  const _NoFill();
  @override
  Object toJson() => 'none';
}

/// A solid colour, ARGB.
class MapColorFill extends MapFill {
  const MapColorFill(this.argb);
  final int argb;
  @override
  Object toJson() => mapColorToHex(argb);
  @override
  bool operator ==(Object other) => other is MapColorFill && other.argb == argb;
  @override
  int get hashCode => argb.hashCode;
}

enum MapShapeKind { node, outline }

/// Where a part is drawn on its parent's map: a node (a circle, as on a
/// graph of regions and gates) or an outline (a region's border, straight
/// or smoothed into curves through its points).
///
/// Stored and sent as JSON:
/// `{"node": [x, y], "size": 40}` or
/// `{"outline": [[x, y], ...], "smooth": true}`, either with an optional
/// `"border": "#RRGGBB"`, `"fill"` (`"auto"`, `"picture"`, `"none"` or a
/// colour) and `"label": [x, y]` (where its name goes).
class MapShape {
  const MapShape._({
    required this.kind,
    required this.points,
    this.size = defaultNodeSize,
    this.smooth = false,
    this.border,
    this.fill = MapFill.auto,
    this.label,
  });

  MapShape.node(
    MapPoint at, {
    double size = defaultNodeSize,
    int? border,
    MapFill fill = MapFill.auto,
    MapPoint? label,
  }) : this._(
          kind: MapShapeKind.node,
          points: [at],
          size: size,
          border: border,
          fill: fill,
          label: label,
        );

  const MapShape.outline(
    List<MapPoint> points, {
    bool smooth = false,
    int? border,
    MapFill fill = MapFill.auto,
    MapPoint? label,
  }) : this._(
          kind: MapShapeKind.outline,
          points: points,
          smooth: smooth,
          border: border,
          fill: fill,
          label: label,
        );

  static const defaultNodeSize = 40.0;
  static const maxPoints = 400;
  static const maxCoordinate = 1e6;

  final MapShapeKind kind;

  /// An outline's corners, in order; a node's centre, alone.
  final List<MapPoint> points;

  /// A node's radius, in map units.
  final double size;

  /// An outline drawn as curves through its points rather than straight
  /// between them.
  final bool smooth;

  /// The border colour, ARGB; null leaves it to the map.
  final int? border;
  final MapFill fill;

  /// Where the name goes; null for the middle of an outline, or under a
  /// node.
  final MapPoint? label;

  bool get isNode => kind == MapShapeKind.node;

  /// A node's centre, an outline's centre of area: where a way to it points.
  MapPoint get anchor => isNode ? points.single : _centroid(points);

  /// The box around it, in map units: (left, top, right, bottom).
  (double, double, double, double) get bounds {
    if (isNode) {
      final c = anchor;
      return (c.x - size, c.y - size, c.x + size, c.y + size);
    }
    var (l, t, r, b) = (double.infinity, double.infinity, -double.infinity, -double.infinity);
    for (final p in points) {
      l = math.min(l, p.x);
      t = math.min(t, p.y);
      r = math.max(r, p.x);
      b = math.max(b, p.y);
    }
    return (l, t, r, b);
  }

  Map<String, Object?> toJson() => {
        if (isNode) ...{
          'node': anchor.toJson(),
          if (size != defaultNodeSize) 'size': size,
        } else ...{
          'outline': [for (final p in points) p.toJson()],
          if (smooth) 'smooth': true,
        },
        if (border != null) 'border': mapColorToHex(border!),
        if (fill is! _AutoFill) 'fill': fill.toJson(),
        if (label != null) 'label': label!.toJson(),
      };

  String encode() => jsonEncode(toJson());

  /// The shape stored as [source], or null when there is none or it no
  /// longer reads (which keeps that one place off the map rather than
  /// failing the whole map).
  static MapShape? tryDecode(String? source) {
    if (source == null || source.isEmpty) return null;
    try {
      return parse(jsonDecode(source));
    } on FormatException {
      return null;
    }
  }

  /// Reads a shape as JSON gives it, or throws a [FormatException] saying
  /// what is wrong -- what an app sending one is told.
  static MapShape parse(Object? value) {
    if (value is! Map) {
      throw const FormatException(
          'A shape is an object: {"node": [x, y]} or {"outline": [[x, y], ...]}.');
    }
    final known = {'node', 'size', 'outline', 'smooth', 'border', 'fill', 'label'};
    final unknown = value.keys.where((k) => !known.contains(k)).toList();
    if (unknown.isNotEmpty) {
      throw FormatException('A shape has no "${unknown.first}"; it takes '
          '${known.map((k) => '"$k"').join(', ')}.');
    }
    final hasNode = value.containsKey('node');
    final hasOutline = value.containsKey('outline');
    if (hasNode == hasOutline) {
      throw const FormatException('A shape is either a "node" or an "outline".');
    }
    final border = value['border'] == null ? null : _color(value['border'], 'border');
    final fill = _fill(value['fill']);
    final label = value['label'] == null ? null : _point(value['label'], 'label');
    if (hasNode) {
      if (value.containsKey('smooth')) {
        throw const FormatException('"smooth" is for an outline; a node is a circle.');
      }
      final size = value['size'] == null ? defaultNodeSize : _number(value['size'], 'size');
      if (size <= 0) throw const FormatException('A node\'s "size" must be above 0.');
      final shape = MapShape.node(
        _point(value['node'], 'node'),
        size: size,
        border: border,
        fill: fill,
        label: label,
      );
      return shape;
    }
    if (value.containsKey('size')) {
      throw const FormatException('"size" is for a node; an outline is as big as its points.');
    }
    final raw = value['outline'];
    if (raw is! List || raw.length < 3) {
      throw const FormatException('An outline needs at least 3 points: [[x, y], ...].');
    }
    if (raw.length > maxPoints) {
      throw const FormatException('An outline can have at most $maxPoints points.');
    }
    final smooth = value['smooth'];
    if (smooth != null && smooth is! bool) {
      throw const FormatException('"smooth" is true or false.');
    }
    final points = [
      for (var i = 0; i < raw.length; i++) _point(raw[i], 'outline point ${i + 1}'),
    ];
    if (_area(points).abs() < 1e-9) {
      throw const FormatException('An outline must enclose something: its points are all on a line.');
    }
    return MapShape.outline(
      points,
      smooth: smooth == true,
      border: border,
      fill: fill,
      label: label,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MapShape && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}

double _number(Object? value, String what) {
  if (value is! num || !value.isFinite) {
    throw FormatException('"$what" must be a number.');
  }
  if (value.abs() > MapShape.maxCoordinate) {
    throw FormatException('"$what" is too far out: keep numbers within '
        '${MapShape.maxCoordinate.toStringAsFixed(0)}.');
  }
  return value.toDouble();
}

MapPoint _point(Object? value, String what) {
  if (value is! List || value.length != 2) {
    throw FormatException('"$what" is a point: [x, y].');
  }
  return MapPoint(_number(value[0], what), _number(value[1], what));
}

int _color(Object? value, String what) {
  final argb = value is String ? mapColorFromHex(value) : null;
  if (argb == null) {
    throw FormatException('"$what" is a colour like "#3A7BD5" (or "#803A7BD5" with alpha).');
  }
  return argb;
}

MapFill _fill(Object? value) => switch (value) {
      null || 'auto' => MapFill.auto,
      'picture' => MapFill.picture,
      'none' => MapFill.none,
      final String hex when mapColorFromHex(hex) != null =>
        MapColorFill(mapColorFromHex(hex)!),
      _ => throw const FormatException(
          '"fill" is "auto", "picture", "none" or a colour like "#3A7BD5".'),
    };

/// `#RRGGBB` or `#AARRGGBB` as ARGB; null for anything else.
int? mapColorFromHex(String hex) {
  final m = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').firstMatch(hex.trim());
  if (m == null) return null;
  final digits = m.group(1)!;
  final value = int.parse(digits, radix: 16);
  return digits.length == 6 ? 0xFF000000 | value : value;
}

/// ARGB as `#RRGGBB`, or `#AARRGGBB` when it is not opaque.
String mapColorToHex(int argb) {
  final alpha = (argb >> 24) & 0xFF;
  final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
  return alpha == 0xFF
      ? '#$rgb'
      : '#${alpha.toRadixString(16).padLeft(2, '0').toUpperCase()}$rgb';
}

double _area(List<MapPoint> points) {
  var sum = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    sum += a.x * b.y - b.x * a.y;
  }
  return sum / 2;
}

MapPoint _centroid(List<MapPoint> points) {
  final area = _area(points);
  if (area.abs() < 1e-9) {
    final x = points.fold(0.0, (n, p) => n + p.x) / points.length;
    final y = points.fold(0.0, (n, p) => n + p.y) / points.length;
    return MapPoint(x, y);
  }
  var cx = 0.0;
  var cy = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    final cross = a.x * b.y - b.x * a.y;
    cx += (a.x + b.x) * cross;
    cy += (a.y + b.y) * cross;
  }
  return MapPoint(cx / (6 * area), cy / (6 * area));
}

/// A way between two places on a map.
class PartLinkRow {
  const PartLinkRow({
    required this.fromPartId,
    required this.toPartId,
    this.label,
    this.style = 'solid',
    this.oneWay = false,
  });

  final int fromPartId;
  final int toPartId;
  final String? label;

  /// `solid` or `dashed`.
  final String style;
  final bool oneWay;

  bool get dashed => style == 'dashed';

  bool joins(int a, int b) =>
      (fromPartId == a && toPartId == b) || (fromPartId == b && toPartId == a);
}

/// A place drawn on a map.
class MapRegion {
  const MapRegion({
    required this.partId,
    required this.name,
    required this.kind,
    required this.shape,
    required this.cells,
    this.imagePath,
    this.entersMap = false,
  });

  final int partId;
  final String name;
  final String kind;
  final MapShape shape;

  /// Its songs and those of every part inside it, as indexes into
  /// [MapLayout.tracks].
  final List<int> cells;
  final String? imagePath;

  /// Whether it has a map of its own -- places inside it are drawn -- which
  /// going into it shows, rather than its songs.
  final bool entersMap;
}

/// One map: the places drawn inside one part (or at the franchise's top),
/// and the ways between them.
class MapLevel {
  const MapLevel({
    required this.partId,
    required this.name,
    required this.regions,
    required this.links,
    this.kind,
    this.imagePath,
  });

  /// The part the places are inside; null for the franchise's top.
  final int? partId;
  final String name;
  final String? kind;
  final String? imagePath;

  /// In drawing order: later ones over earlier ones.
  final List<MapRegion> regions;
  final List<PartLinkRow> links;

  /// The box around everything on it: (left, top, right, bottom).
  (double, double, double, double) get bounds {
    var (l, t, r, b) = (double.infinity, double.infinity, -double.infinity, -double.infinity);
    for (final region in regions) {
      final (rl, rt, rr, rb) = region.shape.bounds;
      l = math.min(l, rl);
      t = math.min(t, rt);
      r = math.max(r, rr);
      b = math.max(b, rb);
    }
    return (l, t, r, b);
  }

  MapRegion? region(int partId) {
    for (final r in regions) {
      if (r.partId == partId) return r;
    }
    return null;
  }
}

/// What the songs on no place are opened as.
String get notOnMapTitle => tr('Not on the map');

/// A franchise's songs laid out on its maps.
class MapLayout implements BoardLayout {
  const MapLayout({
    required this.tracks,
    required this.roles,
    required this.levels,
    required this.stops,
    required this.owners,
    required this.restStart,
  });

  static const empty = MapLayout(
    tracks: [],
    roles: [],
    levels: [],
    stops: {},
    owners: [],
    restStart: 0,
  );

  /// Every place's songs one after another -- a place's own, then those of
  /// the places inside it, so a song is in here once for each map it is
  /// on -- then the songs on no place.
  @override
  final List<TrackRow> tracks;
  @override
  final List<String?> roles;

  /// Every map, the top ones first, in the order of the franchise's parts.
  final List<MapLevel> levels;

  /// The songs of each place and each part a map is inside, by part id.
  final Map<int, List<int>> stops;

  /// Which stop each of [tracks] belongs to: what playing it goes on with.
  final List<int> owners;

  /// Where in [tracks] the songs on no place begin.
  final int restStart;

  static const restId = -1;

  @override
  bool get isEmpty => levels.isEmpty;

  /// The maps shown first: the franchise's top, and maps inside parts that
  /// are not themselves drawn anywhere (so nothing leads into them).
  List<MapLevel> get roots => [
        for (final level in levels)
          if (level.partId == null || regionOf(level.partId!) == null) level,
      ];

  /// The map inside [partId], when places in it are drawn.
  MapLevel? levelOf(int partId) {
    for (final level in levels) {
      if (level.partId == partId) return level;
    }
    return null;
  }

  /// The place [partId] as drawn on its parent's map.
  MapRegion? regionOf(int partId) {
    for (final level in levels) {
      final found = level.region(partId);
      if (found != null) return found;
    }
    return null;
  }

  /// The map [partId] is drawn on.
  MapLevel? mapHolding(int partId) {
    for (final level in levels) {
      if (level.region(partId) != null) return level;
    }
    return null;
  }

  /// The maps one goes through from a top map to the one inside [partId],
  /// that one last; empty when there is no such map.
  List<MapLevel> trailTo(int partId) {
    final out = <MapLevel>[];
    MapLevel? level = levelOf(partId);
    final seen = <int?>{};
    while (level != null && seen.add(level.partId)) {
      out.insert(0, level);
      final id = level.partId;
      level = id == null ? null : mapHolding(id);
    }
    return out;
  }

  @override
  List<int>? cellsOf(int id) {
    if (id == restId) {
      return restStart >= tracks.length
          ? null
          : [for (var i = restStart; i < tracks.length; i++) i];
    }
    return stops[id];
  }

  /// The place the song at [index] was played from, its songs from there.
  @override
  List<int> queueFor(int index) =>
      cellsOf(owners[index]) ?? [for (var i = 0; i < tracks.length; i++) i];
}

/// Lays a franchise's songs out on the maps its parts draw: each parent whose
/// parts have a shape is a map of them, and the ways between them are drawn
/// where both ends are on it. A place holds its own songs and those of every
/// part inside it; going into it shows the map inside it, when it has one,
/// or its songs. The franchise's songs in no place close the list.
MapLayout buildMap({
  required List<PartRow> parts,
  required List<PartTrackRow> memberships,
  required List<TrackRow> tracks,
  List<PartLinkRow> links = const [],
}) {
  final shapes = <int, MapShape>{
    for (final p in parts)
      p.id: ?MapShape.tryDecode(p.mapShape),
  };
  if (shapes.isEmpty) return MapLayout.empty;
  final byId = {for (final t in tracks) t.id: t};
  final partById = {for (final p in parts) p.id: p};
  final children = <int?, List<PartRow>>{};
  for (final part in parts) {
    final parent = partById.containsKey(part.parentId) ? part.parentId : null;
    children.putIfAbsent(parent, () => []).add(part);
  }
  for (final list in children.values) {
    list.sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
  }
  final members = <int, List<PartTrackRow>>{};
  for (final m in memberships) {
    if (byId.containsKey(m.trackId)) members.putIfAbsent(m.partId, () => []).add(m);
  }
  for (final list in members.values) {
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }

  bool isMap(int? parent) =>
      (children[parent] ?? const <PartRow>[]).any((p) => shapes.containsKey(p.id));

  /// A part's songs and those of every part inside it, each once.
  List<PartTrackRow> songsOf(int partId) {
    final out = <PartTrackRow>[];
    final had = <int>{};
    final visited = <int>{};
    void collect(int id) {
      if (!visited.add(id)) return;
      for (final m in members[id] ?? const <PartTrackRow>[]) {
        if (had.add(m.trackId)) out.add(m);
      }
      for (final kid in children[id] ?? const <PartRow>[]) {
        collect(kid.id);
      }
    }

    collect(partId);
    return out;
  }

  final outTracks = <TrackRow>[];
  final outRoles = <String?>[];
  final owners = <int>[];
  final stops = <int, List<int>>{};
  final placed = <int>{};
  List<int> stop(int partId) => stops.putIfAbsent(partId, () {
        final cells = <int>[];
        for (final m in songsOf(partId)) {
          cells.add(outTracks.length);
          outTracks.add(byId[m.trackId]!);
          outRoles.add(m.role);
          owners.add(partId);
          placed.add(m.trackId);
        }
        return cells;
      });

  final levels = <MapLevel>[];
  final seen = <int>{};
  void walk(int? parent) {
    final kids = children[parent] ?? const <PartRow>[];
    if (isMap(parent)) {
      final owner = partById[parent];
      if (parent != null) stop(parent);
      final regions = <MapRegion>[
        for (final kid in kids)
          if (shapes[kid.id] case final shape?)
            MapRegion(
              partId: kid.id,
              name: kid.name,
              kind: kid.kind,
              shape: shape,
              cells: stop(kid.id),
              imagePath: kid.imagePath,
              entersMap: isMap(kid.id),
            ),
      ];
      final ids = {for (final r in regions) r.partId};
      levels.add(MapLevel(
        partId: parent,
        name: owner?.name ?? '',
        kind: owner?.kind,
        imagePath: owner?.imagePath,
        regions: regions,
        links: [
          for (final link in links)
            if (link.fromPartId != link.toPartId &&
                ids.contains(link.fromPartId) &&
                ids.contains(link.toPartId))
              link,
        ],
      ));
    }
    for (final kid in kids) {
      if (seen.add(kid.id)) walk(kid.id);
    }
  }

  walk(null);

  final restStart = outTracks.length;
  for (final t in tracks) {
    if (!placed.contains(t.id)) {
      outTracks.add(t);
      outRoles.add(null);
      owners.add(MapLayout.restId);
    }
  }
  return MapLayout(
    tracks: outTracks,
    roles: outRoles,
    levels: levels,
    stops: stops,
    owners: owners,
    restStart: restStart,
  );
}
