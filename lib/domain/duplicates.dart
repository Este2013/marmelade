import 'text/normalize.dart';

/// What the search for duplicates looks at in a song.
class DuplicateCandidate {
  const DuplicateCandidate({
    required this.id,
    required this.title,
    this.artists = const [],
    this.albumId,
    this.albumTitle,
    this.discNo,
    this.trackNo,
    this.year,
    this.durationMs = 0,
    this.lossless = false,
    this.codec,
    this.bitrate,
    this.imagePath,
    this.files = const [],
  });

  final int id;
  final String title;
  final List<String> artists;
  final int? albumId;
  final String? albumTitle;
  final int? discNo;
  final int? trackNo;
  final int? year;
  final int durationMs;
  final bool lossless;
  final String? codec;
  final int? bitrate;
  final String? imagePath;

  /// Where its files are.
  final List<String> files;
}

/// Songs that are probably one and the same.
class DuplicateGroup {
  const DuplicateGroup({required this.songs, required this.acrossAlbums});

  /// The one worth keeping first.
  final List<DuplicateCandidate> songs;

  /// At least two of them are on different albums. That is usually a song that
  /// came out twice, not one downloaded twice.
  final bool acrossAlbums;

  List<int> get ids => [for (final song in songs) song.id];
}

/// A pair of songs as it is written down once somebody has said they are not
/// the same.
String duplicatePair(int a, int b) => a < b ? '$a-$b' : '$b-$a';

/// Finds the songs that are in the library twice, under titles that may
/// differ: "Artist - Song (Official Video)" from a video site, and "Song" by
/// Artist from the release.
///
/// Three things have to agree: the title without what a video site adds to it,
/// the artist, and the length, give or take an intro. A version named in the
/// title -- live, a remix, an instrumental, a cover -- has to be the same one
/// on both sides, since those are other songs.
///
/// [apart] holds the pairs ([duplicatePair]) that are known not to be the same.
List<DuplicateGroup> findDuplicates(
  List<DuplicateCandidate> songs, {
  Set<String> apart = const {},
}) {
  final read = [for (final song in songs) _Reading(song)];
  final byName = <String, List<(_Reading, String)>>{};
  for (final one in read) {
    for (final (name, rest) in one.names) {
      byName.putIfAbsent(name, () => []).add((one, rest));
    }
  }

  final parent = {for (final song in songs) song.id: song.id};
  int root(int id) {
    while (parent[id] != id) {
      id = parent[id] = parent[parent[id]!]!;
    }
    return id;
  }

  for (final sharing in byName.values) {
    for (var i = 0; i < sharing.length; i++) {
      for (var j = i + 1; j < sharing.length; j++) {
        final (a, restA) = sharing[i];
        final (b, restB) = sharing[j];
        if (a.song.id == b.song.id || root(a.song.id) == root(b.song.id)) continue;
        if (apart.contains(duplicatePair(a.song.id, b.song.id))) continue;
        if (_same(a, restA, b, restB)) parent[root(a.song.id)] = root(b.song.id);
      }
    }
  }

  final groups = <int, List<DuplicateCandidate>>{};
  for (final song in songs) {
    groups.putIfAbsent(root(song.id), () => []).add(song);
  }
  final found = [
    for (final group in groups.values)
      if (group.length > 1)
        DuplicateGroup(
          songs: group..sort((a, b) {
            final byWorth = _worth(b).compareTo(_worth(a));
            return byWorth != 0 ? byWorth : a.id.compareTo(b.id);
          }),
          acrossAlbums: {for (final song in group) ?song.albumId}.length > 1,
        ),
  ];
  return found
    ..sort((a, b) {
      if (a.acrossAlbums != b.acrossAlbums) return a.acrossAlbums ? 1 : -1;
      return nameOrder(null, a.songs.first.title).compareTo(nameOrder(null, b.songs.first.title));
    });
}

bool _same(_Reading a, String restA, _Reading b, String restB) {
  if (a.versions.length != b.versions.length || !a.versions.containsAll(b.versions)) return false;

  // Two numbered songs of one album are two songs, whatever they are called.
  final (one, other) = (a.song, b.song);
  if (one.albumId != null &&
      one.albumId == other.albumId &&
      one.trackNo != null &&
      other.trackNo != null &&
      (one.trackNo != other.trackNo || (one.discNo ?? 1) != (other.discNo ?? 1))) {
    return false;
  }

  // What stands beside the shared part of a title has to be the artist.
  if (restA.isNotEmpty && !_names(restA, [...a.artists, ...b.artists])) return false;
  if (restB.isNotEmpty && !_names(restB, [...a.artists, ...b.artists])) return false;

  final artist = a.artists.any(b.artists.contains) ||
      _names(b.everything, a.artists) ||
      _names(a.everything, b.artists);
  // Nothing says who one of them is by: then only the same length will do.
  final unknown = a.artists.isEmpty || b.artists.isEmpty;
  if (!artist && !unknown) return false;

  if (one.durationMs <= 0 || other.durationMs <= 0) return artist;
  final apart = (one.durationMs - other.durationMs).abs();
  return apart <= (artist ? 12000 : 2000);
}

/// Whether [text] names one of [artists]. Very short names are in everything.
bool _names(String text, List<String> artists) =>
    artists.any((artist) => artist == text || (artist.length > 2 && text.contains(artist)));

/// What is worth keeping: the one from a release, and the one that sounds best.
int _worth(DuplicateCandidate song) =>
    (song.albumId != null ? 40 : 0) +
    (song.trackNo != null ? 15 : 0) +
    (song.lossless ? 30 : 0) +
    (song.year != null ? 5 : 0) +
    (song.imagePath != null ? 5 : 0) +
    ((song.bitrate ?? 0) ~/ 1000 > 0 ? (song.bitrate! ~/ 16000).clamp(0, 20) : 0) -
    (_Reading(song).hadNoise ? 25 : 0);

/// A song's title taken apart.
class _Reading {
  _Reading(this.song) {
    var rest = song.title;
    rest = rest.replaceAllMapped(_brackets, (match) {
      final inside = match.group(0)!.substring(1, match.group(0)!.length - 1).trim();
      return _sort(inside) ? ' ' : ' $inside ';
    });
    // Quotes stand around the song's name, and what is outside them is who and
    // what: 米津玄師『Lemon』.
    final quoted = _quoted.firstMatch(rest);
    final parts = <String>[];
    if (quoted != null) {
      final outside = rest.replaceRange(quoted.start, quoted.end, ' ').replaceAll(_trailing, ' ').trim();
      parts.add(quoted.group(1)!);
      if (outside.isNotEmpty) parts.add(outside);
    } else {
      for (final part in rest.split(_dashes)) {
        final text = part.trim();
        if (text.isEmpty) continue;
        // The first is always a name, even when a song is called "Live".
        if (parts.isNotEmpty && _sort(text, bracketed: false)) continue;
        final shorter = ' $text'.replaceAll(_trailing, ' ').trim();
        if (shorter != text) hadNoise = true;
        if (shorter.isNotEmpty) {
          parts.add(shorter);
        } else if (parts.isEmpty) {
          parts.add(text);
        }
      }
    }
    final keys = [for (final part in parts) if (compactKey(part) case final key when key.isNotEmpty) key];
    names = {
      if (keys.isNotEmpty) (keys.join(), ''),
      if (keys.length > 1)
        for (final (index, key) in keys.indexed)
          (key, [...keys.take(index), ...keys.skip(index + 1)].join()),
    };
    everything = compactKey('${song.title} ${song.artists.join(' ')}');
  }

  final DuplicateCandidate song;

  /// Each way to read the title, with what is left beside it.
  late final Set<(String, String)> names;
  late final String everything;
  late final List<String> artists = [
    for (final artist in song.artists)
      if (compactKey(artist.replaceAll(_channel, '')) case final key
          when key.isNotEmpty && key != 'unknownartist')
        key,
  ];

  final versions = <String>{};
  var hadNoise = false;

  /// Puts aside a piece of a title that is not the song's name. False when it
  /// may well be, which is sooner so outside of brackets: "Artist - Live
  /// Forever" is a song.
  bool _sort(String text, {bool bracketed = true}) {
    if (_feature.hasMatch(text)) return bracketed;
    if (_sameSong.hasMatch(text)) return true;
    if ((bracketed ? _version : _versionAfterDash).hasMatch(text)) {
      versions.add(_instrumental.hasMatch(text) ? 'instrumental' : compactKey(text));
      return true;
    }
    if (bracketed && _noise.hasMatch(text)) {
      hadNoise = true;
      return true;
    }
    return false;
  }

  static final _brackets = RegExp(r'\([^()]*\)|\[[^\[\]]*\]|（[^（）]*）|【[^【】]*】|\{[^{}]*\}');
  static final _quoted = RegExp('[『「“]([^』」”]+)[』」”]');
  static final _dashes = RegExp(r'\s[-–—~|/]+\s|\s*[｜|]\s*');
  static final _channel = RegExp(r'\s*-\s*topic$|vevo$|\s+official(\s+channel)?$', caseSensitive: false);
  static final _feature = RegExp(r'^(feat|ft|featuring|with|w/|avec)\b', caseSensitive: false);

  /// Said of the song everybody knows.
  static final _sameSong = RegExp(
    r'^(the )?original( mix| version| ver\.?)?$|^(album|single) (version|ver\.?)$|'
    r'^(\d{4} )?(digital(ly)? )?remaster(ed)?( version)?( \d{4})?$|^explicit$|^clean$',
    caseSensitive: false,
  );

  static final _version = RegExp(
    r'\b(live|remix|rmx|mix|cover(ed)?|acoustic|acoustique|instrumental|inst|karaoke|off ?vocal|'
    r'demo|edit|extended|piano|orchestral|orchestra|unplugged|nightcore|sped ?up|slowed|reverb|'
    r'8d|8 ?bit|vip|bootleg|mashup|reprise|session|sessions|concert|a ?cappella|acapella|'
    r'tv size|short|long|full|ver|version|arrange|arrangement|music box|en public|reprise de)\b|'
    r'歌ってみた|弾いてみた|オフボーカル|カラオケ|ライブ|ピアノ',
    caseSensitive: false,
  );

  static final _versionAfterDash = RegExp(
    r'^(live|acoustic|acoustique|instrumental|karaoke|demo|cover|remix|unplugged|nightcore|off ?vocal)$|'
    r'^live (at|in|from|on|version|session|@)\b|'
    r'\b(remix|rmx|mix|version|ver\.?|edit|cover|session|sessions)$|歌ってみた$',
    caseSensitive: false,
  );

  static final _instrumental = RegExp(r'^(inst|instrumental|karaoke|off ?vocal)\b|オフボーカル|カラオケ', caseSensitive: false);

  static const _said =
      r'official|officiel(le)?|video|vidéo|audio|clip|lyrics?|lyric|paroles|letra|visuali[sz]er|'
      r'mv|m/v|pv|hd|hq|uhd|4k|8k|\d{3,4}p|\d{2}fps|full song|full audio|free download|'
      r'out now|premiere|with lyrics|sub(s|titles|titulado|bed)?|eng sub|color coded|ncs release|'
      r'monstercat release|music';
  static final _noise = RegExp('(^|\\W)($_said)(\\W|\$)|ミュージックビデオ|公式', caseSensitive: false);

  /// The same words with no brackets around them, at the end.
  static final _trailing = RegExp(
    r'\s+((official|officiel)\s+)?((music|lyrics?|hd)\s+)*(video|audio|clip|visuali[sz]er|mv|m/v|pv|lyrics)'
    r'(\s+(officiel|hd|hq|4k))*\s*$|(^|\s+)(mv|m/v|pv)\s*$',
    caseSensitive: false,
  );
}
