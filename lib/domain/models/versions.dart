import '../text/normalize.dart';
import 'copyright_parts.dart';
import 'library_views.dart';

/// A group of songs that are versions of one another.
///
/// `kind` is `versions` for a song and its instrumental, remixes and other
/// releases -- what a song's page lists as its other versions -- or `thread`
/// for a looser family heard through a soundtrack. Any other word is kept as
/// it is.
class VersionGroupRow {
  const VersionGroupRow({
    required this.id,
    required this.name,
    this.kind = versionsKind,
    this.notes,
    this.source = 'user',
  });

  final int id;
  final String kind;
  final String name;
  final String? notes;
  final String source;
}

/// A song in a [VersionGroupRow], and which version it is. A null [variant]
/// is the original.
class VersionMemberRow {
  const VersionMemberRow({
    required this.groupId,
    required this.trackId,
    this.variant,
    this.sortOrder = 0,
    this.note,
  });

  final int groupId;
  final int trackId;
  final String? variant;
  final int sortOrder;
  final String? note;
}

const versionsKind = 'versions';

/// What the original is called where versions are listed side by side.
const originalLabel = 'Original';

// ------------------------------------------------------------------ titles

/// A title read for the version in it: "Alicia (Music Box)" is the song
/// "Alicia", in its music-box version.
class VersionTitle {
  const VersionTitle({
    required this.base,
    required this.key,
    this.variant,
    this.saysOriginal = false,
  });

  /// The title without the version: "Alicia".
  final String base;

  /// [base] folded for matching.
  final String key;

  /// The version, tidied: "Music Box", "Instrumental", "Kubbi Remix". Null
  /// when the title names none.
  final String? variant;

  /// The title says outright that it is the original: "(Original Mix)".
  final bool saysOriginal;
}

const _zeroWidth = '​‌‍﻿';

/// Words a version's label ends with: "Kubbi Remix", "Long Version".
final _endsLikeAVersion = RegExp(
  r'(remix|rmx|mix|version|ver\.?|edit|remaster(ed)?|instrumental|inst\.?|'
  r'off ?vocal|オフボーカル|karaoke|music box|piano|acoustic|demo|filtered|'
  r'slowed|reverb|vip|tv size|extended|short|reprise|bonus|orchestral)$',
  caseSensitive: false,
);

/// ...or starts with: "Live at O2 Academy Brixton".
final _startsLikeAVersion =
    RegExp(r'^(live|instrumental|acoustic)\b', caseSensitive: false);

/// Said alongside a title without making it another version, and part of its
/// name.
final _decoration = RegExp(
  r'^(feat\.?\s.*|ft\.?\s.*|featuring\s.*|w/\s.*)$',
  caseSensitive: false,
);

/// Said alongside a title, and not part of its name.
final _bonus = RegExp(r'^bonus( track)?$', caseSensitive: false);

final _original = RegExp(
  r'^original( mix| version| ver\.?)?$',
  caseSensitive: false,
);

final _instrumental = RegExp(
  r'^(inst\.?|instrumental( ver\.?| version| mix)?|off ?vocal( ver\.?| version)?|'
  r'オフボーカル|karaoke( ver\.?| version)?)$',
  caseSensitive: false,
);

const _opens = {')': '(', ']': '[', '）': '（', '】': '【'};

/// Reads [title] for a version named at its end, in brackets or after a dash:
/// "Aftersnow(Instrumental Ver.)", "Mango Mesa - Relics of the Past Mix",
/// "Knight of Firmament (Instrumental) [Bonus Track]". Anything else at the
/// end -- "(1-1)", "(feat. nicamoq)" -- is part of the song's name, though a
/// "feat." does not stop a version before it from being read.
VersionTitle parseVersionTitle(String title) {
  var rest = title.replaceAll(RegExp('[$_zeroWidth]'), '').trim();
  final labels = <String>[];
  var saysOriginal = false;
  // What was peeled off but belongs to the name, put back if nothing after it
  // turns out to be a version.
  var kept = '';

  while (rest.isNotEmpty) {
    final (head, inner) = _lastSegment(rest);
    if (head == null || head.trim().isEmpty) break;
    final text = inner!.trim();
    if (_bonus.hasMatch(text)) {
      // Where it was on the release, not what it is.
      rest = head.trimRight() + kept;
      kept = '';
      continue;
    }
    if (_decoration.hasMatch(text)) {
      kept = rest.substring(head.trimRight().length) + kept;
      rest = head.trimRight();
      continue;
    }
    final label = text.contains(': ') ? text.substring(text.lastIndexOf(': ') + 2).trim() : text;
    if (_original.hasMatch(label)) {
      saysOriginal = true;
    } else if (_endsLikeAVersion.hasMatch(label) || _startsLikeAVersion.hasMatch(label)) {
      labels.insert(0, normalizeVariant(label));
    } else {
      break;
    }
    rest = head.trimRight();
    kept = '';
  }

  final base = (rest + kept).trim();
  return VersionTitle(
    base: base,
    key: compactKey(base),
    variant: labels.isEmpty ? null : labels.join(', '),
    saysOriginal: saysOriginal,
  );
}

/// The title before its last bracketed or dashed segment, and that segment's
/// text; (null, null) when it ends in neither.
(String?, String?) _lastSegment(String text) {
  final last = text[text.length - 1];
  final open = _opens[last];
  if (open != null) {
    var depth = 0;
    for (var i = text.length - 1; i >= 0; i--) {
      final ch = text[i];
      if (ch == last) depth++;
      if (ch == open) {
        depth--;
        if (depth == 0) return (text.substring(0, i), text.substring(i + 1, text.length - 1));
      }
    }
    return (null, null);
  }
  final dash = RegExp(r'\s[-–—]\s').allMatches(text).lastOrNull;
  if (dash == null) return (null, null);
  return (text.substring(0, dash.start), text.substring(dash.end));
}

/// A version's label tidied for showing and comparing: every kind of
/// instrumental is "Instrumental", "ver." is "version", and an all-lower-case
/// label gets a capital.
String normalizeVariant(String raw) {
  var label = raw.replaceAll(RegExp('[$_zeroWidth]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (_instrumental.hasMatch(label)) return 'Instrumental';
  // "Short ver." is "Short Version": in the case of the word before it.
  label = label.replaceAllMapped(RegExp(r'(\S+\s+)?\b([vV])er\.?$'), (m) {
    final before = m[1] ?? '';
    final lead = before.isEmpty ? m[2]! : before[0];
    final upper = lead != lead.toLowerCase() || (lead == lead.toLowerCase() && lead == lead.toUpperCase() && m[2] == 'V');
    return '$before${upper ? 'V' : 'v'}ersion';
  });
  if (label.isNotEmpty && label == label.toLowerCase()) {
    label = label[0].toUpperCase() + label.substring(1);
  }
  return label;
}

// -------------------------------------------------------------- suggestions

/// A song as the suggestions see it.
class VersionCandidate {
  const VersionCandidate({
    required this.id,
    required this.title,
    this.albumId,
    this.artistIds = const {},
    this.durationMs = 0,
    this.groupId,
  });

  final int id;
  final String title;
  final int? albumId;

  /// Everyone credited on it or on its album.
  final Set<int> artistIds;
  final int durationMs;

  /// The `versions` group it is in already, if any.
  final int? groupId;
}

/// Songs that look like versions of one another, and which version each is.
class VersionSuggestion {
  const VersionSuggestion({
    required this.name,
    required this.members,
    this.groupId,
  });

  /// The group to add [members] to; null for a new one.
  final int? groupId;
  final String name;

  /// (track id, version) -- a null version is the original.
  final List<(int, String?)> members;
}

/// Finds songs whose titles say they are versions of the same song.
///
/// Two songs are versions of each other when their titles match once the
/// version is read off ("Alicia" and "Alicia (Music Box)") and they share an
/// album or someone credited -- five different songs called "Aurora" are five
/// songs. Two that both name no version are the same song released twice only
/// if they also last about as long: a short edit on a "best of" is not the
/// album cut.
///
/// A song already in a group is not suggested again, except to bring the
/// rest of its family into that group. A family spread over two groups is
/// left to a person.
List<VersionSuggestion> suggestVersions(List<VersionCandidate> candidates) {
  final read = {for (final c in candidates) c.id: parseVersionTitle(c.title)};
  final byKey = <String, List<VersionCandidate>>{};
  for (final c in candidates) {
    final key = read[c.id]!.key;
    if (key.isEmpty) continue;
    byKey.putIfAbsent(key, () => []).add(c);
  }

  final out = <VersionSuggestion>[];
  for (final family in byKey.values) {
    if (family.length < 2) continue;
    final parent = {for (final c in family) c.id: c.id};
    int find(int id) {
      while (parent[id] != id) {
        id = parent[id] = parent[parent[id]!]!;
      }
      return id;
    }

    for (var i = 0; i < family.length; i++) {
      for (var j = i + 1; j < family.length; j++) {
        if (_related(family[i], family[j], read)) {
          parent[find(family[i].id)] = find(family[j].id);
        }
      }
    }
    final components = <int, List<VersionCandidate>>{};
    for (final c in family) {
      components.putIfAbsent(find(c.id), () => []).add(c);
    }

    for (final members in components.values) {
      if (members.length < 2) continue;
      final groups = {for (final m in members) ?m.groupId};
      if (groups.length > 1) continue;
      final fresh = [for (final m in members) if (m.groupId == null) m];
      if (fresh.isEmpty) continue;
      // Originals first, in the order given, then the versions by name.
      fresh.sort((a, b) {
        final va = read[a.id]!.variant;
        final vb = read[b.id]!.variant;
        if ((va == null) != (vb == null)) return va == null ? -1 : 1;
        if (va == null) return 0;
        return va.toLowerCase().compareTo(vb!.toLowerCase());
      });
      final original = members.where((m) => read[m.id]!.variant == null).firstOrNull ?? members.first;
      out.add(VersionSuggestion(
        groupId: groups.firstOrNull,
        name: read[original.id]!.base,
        members: [for (final m in fresh) (m.id, read[m.id]!.variant)],
      ));
    }
  }
  return out;
}

bool _related(VersionCandidate a, VersionCandidate b, Map<int, VersionTitle> read) {
  final together = (a.albumId != null && a.albumId == b.albumId) ||
      a.artistIds.any(b.artistIds.contains);
  if (!together) return false;
  final ta = read[a.id]!;
  final tb = read[b.id]!;
  if (ta.variant != null || tb.variant != null) return true;
  // Neither names a version: the same recording twice, or not the same song.
  if (a.durationMs <= 0 || b.durationMs <= 0) return true;
  final gap = (a.durationMs - b.durationMs).abs();
  final longer = a.durationMs > b.durationMs ? a.durationMs : b.durationMs;
  return gap <= 5000 || gap <= longer ~/ 10;
}

// --------------------------------------------------------------------- rows

/// A page's songs arranged by version: a song with no other version on the
/// page has a row to itself, and a song with versions shares its row with
/// them, the original first.
class VersionRows {
  const VersionRows({required this.rows, required this.roles});

  static const none = VersionRows(rows: [], roles: []);

  /// Indexes into the page's songs, a list per row; the first of each is
  /// the one the row is anchored on. Every song is in exactly one row, and
  /// rows come in the order of their first song.
  final List<List<int>> rows;

  /// Which version each of the page's songs is, aligned with them: null for
  /// an original and for a song with no versions.
  final List<String?> roles;

  /// Whether any row holds more than one song.
  bool get hasVersions => rows.any((r) => r.length > 1);
}

/// Lays [tracks] -- a page's songs, in the page's order, which stays the play
/// order -- out as [VersionRows]. Only `versions` groups count, and only
/// songs on the page: a version on another album stays on its own page.
/// Within a row the originals come first, then the rest, each in the
/// group's order.
VersionRows layOutVersions({
  required List<TrackRow> tracks,
  required List<VersionGroupRow> groups,
  required List<VersionMemberRow> members,
}) {
  final versionGroups = {
    for (final g in groups)
      if (g.kind == versionsKind) g.id,
  };
  final memberOf = <int, VersionMemberRow>{};
  for (final m in members) {
    if (versionGroups.contains(m.groupId)) memberOf.putIfAbsent(m.trackId, () => m);
  }
  final roles = [for (final t in tracks) memberOf[t.id]?.variant];
  if (memberOf.isEmpty) {
    return VersionRows(rows: [for (var i = 0; i < tracks.length; i++) [i]], roles: roles);
  }

  final byGroup = <int, List<int>>{};
  for (final (i, t) in tracks.indexed) {
    final m = memberOf[t.id];
    if (m != null) byGroup.putIfAbsent(m.groupId, () => []).add(i);
  }
  int rank(int i) {
    final m = memberOf[tracks[i].id]!;
    return (m.variant == null ? 0 : 1 << 30) + m.sortOrder;
  }

  final placed = <int>{};
  final rows = <List<int>>[];
  for (var i = 0; i < tracks.length; i++) {
    if (!placed.add(i)) continue;
    final m = memberOf[tracks[i].id];
    if (m == null) {
      rows.add([i]);
      continue;
    }
    final row = [...byGroup[m.groupId]!]
      ..sort((a, b) {
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : a.compareTo(b);
      });
    placed.addAll(row);
    rows.add(row);
  }
  return VersionRows(rows: rows, roles: roles);
}

/// One way of playing a page's songs: the originals, or every song in one
/// version, row by row. A null [label] is the originals.
class VersionChoice {
  const VersionChoice({required this.label, required this.trackIds});

  final String? label;
  final List<int> trackIds;
}

/// What a Play button's menu offers on a page laid out as [layout]: the
/// originals -- songs with no versions included -- then each version, the
/// most common first. Empty when no row holds more than one song.
List<VersionChoice> versionChoices(List<TrackRow> tracks, VersionRows layout) {
  if (!layout.hasVersions) return const [];
  final byLabel = <String?, List<int>>{null: []};
  for (final row in layout.rows) {
    for (final i in row) {
      byLabel.putIfAbsent(layout.roles[i], () => []).add(tracks[i].id);
    }
  }
  final labels = byLabel.keys.whereType<String>().toList()
    ..sort((a, b) {
      final byCount = byLabel[b]!.length.compareTo(byLabel[a]!.length);
      return byCount != 0 ? byCount : a.toLowerCase().compareTo(b.toLowerCase());
    });
  return [
    if (byLabel[null]!.isNotEmpty) VersionChoice(label: null, trackIds: byLabel[null]!),
    for (final label in labels) VersionChoice(label: label, trackIds: byLabel[label]!),
  ];
}

// ------------------------------------------------------------------- looks

/// How a kind of version shows where there is no room for its name. With
/// neither set, its initials.
class VersionLook {
  const VersionLook({this.icon, this.picture});

  static const none = VersionLook();

  /// An icon's name, from the ones the picker offers.
  final String? icon;

  /// [lookFromArtist] or [lookFromAlbum]: the song's own picture.
  final String? picture;

  bool get isNone => icon == null && picture == null;
}

const lookFromArtist = 'artist';
const lookFromAlbum = 'album';

/// What a look is stored under: "Instrumental" and "instrumental " are one.
String versionLookKey(String label) =>
    label.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// Up to two letters for a version with no look: "Music Box" is "MB",
/// "A_Rival" is "AR", "FamilyJules7x" is "F".
String versionInitials(String label) {
  final words = [
    for (final w in label.split(RegExp(r'[\s_\-./]+')))
      if (w.isNotEmpty) w,
  ];
  if (words.isEmpty) return '?';
  return [
    for (final w in words.take(2)) String.fromCharCode(w.runes.first).toUpperCase(),
  ].join();
}

// ----------------------------------------------------------------- threads

/// The other kind of group: a family heard through a soundtrack rather than
/// versions of one song. A song may be in several.
const threadKind = 'thread';

/// The kind a thread's heading carries, for its icon and its caption.
const threadHeadingKind = 'thread';

/// What the last heading says for the songs in no thread.
const noThreadTitle = 'In no thread';

/// [tracks] -- a franchise's songs, in the order the rest should keep --
/// under each thread (any group that is not `versions`), in the thread's own
/// order and in the order threads first come up; then the songs in none. A
/// song in two threads is listed twice. Only [tracks] are listed.
Chapters threadChapters({
  required List<TrackRow> tracks,
  required List<VersionGroupRow> groups,
  required List<VersionMemberRow> members,
}) {
  final byId = {for (final t in tracks) t.id: t};
  final at = <int, int>{};
  for (final (i, t) in tracks.indexed) {
    at.putIfAbsent(t.id, () => i);
  }
  final byGroup = <int, List<VersionMemberRow>>{};
  for (final m in members) {
    if (byId.containsKey(m.trackId)) byGroup.putIfAbsent(m.groupId, () => []).add(m);
  }
  final threads = [
    for (final g in groups)
      if (g.kind != versionsKind && byGroup[g.id] != null) g,
  ];
  if (threads.isEmpty) return Chapters.empty;
  int first(VersionGroupRow g) =>
      byGroup[g.id]!.map((m) => at[m.trackId]!).reduce((a, b) => a < b ? a : b);
  threads.sort((a, b) {
    final byFirst = first(a).compareTo(first(b));
    return byFirst != 0 ? byFirst : a.id.compareTo(b.id);
  });

  final listed = <TrackRow>[];
  final roles = <String?>[];
  final headings = <ChapterHeading>[];
  final threaded = <int>{};
  for (final thread in threads) {
    final inThread = byGroup[thread.id]!
      ..sort((a, b) => a.sortOrder != b.sortOrder
          ? a.sortOrder.compareTo(b.sortOrder)
          : at[a.trackId]!.compareTo(at[b.trackId]!));
    headings.add(ChapterHeading(
      start: listed.length,
      title: thread.name,
      trackCount: inThread.length,
      kind: threadHeadingKind,
      partId: thread.id,
    ));
    for (final m in inThread) {
      listed.add(byId[m.trackId]!);
      roles.add(m.variant);
      threaded.add(m.trackId);
    }
  }
  final rest = [
    for (final t in tracks)
      if (!threaded.contains(t.id)) t,
  ];
  if (rest.isNotEmpty) {
    headings.add(ChapterHeading(start: listed.length, title: noThreadTitle, trackCount: rest.length));
    listed.addAll(rest);
    roles.addAll(List.filled(rest.length, null));
  }
  return Chapters(tracks: listed, roles: roles, headings: headings);
}
