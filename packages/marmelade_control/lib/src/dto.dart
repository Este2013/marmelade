import 'api_version.dart';
import 'policy.dart';
import 'refs.dart';

// The response types. These are the API's own shapes, built from the app's
// view models, never the database's row classes: a column rename must not
// reach a client, and a client must not learn the schema.
//
// Conventions, all of them part of the contract:
// - A null field is left out of the JSON. Absent means null.
// - Enums travel as their name (`mainArtist`, `playing`), never an index.
// - Every id is a [Ref] string (`artist:12`).
// - Text that came out of the library and is free-form -- notes, later lyrics
//   -- is wrapped in [UntrustedText], so a client that hands it to an LLM can
//   mark it as data rather than instructions in one place.

Map<String, Object?> _compact(Map<String, Object?> json) =>
    {for (final e in json.entries) if (e.value != null) e.key: e.value};

/// Free text from the library that a client must not treat as instructions.
///
/// `{"untrusted": true, "text": "..."}`
final class UntrustedText {
  const UntrustedText(this.text);

  final String text;

  Map<String, Object?> toJson() => {'untrusted': true, 'text': text};
}

/// A ref with the name to show for it.
final class NamedRef {
  const NamedRef(this.ref, this.name);

  final Ref ref;
  final String name;

  Map<String, Object?> toJson() => {'ref': ref.toJson(), 'name': name};
}

/// Another name a thing goes by: an alias, a romanisation, a former name.
final class OtherName {
  const OtherName({required this.name, required this.kind, this.locale});

  final String name;

  /// `alias`, `romanization`, `nativeScript`, `abbreviation`, `misspelling`,
  /// `formerName`, `sortName`; more may come.
  final String kind;
  final String? locale;

  Map<String, Object?> toJson() =>
      _compact({'name': name, 'kind': kind, 'locale': locale});
}

/// An outward link on an artist.
final class LinkDto {
  const LinkDto({required this.url, required this.kind, this.label});

  final String url;
  final String kind;
  final String? label;

  Map<String, Object?> toJson() =>
      _compact({'url': url, 'kind': kind, 'label': label});
}

/// A member of a group, or a group someone belongs to.
final class MemberDto {
  const MemberDto({
    required this.ref,
    required this.name,
    required this.artistKind,
    this.role,
  });

  final Ref ref;
  final String name;
  final String artistKind;
  final String? role;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'name': name,
        'artistKind': artistKind,
        'role': role,
      });
}

/// One artist credited on one track.
///
/// [name] is the artist as the library knows them; [creditedAs] is how this
/// particular file spelled them, when that differs. Both matter: the first is
/// who it is, the second is what the person sees on the file and will search
/// for. Collapsing them is the bug the Now Playing bar once had.
final class CreditDto {
  const CreditDto({
    required this.artist,
    required this.name,
    required this.role,
    this.creditedAs,
  });

  final Ref artist;
  final String name;

  /// `mainArtist`, `featured`, `composer`, `lyricist`, `arranger`, ...
  final String role;
  final String? creditedAs;

  Map<String, Object?> toJson() => _compact({
        'artist': artist.toJson(),
        'name': name,
        'creditedAs': creditedAs,
        'role': role,
      });
}

/// One search hit: enough to tell same-named things apart and to pick one.
final class CandidateDto {
  const CandidateDto({
    required this.ref,
    required this.name,
    this.disambiguation,
    this.artistKind,
    this.matchedName,
    this.context,
    this.subtitle,
  });

  final Ref ref;
  final String name;

  /// The artist's own disambiguation note, when two share a name.
  final String? disambiguation;

  /// Artists only: `person`, `group`, `character`, ...
  final String? artistKind;

  /// The other name or credit spelling that matched, when the search did not
  /// match [name] itself -- "you typed かめりあ, this is Camellia".
  final String? matchedName;

  /// Size or shape: "412 tracks · 38 releases".
  final String? context;

  /// For albums and tracks: who it is by.
  final String? subtitle;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'kind': ref.kind.name,
        'name': name,
        'disambiguation': disambiguation,
        'artistKind': artistKind,
        'matchedName': matchedName,
        'context': context,
        'subtitle': subtitle,
      });
}

/// What `GET /v1/search` returns.
final class SearchResultDto {
  const SearchResultDto({
    required this.query,
    required this.candidates,
    required this.totals,
    required this.truncated,
    this.best,
  });

  final String query;

  /// The best match first when there is one, then by kind: artists, albums,
  /// franchises, playlists, tags, tracks -- each kind in the app's own order.
  final List<CandidateDto> candidates;

  /// How many of each kind matched before the limit, by [RefKind] name.
  final Map<String, int> totals;

  /// True when the index stopped early, so [totals] are a floor.
  final bool truncated;
  final Ref? best;

  Map<String, Object?> toJson() => _compact({
        'query': query,
        'best': best?.toJson(),
        'candidates': [for (final c in candidates) c.toJson()],
        'totals': totals,
        'truncated': truncated,
      });
}

/// A track. The same shape everywhere a track appears; [otherNames] is filled
/// only where a single track was asked for.
final class TrackDto {
  const TrackDto({
    required this.ref,
    required this.title,
    required this.credits,
    required this.durationMs,
    this.album,
    this.trackNo,
    this.discNo,
    this.releaseYear,
    this.copyright,
    this.isFavorite = false,
    this.rating,
    this.playCount = 0,
    this.isMissing = false,
    this.otherNames,
    this.hasPicture = false,
    this.versions,
    this.subjects,
  });

  final Ref ref;
  final String title;
  final List<CreditDto> credits;

  /// Who the song is about ("theme of": a character's theme, a boss's
  /// music), when asked for one track. Not performers: see [credits].
  final List<NamedRef>? subjects;
  final int durationMs;
  final NamedRef? album;
  final int? trackNo;
  final int? discNo;
  final int? releaseYear;
  final NamedRef? copyright;
  final bool isFavorite;
  final int? rating;
  final int playCount;
  final bool isMissing;
  final List<OtherName>? otherNames;
  final bool hasPicture;

  /// The version groups it is in, when asked for one track.
  final List<TrackVersionDto>? versions;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'title': title,
        'credits': [for (final c in credits) c.toJson()],
        'album': album?.toJson(),
        'trackNo': trackNo,
        'discNo': discNo,
        'durationMs': durationMs,
        'releaseYear': releaseYear,
        'copyright': copyright?.toJson(),
        'isFavorite': isFavorite,
        'rating': rating,
        'playCount': playCount,
        'isMissing': isMissing,
        'hasPicture': hasPicture,
        'otherNames': otherNames == null
            ? null
            : [for (final n in otherNames!) n.toJson()],
        'versions': versions == null
            ? null
            : [for (final v in versions!) v.toJson()],
        'subjects': subjects == null || subjects!.isEmpty
            ? null
            : [for (final s in subjects!) s.toJson()],
      });
}

/// A version group a track is in, and which version it is there.
final class TrackVersionDto {
  const TrackVersionDto({
    required this.group,
    required this.kind,
    required this.trackCount,
    this.variant,
  });

  final NamedRef group;
  final String kind;

  /// Null for the original.
  final String? variant;

  /// Songs in the group, this one included.
  final int trackCount;

  Map<String, Object?> toJson() => {
        'group': group.toJson(),
        'kind': kind,
        'variant': variant,
        'trackCount': trackCount,
      };
}

/// Songs that are versions of one another.
final class VersionGroupDto {
  const VersionGroupDto({
    required this.ref,
    required this.name,
    required this.kind,
    required this.tracks,
    this.notes,
    this.source = 'user',
  });

  final Ref ref;

  /// The song's name without a version in it.
  final String name;

  /// `versions` (a song's versions) or `thread` (a looser family, in order).
  final String kind;
  final UntrustedText? notes;
  final String source;
  final List<VersionTrackDto> tracks;

  Map<String, Object?> toJson() => {
        'ref': ref.toJson(),
        'name': name,
        'kind': kind,
        'notes': ?notes?.toJson(),
        'source': source,
        'tracks': [for (final t in tracks) t.toJson()],
      };
}

/// A song in a version group, and which version it is.
final class VersionTrackDto {
  const VersionTrackDto({
    required this.track,
    this.variant,
    this.album,
    this.artistName,
    this.note,
  });

  final NamedRef track;

  /// Null for the original.
  final String? variant;
  final NamedRef? album;

  /// Who it is by, as a list would say it.
  final String? artistName;
  final UntrustedText? note;

  Map<String, Object?> toJson() => {
        'track': track.toJson(),
        'variant': variant,
        'album': ?album?.toJson(),
        'artistName': ?artistName,
        'note': ?note?.toJson(),
      };
}

/// Songs whose titles say they are versions of one another, not yet grouped.
final class VersionSuggestionDto {
  const VersionSuggestionDto({
    required this.name,
    required this.tracks,
    this.group,
  });

  /// The group to add them to; null for a new one.
  final NamedRef? group;
  final String name;
  final List<VersionTrackDto> tracks;

  Map<String, Object?> toJson() => {
        'group': group?.toJson(),
        'name': name,
        'tracks': [for (final t in tracks) t.toJson()],
      };
}

/// An album as a list shows it.
final class AlbumSummaryDto {
  const AlbumSummaryDto({
    required this.ref,
    required this.title,
    required this.artistName,
    required this.trackCount,
    required this.durationMs,
    this.artist,
    this.releaseYear,
    this.isVariousArtists = false,
    this.isFavorite = false,
    this.hasPicture = false,
  });

  final Ref ref;
  final String title;

  /// Always present: "Various Artists" or "Unknown artist" when there is no
  /// album artist to point at.
  final String artistName;
  final Ref? artist;
  final int trackCount;
  final int durationMs;
  final int? releaseYear;
  final bool isVariousArtists;
  final bool isFavorite;
  final bool hasPicture;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'title': title,
        'artistName': artistName,
        'artist': artist?.toJson(),
        'releaseYear': releaseYear,
        'trackCount': trackCount,
        'durationMs': durationMs,
        'isVariousArtists': isVariousArtists,
        'isFavorite': isFavorite,
        'hasPicture': hasPicture,
      });
}

/// One album with its tracklist.
final class AlbumDto {
  const AlbumDto({
    required this.summary,
    required this.tracks,
    this.otherNames = const [],
    this.copyrights = const [],
  });

  final AlbumSummaryDto summary;
  final List<TrackDto> tracks;
  final List<OtherName> otherNames;

  /// Franchises the album is filed under, directly or through its songs.
  final List<NamedRef> copyrights;

  Map<String, Object?> toJson() => {
        ...summary.toJson(),
        'otherNames': [for (final n in otherNames) n.toJson()],
        'copyrights': [for (final c in copyrights) c.toJson()],
        'tracks': [for (final t in tracks) t.toJson()],
      };
}

/// One artist, with what tells them apart and how they connect to others.
final class ArtistDto {
  const ArtistDto({
    required this.ref,
    required this.name,
    required this.artistKind,
    required this.trackCount,
    required this.albumCount,
    this.sortName,
    this.disambiguation,
    this.otherNames = const [],
    this.links = const [],
    this.members = const [],
    this.memberOf = const [],
    this.voices = const [],
    this.copyright,
    this.tags = const [],
    this.notes,
    this.isFavorite = false,
    this.hasPicture = false,
  });

  final Ref ref;
  final String name;
  final String artistKind;
  final String? sortName;
  final String? disambiguation;
  final List<OtherName> otherNames;
  final List<LinkDto> links;

  /// For a group: who is in it.
  final List<MemberDto> members;

  /// Groups this artist is in.
  final List<MemberDto> memberOf;

  /// For a character: who voices them.
  final List<NamedRef> voices;

  /// For a character: the franchise they come from.
  final NamedRef? copyright;
  final List<String> tags;

  /// Songs credited to them, a voiced character's songs included.
  final int trackCount;
  final int albumCount;
  final UntrustedText? notes;
  final bool isFavorite;
  final bool hasPicture;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'name': name,
        'artistKind': artistKind,
        'sortName': sortName,
        'disambiguation': disambiguation,
        'otherNames': [for (final n in otherNames) n.toJson()],
        'links': [for (final l in links) l.toJson()],
        'members': [for (final m in members) m.toJson()],
        'memberOf': [for (final m in memberOf) m.toJson()],
        'voices': [for (final v in voices) v.toJson()],
        'copyright': copyright?.toJson(),
        'tags': tags,
        'trackCount': trackCount,
        'albumCount': albumCount,
        'notes': notes?.toJson(),
        'isFavorite': isFavorite,
        'hasPicture': hasPicture,
      });
}

/// A franchise, with the characters filed under it.
final class CopyrightDto {
  const CopyrightDto({
    required this.ref,
    required this.name,
    required this.characters,
    required this.albumCount,
    required this.trackCount,
    this.otherNames = const [],
    this.hasPicture = false,
    this.parts = const [],
    this.notPlacedCount = 0,
    this.links = const [],
  });

  final Ref ref;
  final String name;
  final List<NamedRef> characters;
  final int albumCount;
  final int trackCount;
  final List<OtherName> otherNames;
  final bool hasPicture;

  /// Its structure, parents before their children, siblings in order.
  final List<PartDto> parts;

  /// How many of its songs are in none of [parts]. Only meaningful when it
  /// has parts.
  final int notPlacedCount;

  /// The ways between its places on its maps (revision 8).
  final List<PartLinkDto> links;

  Map<String, Object?> toJson() => {
        'ref': ref.toJson(),
        'name': name,
        'otherNames': [for (final n in otherNames) n.toJson()],
        'characters': [for (final c in characters) c.toJson()],
        'albumCount': albumCount,
        'trackCount': trackCount,
        'hasPicture': hasPicture,
        'parts': [for (final p in parts) p.toJson()],
        if (parts.isNotEmpty) 'notPlacedCount': notPlacedCount,
        if (links.isNotEmpty) 'links': [for (final l in links) l.toJson()],
      };
}

/// A way between two places on a franchise's map: a gate, a stag line.
final class PartLinkDto {
  const PartLinkDto({
    required this.from,
    required this.to,
    this.label,
    this.style = 'solid',
    this.oneWay = false,
  });

  final Ref from;
  final Ref to;
  final UntrustedText? label;

  /// `solid` or `dashed`.
  final String style;
  final bool oneWay;

  Map<String, Object?> toJson() => {
        'from': from.toJson(),
        'to': to.toJson(),
        'label': ?label?.toJson(),
        'style': style,
        if (oneWay) 'oneWay': true,
      };
}

/// One part of a franchise's structure: a game, a season, an act, a region.
final class PartDto {
  const PartDto({
    required this.ref,
    required this.name,
    required this.kind,
    required this.copyright,
    this.parent,
    this.position = 0,
    this.releaseDate,
    this.notes,
    this.trackCount = 0,
    this.source = 'user',
    this.tracks,
    this.height,
    this.branchOf,
    this.hasPicture = false,
    this.shape,
    this.links,
  });

  final Ref ref;
  final String name;

  /// An open word: `game`, `season`, `act`, `region`...
  final String kind;
  final Ref copyright;
  final Ref? parent;

  /// Its place among its siblings, 0 first.
  final int position;
  final String? releaseDate;
  final UntrustedText? notes;

  /// Songs directly in it, not in the parts inside it.
  final int trackCount;

  /// `user`, or `auto` for one a rule suggested.
  final String source;

  /// Its songs in order, when asked for one part.
  final List<PartTrackDto>? tracks;

  /// Where it sits on the Path, higher numbers higher up; absent when off it.
  final double? height;

  /// The stop this side path leaves the Path from.
  final Ref? branchOf;

  /// Whether it has a picture of the place (picture.set), shown behind its
  /// tile on the Path.
  final bool hasPicture;

  /// Where it is drawn on its parent's map, as part.setShape takes it
  /// (revision 8); absent when it is not on a map.
  final Map<String, Object?>? shape;

  /// The ways to and from it, when asked for one part (revision 8).
  final List<PartLinkDto>? links;

  Map<String, Object?> toJson() => {
        'ref': ref.toJson(),
        'name': name,
        'kind': kind,
        'copyright': copyright.toJson(),
        'parent': parent?.toJson(),
        'position': position,
        'releaseDate': ?releaseDate,
        'notes': ?notes?.toJson(),
        'trackCount': trackCount,
        'source': source,
        'height': ?height,
        'branchOf': ?branchOf?.toJson(),
        'hasPicture': hasPicture,
        'shape': ?shape,
        if (links != null && links!.isNotEmpty) 'links': [for (final l in links!) l.toJson()],
        if (tracks != null) 'tracks': [for (final t in tracks!) t.toJson()],
      };
}

/// A song in a part, and what it is there.
final class PartTrackDto {
  const PartTrackDto({required this.track, this.role, this.note});

  final NamedRef track;
  final String? role;
  final UntrustedText? note;

  Map<String, Object?> toJson() => {
        ...track.toJson(),
        'role': role,
        'note': ?note?.toJson(),
      };
}

/// One row of the play queue.
final class QueueEntryDto {
  const QueueEntryDto({
    required this.index,
    required this.track,
    required this.title,
    required this.artistLine,
    required this.durationMs,
    this.albumTitle,
    this.isCurrent = false,
    this.isMissing = false,
  });

  final int index;
  final Ref track;
  final String title;
  final String artistLine;
  final int durationMs;
  final String? albumTitle;
  final bool isCurrent;
  final bool isMissing;

  Map<String, Object?> toJson() => _compact({
        'index': index,
        'track': track.toJson(),
        'title': title,
        'artistLine': artistLine,
        'albumTitle': albumTitle,
        'durationMs': durationMs,
        'isCurrent': isCurrent,
        'isMissing': isMissing,
      });
}

/// The player, as `GET /v1/player` and `player.changed` report it.
final class PlayerDto {
  const PlayerDto({
    required this.status,
    required this.positionMs,
    required this.durationMs,
    required this.volume,
    required this.speed,
    required this.repeat,
    required this.shuffled,
    required this.queueIndex,
    required this.queueLength,
    this.track,
    this.error,
  });

  /// `idle`, `loading`, `playing`, `paused`, `completed`, `error`.
  final String status;
  final TrackDto? track;
  final int positionMs;
  final int durationMs;
  final double volume;
  final double speed;

  /// `off`, `all`, `one`.
  final String repeat;
  final bool shuffled;

  /// -1 when nothing is loaded.
  final int queueIndex;
  final int queueLength;
  final String? error;

  Map<String, Object?> toJson() => _compact({
        'status': status,
        'track': track?.toJson(),
        'positionMs': positionMs,
        'durationMs': durationMs,
        'volume': volume,
        'speed': speed,
        'repeat': repeat,
        'shuffled': shuffled,
        'queueIndex': queueIndex,
        'queueLength': queueLength,
        'error': error,
      });
}

/// A slice of a longer list.
final class PageDto<T> {
  const PageDto({
    required this.items,
    required this.offset,
    required this.limit,
    required this.total,
  });

  /// Default and largest page sizes.
  static const defaultLimit = 50;
  static const maxLimit = 200;

  final List<T> items;
  final int offset;
  final int limit;
  final int total;

  Map<String, Object?> toJson(Map<String, Object?> Function(T) item) => {
        'items': [for (final i in items) item(i)],
        'offset': offset,
        'limit': limit,
        'total': total,
      };
}

/// What `GET /v1/info` returns.
final class InfoDto {
  const InfoDto({
    required this.appVersion,
    required this.mode,
    required this.capabilities,
    required this.policy,
    this.version = apiVersion,
    this.revision = apiRevision,
  });

  final int version;
  final int revision;
  final String appVersion;

  /// `release`, `debug` or `profile`.
  final String mode;
  final List<String> capabilities;
  final Map<PolicyTier, TierPolicy> policy;

  Map<String, Object?> toJson() => {
        'api': {'version': version, 'revision': revision},
        'app': {'version': appVersion, 'mode': mode},
        'capabilities': capabilities,
        'policy': {for (final e in policy.entries) e.key.name: e.value.name},
      };

  static InfoDto fromJson(Map<String, Object?> json) {
    final api = (json['api'] as Map?) ?? const {};
    final app = (json['app'] as Map?) ?? const {};
    final policy = (json['policy'] as Map?) ?? const {};
    return InfoDto(
      version: api['version'] as int? ?? apiVersion,
      revision: api['revision'] as int? ?? 0,
      appVersion: app['version'] as String? ?? '',
      mode: app['mode'] as String? ?? 'release',
      capabilities: [
        for (final c in (json['capabilities'] as List?) ?? const []) '$c',
      ],
      policy: {
        for (final e in policy.entries)
          if ((
            PolicyTier.tryParse('${e.key}'),
            TierPolicy.tryParse('${e.value}'),
          )
              case (final tier?, final value?))
            tier: value,
      },
    );
  }
}

/// The body of every error response.
///
/// `{"error": {"code": "not_found", "message": "...", "details": {...}}}`
final class ErrorDto {
  const ErrorDto(this.code, this.message, {this.details = const {}});

  final String code;
  final String message;
  final Map<String, Object?> details;

  Map<String, Object?> toJson() => {
        'error': {'code': code, 'message': message, 'details': details},
      };

  static ErrorDto? tryParse(Object? json) {
    if (json is! Map) return null;
    final error = json['error'];
    if (error is! Map) return null;
    return ErrorDto(
      '${error['code'] ?? ErrorCodes.internal}',
      '${error['message'] ?? ''}',
      details: error['details'] is Map
          ? Map<String, Object?>.from(error['details'] as Map)
          : const {},
    );
  }
}

/// How `POST /v1/player/play` changes the queue.
enum PlayMode {
  /// Replace the queue and start playing.
  replace,

  /// Insert after the current track.
  next,

  /// Add to the end.
  append;

  static PlayMode? tryParse(Object? name) {
    for (final mode in values) {
      if (mode.name == name) return mode;
    }
    return null;
  }
}

/// A playlist as a list shows it. Revision 1.
final class PlaylistSummaryDto {
  const PlaylistSummaryDto({
    required this.ref,
    required this.name,
    required this.kind,
    required this.trackCount,
    this.parent,
    this.description,
    this.childCount = 0,
    this.isPinned = false,
  });

  final Ref ref;
  final String name;

  /// `manual` (hand-made: takes tracks from apps), `smart` (a query),
  /// `hybrid`, or `folder` (holds playlists).
  final String kind;
  final int trackCount;

  /// The folder it is in.
  final Ref? parent;
  final UntrustedText? description;
  final int childCount;
  final bool isPinned;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'name': name,
        'kind': kind,
        'trackCount': trackCount,
        'parent': parent?.toJson(),
        'description': description?.toJson(),
        'childCount': childCount,
        'isPinned': isPinned,
      });
}

/// One playlist with a page of its tracks, in its own order. Revision 1.
final class PlaylistDto {
  const PlaylistDto({required this.summary, required this.tracks, this.children = const []});

  final PlaylistSummaryDto summary;
  final PageDto<TrackDto> tracks;

  /// For a folder: the playlists in it.
  final List<NamedRef> children;

  Map<String, Object?> toJson() => {
        ...summary.toJson(),
        'children': [for (final c in children) c.toJson()],
        'tracks': tracks.toJson((t) => t.toJson()),
      };
}

/// A tag as a list shows it. Revision 1.
final class TagSummaryDto {
  const TagSummaryDto({required this.ref, required this.name, required this.trackCount, this.category});

  final Ref ref;
  final String name;

  /// Tracks carrying it, directly or through their album or a playlist.
  final int trackCount;
  final String? category;

  Map<String, Object?> toJson() => _compact({
        'ref': ref.toJson(),
        'name': name,
        'category': category,
        'trackCount': trackCount,
      });
}

/// One tag and what carries it. Revision 1.
final class TagDto {
  const TagDto({required this.summary, required this.artists, required this.albums, required this.tracks});

  final TagSummaryDto summary;
  final List<NamedRef> artists;
  final List<NamedRef> albums;
  final PageDto<TrackDto> tracks;

  Map<String, Object?> toJson() => {
        ...summary.toJson(),
        'artists': [for (final a in artists) a.toJson()],
        'albums': [for (final a in albums) a.toJson()],
        'tracks': tracks.toJson((t) => t.toJson()),
      };
}

/// One lyrics document of a track. Revision 1.
final class LyricsDocumentDto {
  const LyricsDocumentDto({
    required this.format,
    required this.text,
    this.language,
    this.linked = false,
    this.offsetMs = 0,
  });

  /// Null for the original; a language code for a translation.
  final String? language;

  /// `markdown`, `lrc` or `plainText`.
  final String format;
  final UntrustedText text;

  /// Read from a file next to the audio, which the app follows.
  final bool linked;
  final int offsetMs;

  Map<String, Object?> toJson() => _compact({
        'language': language,
        'format': format,
        'linked': linked,
        'offsetMs': offsetMs == 0 ? null : offsetMs,
        'text': text.toJson(),
      });
}
