/// Read models for the library screens.
///
/// These are shaped for what a screen actually renders, so a grid of five
/// hundred albums is one query returning five hundred rows rather than a query
/// per card. They are plain immutable data with no drift types, which keeps the
/// widget layer independent of how storage happens to be arranged.
library;

import '../../data/db/enums.dart';
import '../../l10n/tr.dart';

/// A card in the albums grid.
class AlbumCard {
  const AlbumCard({
    required this.id,
    required this.title,
    required this.artistName,
    required this.artistId,
    required this.trackCount,
    required this.imagePath,
    this.releaseYear,
    this.isVariousArtists = false,
    this.isFavorite = false,
    this.totalDurationMs = 0,
    this.isMissing = false,
    this.isAway = false,
    this.aliases = const [],
    this.artistAliases = const [],
    this.kind = 'unknown',
    this.tags = const [],
    this.sortKey,
    this.addedAt,
  });

  /// What a list by name is ordered by, and when it came into the library.
  final String? sortKey;
  final DateTime? addedAt;

  final int id;
  final String title;

  /// Display name of the album artist, or a summary for compilations.
  final String artistName;

  /// Null for a various-artists release, so the UI knows not to offer a link.
  final int? artistId;

  /// True when every track on it has lost its files -- an album that is
  /// entirely gone, rather than one with a gap in it.
  final bool isMissing;

  /// True when what there is of it was taken off this device, and is on another.
  final bool isAway;

  /// The release's own other titles -- a romanization, a localised name, the
  /// catalogue title -- so the filter box finds it under whichever of them
  /// somebody types, exactly as the Search view already does.
  ///
  /// For a single (a negative [id]) these are the track's aliases, since the
  /// card stands in for a track there.
  final List<String> aliases;

  /// The album artist's other names, so the filter box finds this release
  /// under whichever of them somebody types.
  final List<String> artistAliases;

  final int trackCount;

  /// Path of the artwork within the art store, already resolved through the
  /// track/album/artist fallback chain. Null means no art anywhere.
  final String? imagePath;

  /// An [AlbumKind] name: album, single, EP, soundtrack...
  final String kind;

  /// The names of the tags put on the album itself.
  final List<String> tags;

  final int? releaseYear;
  final bool isVariousArtists;
  final bool isFavorite;
  final int totalDurationMs;

  Duration get totalDuration => Duration(milliseconds: totalDurationMs);
}

/// A track as it appears in a list.
class TrackRow {
  const TrackRow({
    required this.id,
    required this.title,
    required this.credits,
    required this.durationMs,
    this.albumId,
    this.albumTitle,
    this.trackNo,
    this.discNo,
    this.imagePath,
    this.rating,
    this.isFavorite = false,
    this.playCount = 0,
    this.releaseYear,
    this.isMissing = false,
    this.isAway = false,
    this.lossless = false,
    this.sortKey,
    this.addedAt,
    this.lastPlayedAt,
  });

  /// What a list by name is ordered by.
  final String? sortKey;
  final DateTime? addedAt;
  final DateTime? lastPlayedAt;

  final int id;
  final String title;

  /// Every credited artist, in credit order. The list, not a joined string, so
  /// each name can be its own tappable target - which is what makes "an artist
  /// name is always one click from its page" true in practice.
  final List<TrackCreditRef> credits;

  final int durationMs;
  final int? albumId;
  final String? albumTitle;
  final int? trackNo;
  final int? discNo;
  final String? imagePath;
  final int? rating;
  final bool isFavorite;
  final int playCount;

  /// The track's own release year, or its album's when it has none.
  final int? releaseYear;

  /// True when every file holding this track is currently missing.
  final bool isMissing;

  /// True when it was taken off this device, and is on another.
  final bool isAway;

  final bool lossless;

  Duration get duration => Duration(milliseconds: durationMs);

  /// Main artists only, for a compact one-line summary.
  List<TrackCreditRef> get mainCredits =>
      credits.where((c) => c.role == 'mainArtist').toList();

  /// Guest artists, shown after the main ones.
  List<TrackCreditRef> get featuredCredits =>
      credits.where((c) => c.role == 'featured').toList();
}

/// One artist credited on a track.
class TrackCreditRef {
  const TrackCreditRef({
    required this.artistId,
    required this.name,
    required this.role,
    this.creditedAs,
  });

  final int artistId;

  /// The artist's canonical name.
  final String name;

  /// A [CreditRole] name.
  final String role;

  /// How this track spelled the name, when it differs from [name].
  ///
  /// For finding and for the track editor's "(as ...)" only -- never what a
  /// credit shows. It is the tag's own text, which an edit never touches: a
  /// renamed artist, or a file crediting a group as "sweet ARMS 野水伊織,
  /// 富樫美鈴, ..." against the group's own name, would show the file's text
  /// rather than the name the artist was given. [name] is what to show.
  final String? creditedAs;
}

/// An entry in the artists list.
class ArtistCard {
  const ArtistCard({
    required this.id,
    required this.name,
    required this.kind,
    required this.trackCount,
    required this.albumCount,
    this.imagePath,
    this.aliases = const [],
    this.tags = const [],
    this.memberCount = 0,
    this.isFavorite = false,
    this.disambiguation,
    this.roleCount = 0,
    this.groupCount = 0,
    this.isHidden = false,
    this.sortKey,
    this.addedAt,
  });

  /// What a list by name is ordered by, and when it came into the library.
  final String? sortKey;
  final DateTime? addedAt;

  final int id;
  final String name;

  /// What tells this artist apart from another of the same name, when someone
  /// wrote one down.
  final String? disambiguation;

  /// An [ArtistKind] name; `group` and `orchestra` render differently.
  final String kind;

  /// The songs on their page: the ones they are credited on and, for somebody
  /// who plays fictional characters, the characters' as well -- each once. A
  /// character's own count is its own songs only. See `v_artist_tracks`.
  final int trackCount;

  /// The releases on their page: the ones they are the album artist of or are
  /// credited on and, for somebody who plays fictional characters, the
  /// characters' as well -- each once, which is what the Releases row lists. A
  /// character's own count is its own releases only. See `v_artist_albums`.
  final int albumCount;
  final String? imagePath;
  /// Every other name this artist goes by.
  ///
  /// Carried in full rather than counted, because the filter box has to match
  /// them: someone who types the Japanese name of an artist filed under a
  /// romanised one is not making a mistake, and finding nothing is not an
  /// answer. The count is still what the card prints.
  final List<String> aliases;

  /// Tag names on the artist themselves, so the filter can find "chiptune"
  /// on someone whose songs are not individually tagged.
  final List<String> tags;

  int get aliasCount => aliases.length;

  /// Number of members, for groups.
  final int memberCount;

  /// How many characters they play: a voice has a Roles row.
  final int roleCount;

  /// How many groups they are a member of.
  final int groupCount;

  final bool isFavorite;

  /// Of lesser importance: not in the artists list unless asked for, and last
  /// in a search.
  final bool isHidden;

  bool get isGroup => kind == 'group' || kind == 'orchestra';

  /// A fictional character, played by somebody else.
  bool get isCharacter => kind == 'character';
}

/// An entry in the tag list.
class TagCard {
  const TagCard({
    required this.id,
    required this.name,
    required this.trackCount,
    this.categoryId,
    this.categoryName,
    this.color,
    this.categoryIcon,
    this.imagePath,
    this.childCount = 0,
  });

  final int id;
  final String name;
  final int trackCount;
  final int? categoryId;
  final String? categoryName;

  /// ARGB colour, from the tag or its category.
  final int? color;

  /// The icon of the category this tag belongs to, so a chip wears its
  /// category's mark wherever it appears.
  final int? categoryIcon;

  final String? imagePath;

  /// Nested tags beneath this one.
  final int childCount;
}

/// A card in the copyrights grid: a franchise, with what belongs to it.
class CopyrightCard {
  const CopyrightCard({
    required this.id,
    required this.name,
    this.imagePath,
    this.characterCount = 0,
    this.albumCount = 0,
    this.trackCount = 0,
    this.aliases = const [],
  });

  final int id;
  final String name;
  final String? imagePath;

  /// Fictional characters that belong to it.
  final int characterCount;

  /// Releases that belong to it: the ones it was given, and the ones credited to
  /// one of its characters.
  final int albumCount;

  /// Songs that belong to it, by any of the three routes -- see
  /// `v_track_copyrights`.
  final int trackCount;

  /// Its other titles, so the filter box finds it under whichever somebody types.
  final List<String> aliases;
}

/// A copyright reduced to what a chip needs.
class CopyrightRef {
  const CopyrightRef({required this.id, required this.name, this.imagePath});

  final int id;
  final String name;
  final String? imagePath;
}

/// An artist reduced to what a chip or a small card needs.
class ArtistRef {
  const ArtistRef({required this.id, required this.name, this.imagePath});

  final int id;
  final String name;
  final String? imagePath;
}

/// The other side of a group membership: a member, seen from the group's page,
/// or a group, seen from a member's.
class MemberRef {
  const MemberRef({
    required this.id,
    required this.name,
    required this.kind,
    this.imagePath,
    this.role,
    this.trackCount = 0,
  });

  final int id;
  final String name;

  /// An [ArtistKind] name.
  final String kind;
  final String? imagePath;

  /// What they do in the group, when that has been written down: "Vocals".
  final String? role;

  /// The songs on their own page.
  final int trackCount;

  bool get isGroup => kind == 'group' || kind == 'orchestra';
  bool get isCharacter => kind == 'character';

  ArtistRef get asArtist => ArtistRef(id: id, name: name, imagePath: imagePath);
}

/// A fictional character, as a small card.
///
/// On the page of the franchise it belongs to, and in the Roles row of the
/// artist who plays it -- the same thing seen from either end, which is why one
/// shape serves both. Carries the voices and the copyright so a card can say who
/// plays them and where they are from without a query per card.
class CharacterRef {
  const CharacterRef({
    required this.id,
    required this.name,
    this.imagePath,
    this.copyrightId,
    this.copyrightName,
    this.voices = const [],
  });

  final int id;
  final String name;
  final String? imagePath;

  /// The franchise they belong to, if one has been set.
  final int? copyrightId;
  final String? copyrightName;

  /// The real artists behind them, in the order they were added.
  final List<ArtistRef> voices;
}

/// A playlist as it appears in the sidebar or a list.
class PlaylistCard {
  const PlaylistCard({
    required this.id,
    required this.name,
    required this.kind,
    required this.trackCount,
    this.parentId,
    this.imagePath,
    this.query,
    this.querySort,
    this.displaySort = PlaylistSort.added,
    this.sortDescending = false,
    this.grouping = PlaylistGrouping.none,
    this.childCount = 0,
    this.isPinned = false,
    this.depth = 0,
    this.description,
    this.totalDurationMs = 0,
  });

  final int id;
  final String name;

  /// A [PlaylistKind] name.
  final String kind;

  final int trackCount;
  final int? parentId;
  final String? imagePath;

  /// The search expression, for smart playlists.
  final String? query;

  /// The order applied to what the query finds, as a stored sort key.
  final String? querySort;

  /// How the tracks are ordered on screen.
  final PlaylistSort displaySort;
  final bool sortDescending;

  /// What the tracks are grouped under on screen.
  final PlaylistGrouping grouping;

  final int childCount;
  final bool isPinned;

  /// How deep in the nesting tree, for indentation. Zero at the top level.
  final int depth;

  final String? description;

  /// Total duration of the tracks directly in this playlist.
  final int totalDurationMs;

  Duration get totalDuration => Duration(milliseconds: totalDurationMs);

  bool get isSmart => kind == 'smart' || kind == 'hybrid';
  bool get isFolder => kind == 'folder';
}

/// Everything needed to actually play a track.
class PlayableTrack {
  const PlayableTrack({
    required this.trackId,
    required this.filePath,
    required this.title,
    required this.artistLine,
    required this.durationMs,
    this.albumId,
    this.albumTitle,
    this.imagePath,
    this.replayGainDb,
    this.lossless = false,
    this.codec,
    this.bitrate,
    this.sampleRate,
  });

  final int trackId;

  /// Absolute path of the file to hand to the engine.
  final String filePath;

  final String title;

  /// Pre-joined artist names, for the compact player bar.
  final String artistLine;

  final int durationMs;
  final int? albumId;
  final String? albumTitle;
  final String? imagePath;

  /// Track gain in dB, when the file carried ReplayGain.
  final double? replayGainDb;

  final bool lossless;
  final String? codec;
  final int? bitrate;
  final int? sampleRate;

  Duration get duration => Duration(milliseconds: durationMs);

  /// This track as it is loaded, described the way [fresh] describes it.
  ///
  /// The file, its format and its gain stay as they were: they say what the
  /// engine is playing, and it is not reloaded because a title was corrected.
  /// Only what the person reads -- the title, the artists, the album and the
  /// picture -- follows [fresh].
  PlayableTrack describedBy(PlayableTrack fresh) => PlayableTrack(
        trackId: trackId,
        filePath: filePath,
        durationMs: durationMs,
        replayGainDb: replayGainDb,
        lossless: lossless,
        codec: codec,
        bitrate: bitrate,
        sampleRate: sampleRate,
        title: fresh.title,
        artistLine: fresh.artistLine,
        albumId: fresh.albumId,
        albumTitle: fresh.albumTitle,
        imagePath: fresh.imagePath,
      );

  /// Whether [other] reads the same as this one: the parts [describedBy] takes.
  bool isDescribedLike(PlayableTrack other) =>
      title == other.title &&
      artistLine == other.artistLine &&
      albumId == other.albumId &&
      albumTitle == other.albumTitle &&
      imagePath == other.imagePath;

  /// Short technical summary, e.g. "FLAC 44.1 kHz".
  String get formatLabel {
    final parts = <String>[];
    if (codec != null) parts.add(codec!.toUpperCase());
    if (sampleRate != null) {
      parts.add('${(sampleRate! / 1000).toStringAsFixed(1)} kHz');
    }
    if (!lossless && bitrate != null) {
      parts.add('${(bitrate! / 1000).round()} kbps');
    }
    return parts.join(' · ');
  }
}

/// How a library list is ordered.
enum LibrarySort {
  nameAscending,
  /// Disc then track number. Only meaningful within a single release.
  trackNumber,

  /// Grouped by release, then disc and track number within it.
  ///
  /// The right default for an artist's tracks: an artist page lists work from
  /// several releases, and alphabetical order scatters each album's running
  /// order, which then becomes the play order too.
  albumThenTrack,
  nameDescending,
  recentlyAdded,
  recentlyPlayed,
  mostPlayed,
  releaseYear,
  trackCount,
  duration,
  random;

  String get label => switch (this) {
        LibrarySort.nameAscending => tr('Name (A–Z)'),
        LibrarySort.trackNumber => tr('Track number'),
        LibrarySort.albumThenTrack => tr('Album'),
        LibrarySort.nameDescending => tr('Name (Z–A)'),
        LibrarySort.recentlyAdded => tr('Recently added'),
        LibrarySort.recentlyPlayed => tr('Recently played'),
        LibrarySort.mostPlayed => tr('Most played'),
        LibrarySort.releaseYear => tr('Release year'),
        LibrarySort.trackCount => tr('Track count'),
        LibrarySort.duration => tr('Duration'),
        LibrarySort.random => tr('Random'),
      };
}
