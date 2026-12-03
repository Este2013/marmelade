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
