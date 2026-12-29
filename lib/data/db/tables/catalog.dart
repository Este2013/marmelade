import 'package:drift/drift.dart';

import '../enums.dart';
import 'images.dart';
import 'library.dart';

/// A performer: a person, a group, an orchestra, or a fictional character.
///
/// Groups live in this same table rather than a separate one. That is what
/// makes "credit a group as the artist of a track" and "credit a person as the
/// artist of a track" the same operation, and lets group membership be a plain
/// self-relation (see [ArtistMemberships]).
@TableIndex(name: 'idx_artists_name_key', columns: {#nameKey})
@TableIndex(name: 'idx_artists_kind', columns: {#kind})
@TableIndex(name: 'idx_artists_copyright', columns: {#copyrightId})
class Artists extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The canonical, true name, displayed as-is.
  TextColumn get name => text()();

  /// [name] normalised for matching: case-folded, width-folded, accents and
  /// punctuation stripped. Never displayed. See `domain/text/normalize.dart`.
  TextColumn get nameKey => text()();

  /// Optional explicit sort name ("Beatles, The").
  TextColumn get sortName => text().nullable()();

  TextColumn get kind =>
      textEnum<ArtistKind>().withDefault(const Constant('unknown'))();

  /// Free-text qualifier separating same-named artists ("UK punk band").
  TextColumn get disambiguation => text().nullable()();

  /// Markdown biography / notes.
  TextColumn get description => text().nullable()();

  IntColumn get imageId => integer()
      .nullable()
      .references(Images, #id, onDelete: KeyAction.setNull)();

  /// The franchise a fictional character belongs to.
  ///
  /// Only meaningful for an artist of kind [ArtistKind.character], and only read
  /// as such. It stays on the row when the kind is changed away and back, so
  /// flipping a setting does not quietly forget a link that took effort to make.
  IntColumn get copyrightId => integer()
      .nullable()
      .references(Copyrights, #id, onDelete: KeyAction.setNull)();

  /// When true, the credit splitter must never break this name apart, even
  /// though it contains what looks like a separator. This is what keeps
  /// "AC/DC", "Simon & Garfunkel" and "Earth, Wind & Fire" whole.
  BoolColumn get neverSplit => boolean().withDefault(const Constant(false))();

  /// Of lesser importance: left out of the artists list, and last in a search.
  /// Everything else about them, their page and their credits, is as usual.
  BoolColumn get isHidden => boolean().withDefault(const Constant(false))();

  /// Set once the user has reviewed this artist. Verified rows are never
  /// silently rewritten by a rescan.
  BoolColumn get isVerified => boolean().withDefault(const Constant(false))();

  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();

  @override
  List<Set<Column>> get uniqueKeys => [
        // The same name is allowed only when disambiguated.
        {nameKey, disambiguation},
      ];
}

/// An additional searchable name for an artist.
///
/// This is how a Japanese-named artist stays reachable from a Latin keyboard:
/// the artist row for the native name carries an [AliasKind.romanization]
/// alias, and both feed the search index.
@TableIndex(name: 'idx_artist_aliases_key', columns: {#aliasKey})
class ArtistAliases extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get artistId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  TextColumn get alias => text()();

  /// Normalised form of [alias], for matching.
  TextColumn get aliasKey => text()();

  TextColumn get kind =>
      textEnum<AliasKind>().withDefault(const Constant('alias'))();

  /// BCP-47 language tag, when the alias is script- or language-specific.
  TextColumn get locale => text().nullable()();

  TextColumn get source =>
      textEnum<DataSource>().withDefault(const Constant('user'))();

  DateTimeColumn get createdAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();

  @override
  List<Set<Column>> get uniqueKeys => [
        {artistId, aliasKey},
      ];
}

/// An external link shown on an artist page.
class ArtistLinks extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get artistId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  TextColumn get url => text()();
  TextColumn get label => text().nullable()();
  TextColumn get kind =>
      textEnum<LinkKind>().withDefault(const Constant('other'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Membership of an artist in a group. A self-relation on [Artists].
///
/// Lets a group page list its members, a member page list their groups, and a
/// search for a member surface the group's work.
@TableIndex(name: 'idx_memberships_member', columns: {#memberId})
class ArtistMemberships extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The group. Expected to be [ArtistKind.group] or [ArtistKind.orchestra],
  /// though this is not enforced.
  @ReferenceName('membersOfThisGroup')
  IntColumn get groupId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  @ReferenceName('groupsThisArtistIsIn')
  IntColumn get memberId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  /// Instrument or function within the group.
  TextColumn get role => text().nullable()();

  IntColumn get fromYear => integer().nullable()();
  IntColumn get toYear => integer().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {groupId, memberId, role},
      ];
}

/// A release: album, EP, single, compilation, soundtrack.
@TableIndex(name: 'idx_albums_name_key', columns: {#nameKey})
@TableIndex(name: 'idx_albums_album_artist', columns: {#albumArtistId})
@TableIndex(name: 'idx_albums_copyright', columns: {#copyrightId})
class Albums extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get title => text()();

  /// Normalised [title], for matching.
  TextColumn get nameKey => text()();

  TextColumn get sortTitle => text().nullable()();

  TextColumn get kind =>
      textEnum<AlbumKind>().withDefault(const Constant('unknown'))();

  /// Release date, stored as separate parts because tags routinely carry only
  /// a year, and inventing a month and day would be a lie.
  IntColumn get releaseYear => integer().nullable()();
  IntColumn get releaseMonth => integer().nullable()();
  IntColumn get releaseDay => integer().nullable()();

  /// The album's primary artist. Null for genuine various-artists releases.
  IntColumn get albumArtistId => integer()
      .nullable()
      .references(Artists, #id, onDelete: KeyAction.setNull)();

  BoolColumn get isVariousArtists =>
      boolean().withDefault(const Constant(false))();

  IntColumn get totalTracks => integer().nullable()();
  IntColumn get totalDiscs => integer().nullable()();

  TextColumn get description => text().nullable()();

  IntColumn get imageId => integer()
      .nullable()
      .references(Images, #id, onDelete: KeyAction.setNull)();

  /// The franchise this release belongs to -- an anime's soundtrack, a game's
  /// arrangement album. Its songs belong to it too unless they say otherwise.
  IntColumn get copyrightId => integer()
      .nullable()
      .references(Copyrights, #id, onDelete: KeyAction.setNull)();

  /// Directory the album was discovered in. A hint for re-matching and for
  /// finding sidecar artwork, not an authority.
  TextColumn get folderHint => text().nullable()();

  TextColumn get label => text().nullable()();
  TextColumn get catalogNumber => text().nullable()();

  BoolColumn get isVerified => boolean().withDefault(const Constant(false))();
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
}

/// An additional searchable name for an album.
@TableIndex(name: 'idx_album_aliases_key', columns: {#aliasKey})
class AlbumAliases extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get albumId =>
      integer().references(Albums, #id, onDelete: KeyAction.cascade)();
  TextColumn get alias => text()();
  TextColumn get aliasKey => text()();
  TextColumn get kind =>
      textEnum<AliasKind>().withDefault(const Constant('alias'))();
  TextColumn get locale => text().nullable()();
  TextColumn get source =>
      textEnum<DataSource>().withDefault(const Constant('user'))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {albumId, aliasKey},
      ];
}

/// A song: the logical work, independent of which files hold it.
@TableIndex(name: 'idx_tracks_album', columns: {#albumId})
@TableIndex(name: 'idx_tracks_copyright', columns: {#copyrightId})
@TableIndex(name: 'idx_tracks_name_key', columns: {#nameKey})
@TableIndex(name: 'idx_tracks_last_played', columns: {#lastPlayedAt})
class Tracks extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get title => text()();

  /// Normalised [title], for matching and duplicate detection.
  TextColumn get nameKey => text()();

  TextColumn get sortTitle => text().nullable()();

  IntColumn get albumId => integer()
      .nullable()
      .references(Albums, #id, onDelete: KeyAction.setNull)();

  IntColumn get discNo => integer().nullable()();
  IntColumn get trackNo => integer().nullable()();

  IntColumn get durationMs => integer().nullable()();

  IntColumn get releaseYear => integer().nullable()();

  RealColumn get bpm => real().nullable()();

  /// Musical key as tagged ("F#m", "8A").
  TextColumn get initialKey => text().nullable()();

  TextColumn get comment => text().nullable()();

  /// Markdown notes the user attached to this track.
  TextColumn get notes => text().nullable()();

  /// 0-100. Null means unrated, which is distinct from a rating of zero.
  IntColumn get rating => integer().nullable()();

  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();

  IntColumn get playCount => integer().withDefault(const Constant(0))();
  IntColumn get skipCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();

  /// Track-specific artwork, which wins over the album's and the artist's.
  IntColumn get imageId => integer()
      .nullable()
      .references(Images, #id, onDelete: KeyAction.setNull)();

  /// The franchise this song belongs to, when it is not the one its album
  /// belongs to -- or when it has no album. See `v_track_copyrights` for how a
  /// song's franchises are worked out from this, its album and its characters.
  IntColumn get copyrightId => integer()
      .nullable()
      .references(Copyrights, #id, onDelete: KeyAction.setNull)();

  /// Which file to play when several hold this track. Null means "decide by
  /// the quality preference in settings".
  IntColumn get preferredFileId => integer()
      .nullable()
      .references(MediaFiles, #id, onDelete: KeyAction.setNull)();

  BoolColumn get isVerified => boolean().withDefault(const Constant(false))();

  DateTimeColumn get addedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
}

/// An additional searchable name for a track.
@TableIndex(name: 'idx_track_aliases_key', columns: {#aliasKey})
class TrackAliases extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get trackId =>
      integer().references(Tracks, #id, onDelete: KeyAction.cascade)();
  TextColumn get alias => text()();
  TextColumn get aliasKey => text()();
  TextColumn get kind =>
      textEnum<AliasKind>().withDefault(const Constant('alias'))();
  TextColumn get locale => text().nullable()();
  TextColumn get source =>
      textEnum<DataSource>().withDefault(const Constant('user'))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {trackId, aliasKey},
      ];
}

/// An artist's contribution to a track.
///
/// This table is the point of the whole schema. A track tagged
/// `artist = "Camellia x Nanahira"` becomes two rows here, both
/// [CreditRole.mainArtist], each pointing at a real artist row - which is
/// exactly why searching for either name finds the track.
///
/// [creditedAs] preserves the original spelling for *this* credit, so the
/// track can still be displayed the way its file spelled it while linking to
/// the canonical artist.
@TableIndex(name: 'idx_track_credits_artist', columns: {#artistId})
@TableIndex(name: 'idx_track_credits_role', columns: {#role})
class TrackCredits extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get trackId =>
      integer().references(Tracks, #id, onDelete: KeyAction.cascade)();

  IntColumn get artistId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  TextColumn get role =>
      textEnum<CreditRole>().withDefault(const Constant('mainArtist'))();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// How this artist was spelled on this particular track.
  TextColumn get creditedAs => text().nullable()();

  TextColumn get source =>
      textEnum<DataSource>().withDefault(const Constant('fileMetadata'))();

  /// 0.0-1.0 for inferred credits. Low-confidence credits surface in the
  /// review queue instead of being applied silently.
  RealColumn get confidence => real().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {trackId, artistId, role},
      ];
}

/// An artist's contribution to an album. Same shape as [TrackCredits].
@TableIndex(name: 'idx_album_credits_artist', columns: {#artistId})
class AlbumCredits extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get albumId =>
      integer().references(Albums, #id, onDelete: KeyAction.cascade)();

  IntColumn get artistId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  TextColumn get role =>
      textEnum<CreditRole>().withDefault(const Constant('mainArtist'))();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get creditedAs => text().nullable()();
  TextColumn get source =>
      textEnum<DataSource>().withDefault(const Constant('fileMetadata'))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {albumId, artistId, role},
      ];
}

/// A franchise or work that music belongs to: an anime, a game, a series.
///
/// The thing that character songs and soundtracks have in common, which a tag
/// can only gesture at. A copyright has a picture and a name of its own, owns
/// fictional characters ([Artists.copyrightId], kind [ArtistKind.character]),
/// and gathers albums and songs -- directly, through an album, or through a
/// character credited on them (see `v_track_copyrights`).
///
/// Nothing here is read out of files, so there is no scan to second-guess it and
/// no verified flag: a copyright exists because somebody made one.
class Copyrights extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text()();

  /// [name] normalised for matching. Unique: two franchises with the same name
  /// are the same franchise as far as every lookup is concerned, and a picker
  /// that offered both would be offering a coin toss.
  TextColumn get nameKey => text().unique()();

  /// Markdown notes, as on an artist or an album.
  TextColumn get description => text().nullable()();

  IntColumn get imageId => integer()
      .nullable()
      .references(Images, #id, onDelete: KeyAction.setNull)();

  DateTimeColumn get createdAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
}

/// An additional searchable name for a copyright: the title in its original
/// script, a romanisation, the abbreviation everybody uses.
@TableIndex(name: 'idx_copyright_aliases_key', columns: {#aliasKey})
class CopyrightAliases extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get copyrightId =>
      integer().references(Copyrights, #id, onDelete: KeyAction.cascade)();
  TextColumn get alias => text()();
  TextColumn get aliasKey => text()();
  TextColumn get kind =>
      textEnum<AliasKind>().withDefault(const Constant('alias'))();
  TextColumn get locale => text().nullable()();
  TextColumn get source =>
      textEnum<DataSource>().withDefault(const Constant('user'))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {copyrightId, aliasKey},
      ];
}

/// Who performs a fictional character: the real artists behind it.
///
/// A character is an artist ([ArtistKind.character]) and so is the person who
/// voices them, which is what lets "Madoka Kaname" and "Aoi Yuki" each have a
/// page, a picture and credits of their own. This is the link between the two.
/// Many to many, because a character is voiced by different people in different
/// versions and one voice actor plays a good many characters.
@TableIndex(name: 'idx_character_voices_actor', columns: {#actorId})
class CharacterVoices extends Table {
  IntColumn get id => integer().autoIncrement()();

  @ReferenceName('voicesOfThisCharacter')
  IntColumn get characterId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  @ReferenceName('charactersThisArtistVoices')
  IntColumn get actorId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  /// Which of a character's voices is listed first.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {characterId, actorId},
      ];
}

/// A piece of a franchise's structure: a game, a season, an act, a region, a
/// floor -- what its songs are arranged under on its page.
///
/// A tree per franchise, as deep as it needs to be: Hollow Knight > Hallownest
/// > Greenpath. [kind] is an open word rather than an enum: the app knows some
/// (`game`, `season`, `act`, `region`, ...) and draws them better, and treats
/// any other as a plain heading, so a franchise that needs a new kind of part
/// does not have to wait for a release.
@TableIndex(name: 'idx_copyright_parts_copyright', columns: {#copyrightId})
@TableIndex(name: 'idx_copyright_parts_parent', columns: {#parentId})
class CopyrightParts extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get copyrightId =>
      integer().references(Copyrights, #id, onDelete: KeyAction.cascade)();

  /// The part this one is inside; null at the top. Deleting a part takes the
  /// parts inside it along: they only meant something there.
  @ReferenceName('childParts')
  IntColumn get parentId => integer()
      .nullable()
      .references(CopyrightParts, #id, onDelete: KeyAction.cascade)();

  TextColumn get kind => text().withDefault(const Constant('part'))();
  TextColumn get name => text()();

  /// Order among its siblings.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// When it came out, as precisely as known: `2013`, `2013-04` or
  /// `2013-04-05`.
  TextColumn get releaseDate => text().nullable()();

  /// Markdown, as on an artist or an album.
  TextColumn get notes => text().nullable()();

  /// Where it sits on the franchise's Path: higher numbers higher up, so a
  /// climb counts up (0, 1, 2...) and a descent down (0, -1, -2...). Parts
  /// beside one another at the same height are a fork: one or the other.
  /// Null keeps it off the Path.
  RealColumn get height => real().nullable()();

  /// The part a side path leaves the Path from: a secret floor off a
  /// chamber. Null for a part on the Path itself.
  @ReferenceName('branchParts')
  IntColumn get branchOf => integer()
      .nullable()
      .references(CopyrightParts, #id, onDelete: KeyAction.setNull)();

  /// A picture of the place: what a stop's tile on the Path shows behind its
  /// name. Kept as it came, not made square -- a place is wide. Null falls
  /// back to its songs' cover.
  IntColumn get imageId => integer()
      .nullable()
      .references(Images, #id, onDelete: KeyAction.setNull)();

  /// Where it is drawn on its parent's map, as JSON: a node
  /// (`{"node": [x, y], "size": 40}`) or an outline
  /// (`{"outline": [[x, y], ...], "smooth": true}`), with an optional
  /// `border`, `fill` and `label`. See `MapShape`. Null keeps it off the map.
  TextColumn get mapShape => text().nullable()();

  /// `user` for a part someone made, `auto` for one a rule suggested -- which a
  /// rule may redo, and a person's never.
  TextColumn get source => text().withDefault(const Constant('user'))();

  DateTimeColumn get createdAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
}

/// A way between two places on a map: a gate, a stag station's line, a tram.
/// Drawn between the two when they are on the same map.
///
/// One link per pair of places, whichever way round it was made; [oneWay]
/// says it only goes from [fromPartId] to [toPartId].
@TableIndex(name: 'idx_part_links_to', columns: {#toPartId})
class PartLinks extends Table {
  IntColumn get id => integer().autoIncrement()();

  @ReferenceName('linksFrom')
  IntColumn get fromPartId =>
      integer().references(CopyrightParts, #id, onDelete: KeyAction.cascade)();

  @ReferenceName('linksTo')
  IntColumn get toPartId =>
      integer().references(CopyrightParts, #id, onDelete: KeyAction.cascade)();

  /// What the way is called, when it has a name: "Gate to Shoreline".
  TextColumn get label => text().nullable()();

  /// `solid` or `dashed` (a hidden or secret way).
  TextColumn get style => text().withDefault(const Constant('solid'))();
  BoolColumn get oneWay => boolean().withDefault(const Constant(false))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {fromPartId, toPartId},
      ];
}

/// A song's place in a part, and what it is there: the opening, a boss fight,
/// the area's theme.
///
/// A song can be in several parts (the same boss in two games, a region shared
/// by two campaigns), and in each with its own [role].
@TableIndex(name: 'idx_copyright_part_tracks_track', columns: {#trackId})
class CopyrightPartTracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get partId =>
      integer().references(CopyrightParts, #id, onDelete: KeyAction.cascade)();
  IntColumn get trackId =>
      integer().references(Tracks, #id, onDelete: KeyAction.cascade)();

  /// An open word, like [CopyrightParts.kind]: `opening`, `boss`, `area`...
  TextColumn get role => text().nullable()();

  /// Order within the part.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get note => text().nullable()();
  TextColumn get source => text().withDefault(const Constant('user'))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {partId, trackId},
      ];
}

/// Who a song is *about*: Lune's theme, a boss's battle music, a character's
/// demo. The link says "this is X's song" without saying X sings it -- so it
/// never counts as a credit: it is not on the artist's All tracks, not on a
/// voice actor's, and does not make the song a franchise's. The Cast view
/// reads it next to the songs a character sings.
///
/// Usually a character, but any artist can be a song's subject (a tribute to a
/// real person reads the same).
@TableIndex(name: 'idx_track_subjects_artist', columns: {#artistId})
class TrackSubjects extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get trackId =>
      integer().references(Tracks, #id, onDelete: KeyAction.cascade)();

  @ReferenceName('songsAboutThisArtist')
  IntColumn get artistId =>
      integer().references(Artists, #id, onDelete: KeyAction.cascade)();

  /// Which of a song's subjects is named first.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {trackId, artistId},
      ];
}

/// Songs that are versions of one another: an original and its instrumental,
/// its remixes, a music-box arrangement, the same recording on a second album.
///
/// Not tied to a franchise or an album: a group can hold songs from anywhere
/// in the library. [kind] is an open word like a part's: `versions` (the
/// default, and the one the app shows as a song's other versions) and `thread`
/// (a looser family -- a leitmotif heard through a soundtrack, in order) so
/// far.
class VersionGroups extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get kind => text().withDefault(const Constant('versions'))();

  /// What the song is called with no version in its name: "Alicia", not
  /// "Alicia (Music Box)".
  TextColumn get name => text()();
  TextColumn get notes => text().nullable()();

  /// `user` or `auto`, as on a part.
  TextColumn get source => text().withDefault(const Constant('user'))();

  DateTimeColumn get createdAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();
}

/// A song in a version group, and which version it is.
@TableIndex(name: 'idx_version_group_tracks_track', columns: {#trackId})
class VersionGroupTracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get groupId =>
      integer().references(VersionGroups, #id, onDelete: KeyAction.cascade)();
  IntColumn get trackId =>
      integer().references(Tracks, #id, onDelete: KeyAction.cascade)();

  /// Which version this is, as a short label: `Instrumental`, `Music Box`,
  /// `Kubbi Remix`, `Shopkeeper`. Null for the original -- and a group can
  /// have more than one, when the same recording came out twice.
  TextColumn get variant => text().nullable()();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get note => text().nullable()();
  TextColumn get source => text().withDefault(const Constant('user'))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {groupId, trackId},
      ];
}

/// How a kind of version shows where there is no room for its name: an
/// icon, or the picture of the song's artist or album. Keyed by the label,
/// folded, so "Instrumental" is chosen once for the whole library.
@DataClassName('VersionLookRow')
class VersionLooks extends Table {
  TextColumn get labelKey => text()();

  /// The label as it was written when the look was chosen.
  TextColumn get label => text()();

  /// One of the icons the picker offers, by name.
  TextColumn get icon => text().nullable()();

  /// `artist` or `album`: the song's own picture, which wins over [icon].
  TextColumn get picture => text().nullable()();

  DateTimeColumn get updatedAt =>
      dateTime().clientDefault(() => DateTime.now().toUtc())();

  @override
  Set<Column> get primaryKey => {labelKey};
}
