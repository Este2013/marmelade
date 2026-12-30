/// Enumerations stored in the database as text.
///
/// These are persisted by *name*, so renaming a value is a breaking schema
/// change. Add new values at the end and never reuse a removed name.
library;

import '../../l10n/tr.dart';

// Separators are domain knowledge, not storage detail; re-exported here so
// table definitions keep a single enum import.
export '../../domain/credits/separator.dart' show SeparatorKind;

/// What kind of entity an artist row represents.
///
/// Groups are artists too: a group can be credited on a track or album exactly
/// like a person, and can additionally have members (see `ArtistMemberships`).
enum ArtistKind {
  person,
  group,
  orchestra,

  /// Fictional performers - vocal synths, in-universe bands, VTuber personas.
  character,
  unknown,
}

/// Why an alternative name exists. Drives how aliases are displayed and how
/// aggressively they are trusted when matching file metadata.
enum AliasKind {
  /// A genuinely different name for the same entity.
  alias,

  /// Latin-script rendering of a non-Latin name ("PinocchioP" for ピノキオピー).
  romanization,

  /// The name in its original script.
  nativeScript,

  /// "EWF" for "Earth, Wind & Fire".
  abbreviation,

  /// A common misspelling, kept so searches for it still land.
  misspelling,

  /// A name the entity used previously.
  formerName,

  /// Name used purely for sorting ("Beatles, The").
  sortName,
}

/// Category of an external link, used to pick an icon.
enum LinkKind {
  website,
  youtube,
  twitter,
  bluesky,
  mastodon,
  bandcamp,
  booth,
  soundcloud,
  spotify,
  appleMusic,
  amazonMusic,
  ototoy,
  niconico,
  pixiv,
  musicbrainz,
  vgmdb,
  wikipedia,
  other,
}

/// Release type of an album.
enum AlbumKind {
  album,
  ep,
  single,
  compilation,
  soundtrack,
  live,
  remixAlbum,
  demo,
  mixtape,
  unknown,
}

/// How an artist contributed to a track or album.
///
/// [mainArtist] is the primary credit and drives default display and grouping;
/// everything else is supplementary.
enum CreditRole {
  mainArtist,
  featured,
  composer,
  lyricist,
  arranger,
  producer,
  remixer,
  vocalist,
  performer,
  conductor,
  band,

  /// Artist of the work this track is a cover or arrangement of.
  originalArtist,
  illustrator,
  mixEngineer,
  masteringEngineer,
  other,
}

/// Where a piece of information came from. Anything marked [user] is never
/// overwritten by a rescan.
enum DataSource {
  /// Read straight out of the file's tags.
  fileMetadata,

  /// Entered or corrected by the user.
  user,

  /// Produced by splitting a multi-artist credit string.
  inferredFromSplit,

  /// Guessed from the file or folder name.
  inferredFromPath,

  /// Produced by a rule the app learned from an earlier user correction.
  learnedRule,
}

/// Lifecycle of a file the library knows about.
enum FileStatus {
  /// Seen on disk at its recorded location.
  present,

  /// Recorded but not found on the last scan. Kept, not deleted, so play
  /// counts and edits survive a disconnected drive.
  missing,

  /// Taken off this device on purpose, with the song still on another one. Not
  /// missing: nothing is wrong, and it can be fetched again.
  away,

  /// Discovered but not yet parsed.
  pendingScan,

  /// Found but could not be read or parsed.
  unreadable,

  /// Recognised as not being a supported audio file.
  unsupported,
}

/// Where an image came from.
enum ImageKind {
  /// Extracted from a tag inside an audio file.
  embedded,

  /// A separate image file found next to the audio ("cover.jpg").
  sidecar,

  /// Supplied by the user.
  userProvided,
}

/// What an image depicts, so the right one is picked when several exist.
enum ImageRole {
  front,
  back,
  disc,
  booklet,
  artist,
  banner,
  logo,
  other,
}

/// Kind of playlist.
/// How a playlist's tracks are ordered on screen.
enum PlaylistSort {
  /// The order they were put there, which is the default: a playlist is a
  /// sequence somebody built, and rearranging it by default would throw that
  /// away.
  added,

  /// An order arranged by hand, by dragging.
  custom,

  title,
  artist,
  album,
  releaseYear,
  duration,
  rating,
  playCount,
  random;

  /// What to call it in a menu.
  String get label => switch (this) {
        PlaylistSort.added => tr('As added'),
        PlaylistSort.custom => tr('Custom order'),
        PlaylistSort.title => tr('Title'),
        PlaylistSort.artist => tr('Artist'),
        PlaylistSort.album => tr('Album'),
        PlaylistSort.releaseYear => tr('Release year'),
        PlaylistSort.duration => tr('Length'),
        PlaylistSort.rating => tr('Rating'),
        PlaylistSort.playCount => tr('Times played'),
        PlaylistSort.random => tr('Shuffled'),
      };

  static PlaylistSort of(String name) =>
      PlaylistSort.values.where((s) => s.name == name).firstOrNull ??
      PlaylistSort.added;
}

/// What a playlist's tracks are grouped under.
enum PlaylistGrouping {
  none,
  album,
  artist,
  releaseYear;

  String get label => switch (this) {
        PlaylistGrouping.none => tr('No groups'),
        PlaylistGrouping.album => tr('By album'),
        PlaylistGrouping.artist => tr('By artist'),
        PlaylistGrouping.releaseYear => tr('By year'),
      };

  static PlaylistGrouping of(String name) =>
      PlaylistGrouping.values.where((g) => g.name == name).firstOrNull ??
      PlaylistGrouping.none;
}

enum PlaylistKind {
  /// Explicit, ordered list of tracks the user curated.
  manual,

  /// Defined by a search query; re-evaluated as the library changes.
  smart,

  /// A smart query plus manual additions and exclusions.
  hybrid,

  /// Contains only other playlists; used purely for organisation.
  folder,
}

/// Storage format of a lyrics document.
enum LyricsFormat {
  /// Markdown, optionally with `[mm:ss.cc]` timestamps for syncing.
  markdown,

  /// Standard LRC.
  lrc,
  plainText,
}

/// What put a track into the play queue.
enum QueueSource {
  user,
  album,
  playlist,
  artist,
  tag,

  /// Played from a franchise's page.
  copyright,
  shuffle,
  search,

  /// Appended automatically when the queue ran dry.
  autoplay,
}

/// What started a library scan.
enum ScanTrigger {
  manual,
  startup,
  fileWatcher,
  folderAdded,
  scheduled,
  remoteCommand,
}

/// Outcome of a library scan.
enum ScanStatus { running, completed, failed, cancelled }

/// Something a scan could not resolve on its own.
enum ScanIssueKind {
  unreadableFile,
  unsupportedFormat,
  missingTags,

  /// A credit string the splitter was not confident about.
  ambiguousCredit,

  /// Two files claim to be the same track.
  duplicateContent,
  artworkFailed,
  permissionDenied,
}

/// How a home-page section lays its items out.
enum HomeLayout {
  /// A vertical list, capped at ten rows with a way through to the rest.
  list,

  /// List rows laid out side by side in as many columns as the width holds,
  /// each column stretched so the rows fill the whole line. Between the two
  /// others: a row's name and details, a grid's use of the width. Stored by
  /// name, so adding it needed no migration; a build that predates it reads
  /// the name it does not know as a grid.
  columns,

  /// A grid of artwork tiles.
  grid;

  String get label => switch (this) {
        HomeLayout.list => tr('List'),
        HomeLayout.columns => tr('Columns'),
        HomeLayout.grid => tr('Grid'),
      };
}

/// Where a home-page section's contents come from.
enum HomeSectionSource {
  /// Items the user put there by hand.
  curated,

  /// Computed from listening history rather than stored.
  recentlyPlayed,

  /// Whatever has been marked as a favourite, one section per kind.
  ///
  /// Three values rather than one mixed list because a favourite is a flag
  /// on a song, an album or an artist separately, and a section capped at a
  /// few dozen tiles cannot show all three fairly: the first kind alphabetically
  /// would take every slot. Picking one also keeps the tiles all the same
  /// shape, which is how a grid reads best.
  favouriteTracks,
  favouriteAlbums,
  favouriteArtists;

  /// Whether the section's contents can be edited item by item.
  ///
  /// A computed section has no items to rearrange -- its order is a fact
  /// about what was played, and letting it be dragged would promise something
  /// the next play would silently undo.
  bool get isCurated => this == HomeSectionSource.curated;

  /// What a favourites section is made of, or null for every other source.
  HomeItemKind? get favouriteKind => switch (this) {
        HomeSectionSource.favouriteTracks => HomeItemKind.track,
        HomeSectionSource.favouriteAlbums => HomeItemKind.album,
        HomeSectionSource.favouriteArtists => HomeItemKind.artist,
        HomeSectionSource.curated || HomeSectionSource.recentlyPlayed => null,
      };

  String get label => switch (this) {
        HomeSectionSource.curated => tr('Chosen by hand'),
        HomeSectionSource.recentlyPlayed => tr('Recently played'),
        HomeSectionSource.favouriteTracks => tr('Favourite songs'),
        HomeSectionSource.favouriteAlbums => tr('Favourite albums'),
        HomeSectionSource.favouriteArtists => tr('Favourite artists'),
      };
}

/// What one item on the home page points at.
///
/// [collection] is both halves of "a hand-picked list of songs" and "a tile
/// that opens into more tiles": a collection holding tracks is the former,
/// one holding anything else is the latter, and the difference needs no
/// separate kind because nothing treats them differently.
enum HomeItemKind {
  album,
  artist,

  /// A franchise -- an anime, a game, a series -- pinned as a tile that opens
  /// its page and plays everything that belongs to it.
  ///
  /// Stored by name like every other kind, so it needed no migration: a page
  /// written before it existed reads exactly as it did.
  copyright,
  playlist,
  track,

  /// A container for other items, nestable without limit.
  ///
  /// Named "collection" rather than "group" because this app already uses
  /// "group" for a band -- an [ArtistKind] -- and a home page holding both
  /// would be using one word for two unrelated things.
  collection,

  /// A smart query, resolved to tracks when the section is shown.
  query;

  /// Whether this kind is drawn as a circle rather than a rounded square.
  ///
  /// The visual code is the library's, not the home page's: round means a
  /// person everywhere else in the app, and a home page that broke that
  /// would be teaching a second vocabulary for the same things.
  bool get isRound => this == HomeItemKind.artist;

  String get label => switch (this) {
        HomeItemKind.album => tr('Album'),
        HomeItemKind.artist => tr('Artist'),
        HomeItemKind.copyright => tr('Copyright'),
        HomeItemKind.playlist => tr('Playlist'),
        HomeItemKind.track => tr('Song'),
        HomeItemKind.collection => tr('Collection'),
        HomeItemKind.query => tr('Search'),
      };
}

/// What a home-page search is looking for.
///
/// The query grammar itself only ever describes *tracks* -- `tag:hardcore`,
/// `artist:Nanahira`, `added:<30d` are all properties of a song. This is the
/// second half of the sentence the UI writes: "albums where tag:hardcore"
/// means the albums that contain such a song, and "artists where ..." the
/// people credited on one.
enum HomeQueryType {
  /// Everything the query implies: the albums, then the artists, then the
  /// songs. Deliberately the broad answer rather than a clever mixture --
  /// anybody who wants it narrower has four narrower options.
  any,

  album,
  artist,
  playlist,
  track;

  /// The word the UI puts in front of "where".
  String get label => switch (this) {
        HomeQueryType.any => tr('Any'),
        HomeQueryType.album => tr('Albums'),
        HomeQueryType.artist => tr('Artists'),
        HomeQueryType.playlist => tr('Playlists'),
        HomeQueryType.track => tr('Songs'),
      };
}

/// How a home-page search orders what it found.
///
/// Its own enum rather than a reuse of [PlaylistSort] or `LibrarySort`,
/// because this is the one place the available options depend on *what was
/// asked for*: a release year means nothing for an artist, a track count
/// means nothing for a single song, and offering either would be offering an
/// order that cannot be obeyed. See [HomeQuerySort.forType].
///
/// Each value names one direction only -- the one that is obviously meant,
/// newest first and longest first -- and reversing is a separate flag on the
/// search. A pair of values per order would be ten more entries in a menu
/// to say what one button already says, which is what `nameDescending` was
/// before it became [descendsByNature] plus that flag.
enum HomeQuerySort {
  /// Whatever order the rule itself produced. The default, and the only one
  /// that is never wrong: a query written `added:<30d` already has an
  /// opinion, and overriding it by default would discard that.
  matched,

  name,
  recentlyAdded,
  recentlyPlayed,
  mostPlayed,
  releaseYear,
  trackCount,
  duration,
  random;

  String get label => switch (this) {
        HomeQuerySort.matched => tr('As found'),
        HomeQuerySort.name => tr('Name'),
        HomeQuerySort.recentlyAdded => tr('Recently added'),
        HomeQuerySort.recentlyPlayed => tr('Recently played'),
        HomeQuerySort.mostPlayed => tr('Most played'),
        HomeQuerySort.releaseYear => tr('Release year'),
        HomeQuerySort.trackCount => tr('Number of songs'),
        HomeQuerySort.duration => tr('Length'),
        HomeQuerySort.random => tr('Shuffled'),
      };

  /// Whether this order counts down rather than up when nobody inverts it.
  ///
  /// "Recently added" means newest first or it means nothing, and the same
  /// goes for most played, release year and length -- asking for them and
  /// getting the oldest, least played or shortest first would be a trick.
  /// Names are the exception: A to Z is where a list of names starts.
  ///
  /// Kept here rather than in the two ORDER BY builders because it is a fact
  /// about what the order *means*, not about which column holds it, and the
  /// builders would otherwise each carry their own copy of it.
  bool get descendsByNature => switch (this) {
        HomeQuerySort.matched || HomeQuerySort.name => false,
        HomeQuerySort.random => false,
        HomeQuerySort.recentlyAdded ||
        HomeQuerySort.recentlyPlayed ||
        HomeQuerySort.mostPlayed ||
        HomeQuerySort.releaseYear ||
        HomeQuerySort.trackCount ||
        HomeQuerySort.duration =>
          true,
      };

  /// What reversing this order is called, for the button that does it.
  ///
  /// Spelled out per order because "reversed" alone does not tell anybody
  /// what they are about to get, and the answer differs: the opposite of
  /// recently added is oldest first, not "added descending".
  String get invertedLabel => switch (this) {
        HomeQuerySort.matched => tr('Last match first'),
        HomeQuerySort.name => tr('Z to A'),
        HomeQuerySort.recentlyAdded => tr('Oldest first'),
        HomeQuerySort.recentlyPlayed => tr('Least recently played first'),
        HomeQuerySort.mostPlayed => tr('Least played first'),
        HomeQuerySort.releaseYear => tr('Oldest release first'),
        HomeQuerySort.trackCount => tr('Fewest songs first'),
        HomeQuerySort.duration => tr('Shortest first'),
        // Reversing a shuffle is still a shuffle, which is why the button is
        // not offered for it. Worded so that a stale tooltip cannot lie.
        HomeQuerySort.random => tr('Shuffled'),
      };

  /// Whether reversing this order would produce a different list at all.
  bool get canInvert => this != HomeQuerySort.random;

  /// The orders that mean something for [type].
  ///
  /// Listed per type rather than filtered by a rule, because the reasons
  /// differ: an artist has no release year at all, a playlist has no play
  /// count of its own, and a mixed answer can only be ordered by the few
  /// things every kind in it shares.
  static List<HomeQuerySort> forType(HomeQueryType type) => switch (type) {
        HomeQueryType.track => const [
            matched,
            name,
            recentlyAdded,
            recentlyPlayed,
            mostPlayed,
            releaseYear,
            duration,
            random,
          ],
        HomeQueryType.album => const [
            matched,
            name,
            recentlyAdded,
            releaseYear,
            trackCount,
            duration,
            random,
          ],
        HomeQueryType.artist => const [
            matched,
            name,
            recentlyAdded,
            trackCount,
            random,
          ],
        HomeQueryType.playlist => const [
            matched,
            name,
            recentlyAdded,
            trackCount,
            random,
          ],
        // A mixed answer holds albums, artists and songs at once, so only
        // what all three have can order it.
        HomeQueryType.any => const [matched, name, random],
      };
}

/// What a home-page search gathers its answers under.
///
/// The same idea, and the same three headings, as a playlist's grouping: one
/// heading per album, artist or year, with everything that belongs to it
/// beneath. It exists for the song searches that happen to find a whole album
/// in one go -- twelve loose tiles with the same cover become one labelled run.
///
/// Its own enum rather than a reuse of [PlaylistGrouping], for the reason
/// [HomeQuerySort] is not [PlaylistSort]: what can be grouped depends on what
/// was asked for. Songs can sit under an album, an artist or a year; an album
/// can sit under an artist or a year but not under itself; and an artist or a
/// playlist has nothing to be gathered by. See [HomeQueryGroup.forType].
enum HomeQueryGroup {
  /// One run, in whatever order the sort gave.
  none,
  album,
  artist,
  releaseYear;

  /// What the menu calls it, under the label "Group by".
  String get label => switch (this) {
        HomeQueryGroup.none => tr('No groups'),
        HomeQueryGroup.album => tr('Album'),
        HomeQueryGroup.artist => tr('Artist'),
        HomeQueryGroup.releaseYear => tr('Year'),
      };

  /// How a search's sentence says it: "grouped by album".
  String get phrase => switch (this) {
        HomeQueryGroup.none => '',
        HomeQueryGroup.album => tr('by album'),
        HomeQueryGroup.artist => tr('by artist'),
        HomeQueryGroup.releaseYear => tr('by year'),
      };

  /// The groupings that mean something for [type].
  ///
  /// Listed per type, like [HomeQuerySort.forType], so the menu never offers
  /// one the answer cannot be gathered by. A mixed answer is already gathered
  /// by what it is -- the albums, then the artists, then the songs -- and
  /// cutting that a second way would be one heading inside another.
  static List<HomeQueryGroup> forType(HomeQueryType type) => switch (type) {
        HomeQueryType.track => const [none, album, artist, releaseYear],
        HomeQueryType.album => const [none, artist, releaseYear],
        HomeQueryType.artist ||
        HomeQueryType.playlist ||
        HomeQueryType.any =>
          const [none],
      };
}

/// How a collection's tile makes its picture.
enum HomeArtworkMode {
  /// Four of its contents, quartered. The default, and what a collection
  /// looks like before anybody decides otherwise.
  quadrant,

  /// One picture filling the tile.
  single;

  String get label => switch (this) {
        HomeArtworkMode.quadrant => tr('Quadrant'),
        HomeArtworkMode.single => tr('Picture'),
      };
}
