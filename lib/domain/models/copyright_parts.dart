import 'library_views.dart';

/// How a copyright page lists its songs.
enum CopyrightTrackView {
  /// One list, sorted as chosen.
  tracks,

  /// Under the franchise's parts.
  chapters,

  /// Each song beside its other versions.
  versions,

  /// Under each thread: the families heard through the soundtrack.
  threads,

  /// Along the franchise's Path: a climb, a descent, its forks and side
  /// branches.
  path,
}

/// One part of a franchise's structure: a game, a season, an act, a region.
class PartRow {
  const PartRow({
    required this.id,
    required this.copyrightId,
    required this.name,
    this.parentId,
    this.kind = 'part',
    this.sortOrder = 0,
    this.releaseDate,
    this.notes,
    this.source = 'user',
    this.height,
    this.branchOf,
    this.imageId,
    this.imagePath,
  });

  final int id;
  final int copyrightId;
  final int? parentId;

  /// An open word: `game`, `season`, `act`, `region`... See [partKindLabel].
  final String kind;
  final String name;
  final int sortOrder;

  /// `2013`, `2013-04` or `2013-04-05`.
  final String? releaseDate;
  final String? notes;

  /// `user`, or `auto` for a part a rule suggested.
  final String source;

  /// Where it sits on the Path, higher numbers higher up; null for off it.
  /// See [buildPath].
  final double? height;

  /// The part a side path leaves the Path from, when this is one.
  final int? branchOf;

  /// A picture of the place, shown behind its tile on the Path.
  final int? imageId;
  final String? imagePath;

  /// This part as if it were at the top: for laying out one part on its own.
  PartRow asTop() => PartRow(
        id: id,
        copyrightId: copyrightId,
        name: name,
        kind: kind,
        sortOrder: sortOrder,
        releaseDate: releaseDate,
        notes: notes,
        source: source,
        height: height,
        branchOf: branchOf,
        imageId: imageId,
        imagePath: imagePath,
      );
}

/// A song's place in a part.
class PartTrackRow {
  const PartTrackRow({
    required this.partId,
    required this.trackId,
    this.role,
    this.sortOrder = 0,
    this.note,
  });

  final int partId;
  final int trackId;

  /// An open word: `opening`, `boss`, `area`...
  final String? role;
  final int sortOrder;
  final String? note;
}

/// The words a kind or a role is shown as: `final boss` -> "Final boss",
/// `dlc` -> "DLC".
String partKindLabel(String word) {
  final text = word.trim().replaceAll(RegExp(r'[_-]+'), ' ');
  if (text.isEmpty) return text;
  return [
    for (final (i, w) in text.split(' ').indexed)
      _acronyms.contains(w.toLowerCase())
          ? w.toUpperCase()
          : i == 0
              ? w[0].toUpperCase() + w.substring(1)
              : w,
  ].join(' ');
}

/// Kind and role words that are initials, so are shown in capitals.
const _acronyms = {'dlc', 'ost', 'ova', 'ona', 'ep', 'op', 'ed', 'bgm'};

/// A heading in a franchise's Chapters view.
class ChapterHeading {
  const ChapterHeading({
    required this.start,
    required this.title,
    required this.trackCount,
    this.depth = 0,
    this.kind,
    this.releaseDate,
    this.partId,
  });

  /// Index into [Chapters.tracks] of the first song under it (its own, not
  /// its sub-parts'); equal to the next heading's when it has none of its own.
  final int start;
  final String title;

  /// Every song under it, its sub-parts' included.
  final int trackCount;

  /// 0 at the top, 1 inside a top-level part, and so on.
  final int depth;
  final String? kind;
  final String? releaseDate;

  /// Null for the "Not placed" group.
  final int? partId;
}

/// A franchise's songs, arranged by its parts.
class Chapters {
  const Chapters({
    required this.tracks,
    required this.roles,
    required this.headings,
  });

  static const empty = Chapters(tracks: [], roles: [], headings: []);

  /// In reading order, which is also play order. A song in two parts is in
  /// here twice.
  final List<TrackRow> tracks;

  /// What each of [tracks] is in its part, when said: aligned with it.
  final List<String?> roles;
  final List<ChapterHeading> headings;

  bool get isEmpty => headings.isEmpty;
}

/// What [ChapterHeading.title] says for the songs in no part.
const notPlacedTitle = 'Not placed';

/// Lays [tracks] -- a franchise's songs, in the order the leftovers should
/// keep -- out under [parts].
///
/// Siblings go by their order, then by when they were made. A part with no
/// songs anywhere under it is left out: a heading over nothing reads as a
/// mistake. Memberships of songs that are no longer the franchise's are
/// skipped, and the franchise's songs in no part at all close the list under
/// "Not placed", so the view still shows everything [tracks] holds.
Chapters buildChapters({
  required List<PartRow> parts,
  required List<PartTrackRow> memberships,
  required List<TrackRow> tracks,
}) {
  if (parts.isEmpty) return Chapters.empty;
  final byId = {for (final t in tracks) t.id: t};
  final children = <int?, List<PartRow>>{};
  for (final part in parts) {
    children.putIfAbsent(part.parentId, () => []).add(part);
  }
  // A parent that is not one of these (shouldn't happen): treat as the top.
  final known = {for (final p in parts) p.id};
  for (final part in parts) {
    if (part.parentId != null && !known.contains(part.parentId)) {
      children[part.parentId]!.remove(part);
      children.putIfAbsent(null, () => []).add(part);
    }
  }
  for (final list in children.values) {
    list.sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
  }
  final members = <int, List<PartTrackRow>>{};
  for (final m in memberships) {
    if (byId.containsKey(m.trackId)) {
      members.putIfAbsent(m.partId, () => []).add(m);
    }
  }
  for (final list in members.values) {
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }

  final total = <int, int>{};
  int count(PartRow part, Set<int> seen) {
    if (!seen.add(part.id)) return 0; // a loop: count it once
    var n = members[part.id]?.length ?? 0;
    for (final child in children[part.id] ?? const <PartRow>[]) {
      n += count(child, seen);
    }
    return total[part.id] = n;
  }

  for (final top in children[null] ?? const <PartRow>[]) {
    count(top, {});
  }

  final outTracks = <TrackRow>[];
  final outRoles = <String?>[];
  final headings = <ChapterHeading>[];
  final placed = <int>{};
  void walk(PartRow part, int depth, Set<int> seen) {
    if (!seen.add(part.id) || (total[part.id] ?? 0) == 0) return;
    headings.add(ChapterHeading(
      start: outTracks.length,
      title: part.name,
      trackCount: total[part.id]!,
      depth: depth,
      kind: part.kind,
      releaseDate: part.releaseDate,
      partId: part.id,
    ));
    for (final m in members[part.id] ?? const <PartTrackRow>[]) {
      outTracks.add(byId[m.trackId]!);
      outRoles.add(m.role);
      placed.add(m.trackId);
    }
    for (final child in children[part.id] ?? const <PartRow>[]) {
      walk(child, depth + 1, seen);
    }
  }

  final seen = <int>{};
  for (final top in children[null] ?? const <PartRow>[]) {
    walk(top, 0, seen);
  }
  final rest = [for (final t in tracks) if (!placed.contains(t.id)) t];
  if (rest.isNotEmpty) {
    headings.add(ChapterHeading(
      start: outTracks.length,
      title: notPlacedTitle,
      trackCount: rest.length,
    ));
    outTracks.addAll(rest);
    outRoles.addAll(List.filled(rest.length, null));
  }
  return Chapters(tracks: outTracks, roles: outRoles, headings: headings);
}

/// What the Path view lists the songs on no part of the Path under.
const notOnPathTitle = 'Not on the path';

/// One stop on a [PathTrail]: a part and the songs in it and under it.
class PathNode {
  const PathNode({
    required this.partId,
    required this.name,
    required this.kind,
    required this.height,
    required this.cells,
    this.branchOf,
    this.branchOfName,
    this.imagePath,
  });

  final int partId;
  final String name;
  final String kind;
  final double height;

  /// Indexes into [PathLayout.tracks], in play order.
  final List<int> cells;

  /// The part this side branch leaves the Path from; null for a stop on the
  /// Path itself.
  final int? branchOf;
  final String? branchOfName;

  /// The place's own picture, when it has one; its tile falls back to its
  /// songs' cover.
  final String? imagePath;

  bool get isBranch => branchOf != null;
}

/// A step along a trail: one stop, two or more side by side at the same
/// height (a fork: one or the other), or a side branch.
class PathStep {
  const PathStep(this.nodes);

  final List<PathNode> nodes;

  bool get isBranch => nodes.first.isBranch;
  bool get isFork => nodes.length > 1;
}

/// The parts on the Path that share a parent: one climb or one descent.
class PathTrail {
  const PathTrail({
    required this.steps,
    required this.goesUp,
    required this.trackCount,
    this.partId,
    this.name,
    this.kind,
    this.imagePath,
  });

  /// As drawn, top of the screen first: a climb's summit, a descent's start.
  final List<PathStep> steps;

  /// A climb, drawn from the bottom up; a descent (or a road with no
  /// heights to speak of) reads from the top down.
  final bool goesUp;
  final int trackCount;

  /// The part the trail's stops are inside; null for the franchise's top.
  final int? partId;
  final String? name;
  final String? kind;

  /// The picture of the part the trail is inside.
  final String? imagePath;

  int get stopCount => steps.fold(0, (n, s) => n + s.nodes.length);
}

/// A franchise's songs laid along its Path.
class PathLayout {
  const PathLayout({
    required this.tracks,
    required this.roles,
    required this.trails,
    required this.restStart,
  });

  static const empty = PathLayout(tracks: [], roles: [], trails: [], restStart: 0);

  /// In travel order -- each trail from its start, a climb from the bottom --
  /// which is what plays; then the songs on no stop. A song on two stops is
  /// in here twice.
  final List<TrackRow> tracks;

  /// What each of [tracks] is in its part, when said: aligned with it.
  final List<String?> roles;
  final List<PathTrail> trails;

  /// Where in [tracks] the songs on no stop begin.
  final int restStart;

  bool get isEmpty => trails.isEmpty;

  /// What the songs on no stop are opened as: a stop of their own, at the
  /// foot of the Path.
  static const restId = -1;

  /// The songs on no stop, as a stop to open ([restId]); null when every
  /// song is on one.
  PathNode? get rest => restStart >= tracks.length
      ? null
      : PathNode(
          partId: restId,
          name: notOnPathTitle,
          kind: 'part',
          height: 0,
          cells: [for (var i = restStart; i < tracks.length; i++) i],
        );

  /// Every stop, side branches and forks' alternatives included.
  Iterable<PathNode> get nodes => [
        for (final trail in trails)
          for (final step in trail.steps) ...step.nodes,
      ];

  /// The stop [partId] -- or the songs on no stop, for [restId] -- or null
  /// when it is not on the Path (any more).
  PathNode? node(int partId) {
    if (partId == restId) return rest;
    for (final node in nodes) {
      if (node.partId == partId) return node;
    }
    return null;
  }

  /// The trail holding the stop [partId].
  PathTrail? trailOf(int partId) {
    for (final trail in trails) {
      for (final step in trail.steps) {
        if (step.nodes.any((n) => n.partId == partId)) return trail;
      }
    }
    return null;
  }

  /// Indexes into [tracks] in the order they are drawn.
  List<int> get drawnOrder => [
        for (final trail in trails)
          for (final step in trail.steps)
            for (final node in step.nodes) ...node.cells,
        for (var i = restStart; i < tracks.length; i++) i,
      ];
}

/// Lays [tracks] -- a franchise's songs, in the order the leftovers keep --
/// along the parts of [parts] that have a height.
///
/// The parts with a height and one parent make a trail. It climbs when its
/// heights add up above zero, and is travelled -- and played -- from its
/// lowest stop up; otherwise from its highest down. Parts at one height are
/// a fork, side by side; a part that is a branch of another is a side path,
/// drawn off the trail at its own height. A stop holds its own songs and
/// those of the parts inside it, unless they are on a trail of their own. A
/// stop with no songs is left out, and a trail of none. The franchise's
/// songs on no stop close the list, in [tracks]' order.
PathLayout buildPath({
  required List<PartRow> parts,
  required List<PartTrackRow> memberships,
  required List<TrackRow> tracks,
}) {
  if (!parts.any((p) => p.height != null)) return PathLayout.empty;
  final byId = {for (final t in tracks) t.id: t};
  final partById = {for (final p in parts) p.id: p};
  final children = <int?, List<PartRow>>{};
  for (final part in parts) {
    final parent = partById.containsKey(part.parentId) ? part.parentId : null;
    children.putIfAbsent(parent, () => []).add(part);
  }
  int bySiblingOrder(PartRow a, PartRow b) {
    final order = a.sortOrder.compareTo(b.sortOrder);
    return order != 0 ? order : a.id.compareTo(b.id);
  }

  for (final list in children.values) {
    list.sort(bySiblingOrder);
  }
  final members = <int, List<PartTrackRow>>{};
  for (final m in memberships) {
    if (byId.containsKey(m.trackId)) {
      members.putIfAbsent(m.partId, () => []).add(m);
    }
  }
  for (final list in members.values) {
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }

  // Trails in the order their parents come in the tree, the top first.
  final trailParents = <int?>[];
  final seen = <int>{};
  void walk(int? parent) {
    final kids = children[parent] ?? const <PartRow>[];
    if (kids.any((p) => p.height != null)) trailParents.add(parent);
    for (final kid in kids) {
      if (seen.add(kid.id)) walk(kid.id);
    }
  }

  walk(null);

  /// A stop's songs: its own, then those of the parts inside it that are
  /// not on a trail of their own, each once.
  List<PartTrackRow> songsOf(PartRow stop) {
    final out = <PartTrackRow>[];
    final had = <int>{};
    final visited = <int>{};
    void collect(PartRow part) {
      if (!visited.add(part.id)) return;
      for (final m in members[part.id] ?? const <PartTrackRow>[]) {
        if (had.add(m.trackId)) out.add(m);
      }
      final kids = children[part.id] ?? const <PartRow>[];
      if (kids.any((p) => p.height != null)) return;
      for (final kid in kids) {
        collect(kid);
      }
    }

    collect(stop);
    return out;
  }

  final outTracks = <TrackRow>[];
  final outRoles = <String?>[];
  final trails = <PathTrail>[];
  final placed = <int>{};
  for (final parent in trailParents) {
    final stops = [
      for (final p in children[parent]!)
        if (p.height != null) p,
    ];
    final songs = {for (final s in stops) s.id: songsOf(s)};
    stops.removeWhere((s) => songs[s.id]!.isEmpty);
    if (stops.isEmpty) continue;
    final goesUp = stops.fold<double>(0, (n, s) => n + s.height!) > 0;

    // Travel order: from the start, a side branch after the stops at its
    // height, siblings by their order.
    stops.sort((a, b) {
      final ha = goesUp ? a.height! : -a.height!;
      final hb = goesUp ? b.height! : -b.height!;
      final h = ha.compareTo(hb);
      if (h != 0) return h;
      final branch = (a.branchOf != null ? 1 : 0) - (b.branchOf != null ? 1 : 0);
      return branch != 0 ? branch : bySiblingOrder(a, b);
    });
    final travel = <PathStep>[];
    var trackCount = 0;
    for (final stop in stops) {
      final cells = <int>[];
      for (final m in songs[stop.id]!) {
        cells.add(outTracks.length);
        outTracks.add(byId[m.trackId]!);
        outRoles.add(m.role);
        placed.add(m.trackId);
      }
      trackCount += cells.length;
      final node = PathNode(
        partId: stop.id,
        name: stop.name,
        kind: stop.kind,
        height: stop.height!,
        cells: cells,
        branchOf: stop.branchOf,
        branchOfName: partById[stop.branchOf]?.name,
        imagePath: stop.imagePath,
      );
      final last = travel.isEmpty ? null : travel.last;
      if (!node.isBranch &&
          last != null &&
          !last.isBranch &&
          last.nodes.first.height == node.height) {
        last.nodes.add(node);
      } else {
        travel.add(PathStep([node]));
      }
    }
    final parentPart = partById[parent];
    trails.add(PathTrail(
      steps: goesUp ? travel.reversed.toList() : travel,
      goesUp: goesUp,
      trackCount: trackCount,
      partId: parent,
      name: parentPart?.name,
      kind: parentPart?.kind,
      imagePath: parentPart?.imagePath,
    ));
  }
  if (trails.isEmpty) return PathLayout.empty;

  final restStart = outTracks.length;
  for (final t in tracks) {
    if (!placed.contains(t.id)) {
      outTracks.add(t);
      outRoles.add(null);
    }
  }
  return PathLayout(
    tracks: outTracks,
    roles: outRoles,
    trails: trails,
    restStart: restStart,
  );
}
