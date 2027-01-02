/// The changelog, hand-written and compiled in.
///
/// This file is the single source of truth. `tool/changelog_json.dart` turns it
/// into the JSON that CI publishes to GitHub Pages, so there is no second copy
/// to forget: what the app shows, what the website shows and what a release
/// announces all come from here.
///
/// Being compiled in also means the running build can answer "what changed in
/// the version I am running" with no network at all, which is the question
/// asked most often and the one a download should never be needed for. The
/// published copy exists for the other question -- what a *newer* version would
/// bring -- which a build obviously cannot know about itself.
///
/// Add entries at the top. Leave [ReleaseNotes.date] null while a version is
/// still being worked on; the tag is what makes it real, and the release
/// workflow refuses to build a tag whose entry has no date.
library;

/// What kind of change an entry is.
enum ChangeKind {
  added('Added'),
  changed('Changed'),
  fixed('Fixed'),
  removed('Removed');

  const ChangeKind(this.label);

  final String label;

  static ChangeKind? of(String name) => ChangeKind.values.where((k) => k.name == name).firstOrNull;
}

/// One line of a changelog.
class Change {
  const Change(this.kind, this.text);

  const Change.added(this.text) : kind = ChangeKind.added;
  const Change.changed(this.text) : kind = ChangeKind.changed;
  const Change.fixed(this.text) : kind = ChangeKind.fixed;
  const Change.removed(this.text) : kind = ChangeKind.removed;

  final ChangeKind kind;
  final String text;

  Map<String, Object?> toJson() => {'kind': kind.name, 'text': text};

  static Change? fromJson(Object? json) {
    if (json is! Map) return null;
    final text = json['text'];
    if (text is! String || text.trim().isEmpty) return null;
    return Change(ChangeKind.of('${json['kind']}') ?? ChangeKind.changed, text);
  }
}

/// Everything one version brought.
class ReleaseNotes {
  const ReleaseNotes({required this.version, required this.changes, this.date, this.headline});

  /// The version, without a leading `v`. Matches the tag and pubspec.
  final String version;

  /// When it was released. Null means it has not been yet.
  final String? date;

  /// One sentence for the version as a whole, when there is one worth saying.
  final String? headline;

  final List<Change> changes;

  bool get isReleased => date != null;

  Iterable<Change> ofKind(ChangeKind kind) => changes.where((c) => c.kind == kind);

  Map<String, Object?> toJson() => {
    'version': version,
    if (date != null) 'date': date,
    if (headline != null) 'headline': headline,
    'changes': [for (final change in changes) change.toJson()],
  };

  static ReleaseNotes? fromJson(Object? json) {
    if (json is! Map) return null;
    final version = json['version'];
    if (version is! String || version.trim().isEmpty) return null;
    final changes = json['changes'];
    return ReleaseNotes(
      version: version,
      date: json['date'] is String ? json['date'] as String : null,
      headline: json['headline'] is String ? json['headline'] as String : null,
      changes: [
        if (changes is List)
          for (final entry in changes) ?Change.fromJson(entry),
      ],
    );
  }
}

/// Newest first.
const changelog = <ReleaseNotes>[
  ReleaseNotes(
    version: '0.6.0-beta.8',
    date: '2027-01-02',
    headline: 'Quick to close, easy on memory',
    changes: [
      Change.changed('Windows: starting Marmelade while it is open brings up its window, instead of opening a second one on the same library.'),
      Change.fixed('Windows: closing Marmelade no longer leaves it running unseen for up to 20 seconds.'),
      Change.fixed('Windows: on a scaled display, the window opens at a sensible size and can be made smaller.'),
      Change.fixed('Album, artist, copyright and Now Playing pages take far less graphics memory, and give it back when you leave them.'),
      Change.fixed('Windows: closing Marmelade while it is still starting works.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.7',
    date: '2027-01-02',
    headline: 'Syncing goes on in the background',
    changes: [
      Change.added('Nearby devices: close the window and the sync goes on. A banner above the player shows how far it is on both devices, with Open and Stop, and says who stopped it.'),
      Change.added('Nearby devices: an orange "Reconnecting" shows when the other device does not answer. A sync that broke off starts again by itself once it is back.'),
      Change.changed('Nearby devices, side by side: "Differences" also lists covers, links, tags and other details that only one device has. They are picked already, and "Sync" fills them in.'),
      Change.changed('Shuffle starts with a random song, its button reacts at once, and skipping to the next song is quicker.'),
      Change.fixed('Nearby devices: an album is compared again when only one of the devices knows its album artist.'),
      Change.fixed('Nearby devices: a song that is in your library twice is compared with the right one.'),
      Change.fixed('Nearby devices: restarting the app on one device during a sync no longer makes the remaining songs fail.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.6',
    date: '2027-01-01',
    headline: 'Listen, edit and delete, side by side',
    changes: [
      Change.added('Nearby devices, side by side: a play button on each song, on either side. A song of the other device is fetched first, and your queue stays as it is.'),
      Change.added('Nearby devices, side by side: edit a song on either device before syncing, or delete it from one of them for good. The other device needs this version too.'),
      Change.added('Nearby devices, side by side: Shift-click picks everything from your last click, and Ctrl-click picks an album without opening it.'),
      Change.changed('Nearby devices: songs without an album are one group at the end, instead of one for each artist.'),
      Change.fixed('Nearby devices, side by side: albums on the right are named as on the other device.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.5',
    date: '2026-12-31',
    headline: 'Both libraries, side by side',
    changes: [
      Change.added('On a computer, Nearby devices shows both libraries next to each other. Arrows pick which songs go where, and Sync does it all at once.'),
      Change.added('Where your own two devices say something different about a song, album or artist, pick the side that is right and the other one changes.'),
      Change.changed('Songs from another device go into a subfolder named after it, transfer_from_ and its name. A switch in Nearby devices turns that off.'),
      Change.fixed('Searching is:Single now finds your singles: songs with no album, or alone on their album. The Singles filter on the Albums page counts one-song albums too.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.4',
    date: '2026-12-31',
    headline: 'Sync without a shared Wi-Fi, and a Windows installer',
    changes: [
      Change.added('Nearby devices can connect directly: an Android phone makes its own Wi-Fi network, and the other device joins with a QR code or password.'),
      Change.added('Nearby devices also work over Bluetooth, between devices paired in their Bluetooth settings. It is slow, most of a minute for a song.'),
      Change.added('Windows: an installer, with a Start menu entry and an uninstaller. It finds the copy you unpacked before and offers to remove it, and your library carries over.'),
      Change.fixed('Windows: Marmelade now starts on computers without the Visual C++ runtime.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.3',
    date: '2026-12-31',
    headline: 'Arrange your home page by touch',
    changes: [
      Change.added('Home: rename collections and searches, move tiles by name or in a list with handles, and add songs, albums and more from their own menus.'),
      Change.added('Settings > Connections can download marmelade_mcp.exe when it is missing or comes from another version.'),
      Change.changed('Settings are shorter to read, and switching pre-releases on or off looks for a new version right away.'),
      Change.fixed('Android: a damaged or cut-short MP3 no longer plays on in silence past its end.'),
      Change.fixed('Android: the black box left over the player after editing lyrics is gone.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.2',
    date: '2026-12-31',
    headline: 'Favourites on a phone, and credits to review',
    changes: [
      Change.added('On a phone, tap a cover twice to favourite a song, or hold the song for its menu.'),
      Change.added('Credits to review open straight from Settings > Library, and each one lists its songs, ready to play.'),
    ],
  ),
  ReleaseNotes(
    version: '0.6.0-beta.1',
    date: '2026-12-31',
    headline: 'Your phone and your PC, in sync',
    changes: [
      Change.added('Settings > Transfer > Nearby devices copies songs between two devices on the same Wi-Fi, with everything about them.'),
      Change.added('Take songs your PC also has off your phone to make room, and fetch them again when you want.'),
      Change.added("Share music with someone else's device, and pick what to take from what they know about artists and albums you both have."),
    ],
  ),
  ReleaseNotes(
    version: '0.5.10',
    date: '2026-12-30',
    headline: 'Lost songs found again, and a quicker start',
    changes: [
      Change.added('Settings > Library links songs that lost their file back to it.'),
      Change.fixed('Adding a music folder again no longer doubles its songs.'),
      Change.changed('Songs start much sooner on phones.'),
      Change.changed('Shuffle and repeat are easier to see when they are on.'),
    ],
  ),
  ReleaseNotes(
    version: '0.5.9',
    date: '2026-12-30',
    headline: 'm4a files, and a better sonogram',
    changes: [
      Change.added('Plays m4a files. Refresh the library to find them.'),
      Change.added('The sonogram shows on the phone\'s player.'),
      Change.fixed('Sonogram bars no longer stick to the top or the bottom.'),
      Change.fixed('Refreshing the library fills in covers it had missed.'),
    ],
  ),
  ReleaseNotes(
    version: '0.5.8',
    date: '2026-12-29',
    headline: 'Marmelade parle français.',
    changes: [
      Change.added('French, following your system. Change it in the Appearance settings.'),
      Change.added('Find duplicates, in the Library settings, and merge them.'),
      Change.added('A report you close is kept as a draft.'),
      Change.changed('Without a GitHub account, a report can be shared instead.'),
      Change.fixed('Names sort the same in capitals, small letters and accents.'),
    ],
  ),
  ReleaseNotes(
    version: '0.5.7',
    date: '2026-12-29',
    headline: 'Quick scroll, and a friendlier phone app.',
    changes: [
      Change.added('Scroll songs, albums or artists on a phone, and drag the strip on the side to jump.'),
      Change.added('Follow your feedback, in the Feedback settings.'),
      Change.changed('A new welcome, in three pages.'),
      Change.changed('Shorter settings, with an info button where it helps.'),
      Change.changed('Adding a folder shows its progress and no longer freezes the app.'),
      Change.changed('An update is offered when the app starts.'),
      Change.fixed('Songs that stopped playing after 0.5.6 on Android: allow access when asked.'),
    ],
  ),
  ReleaseNotes(
    version: '0.5.6',
    date: '2026-12-29',
    headline: 'Music on a memory card, and a way to report bugs.',
    changes: [
      Change.added(
        'Settings, Diagnostics can report a bug or request a feature. It fills '
        'in a form on GitHub with the version, the device and the end of the '
        'log. File paths and song titles are taken out where they are '
        'recognised, and you can read and change all of it first.',
      ),
      Change.fixed(
        'On Android, a music folder on a memory card can be added. Taking the '
        'card out no longer marks its songs as missing.',
      ),
      Change.fixed(
        'On Android, the button beside the session log failed. It now shares '
        'the log with another app.',
      ),
      Change.fixed('The window that offers an update showed its notes with their markup.'),
    ],
  ),
  ReleaseNotes(
    version: '0.5.5',
    date: '2026-12-29',
    headline: 'Hidden artists, and a setup page for a fresh start.',
    changes: [
      Change.added(
        "Artists who matter less can be hidden: from their menu in the artists "
        "list, for several at once from the selection bar, or with the eye on "
        "their page. A hidden artist is left out of the list and comes last "
        "in a search. Hidden artists, in the list's filters, shows them, to "
        "put them back. Songs and credits stay as they are.",
      ),
      Change.added(
        "A setup page on the first start asks for the theme and accent colour, "
        "where your music is or a library to import, and whether to hear about "
        "new versions. It shows once for everyone, with the settings you have.",
      ),
      Change.changed(
        "The accent colour follows the song that is playing unless you choose "
        "otherwise. One you already chose stays.",
      ),
      Change.changed(
        "Tags on the Tags page are about half as tall on a phone.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.5.4',
    date: '2026-12-28',
    headline: 'Marmelade on Android phones, and a Marmelade that updates itself.',
    changes: [
      Change.added(
        "Marmelade runs on Android, laid out for a phone: sections are tabs "
        "along the bottom, to scroll or swipe between, pages and editors fit "
        "the screen, and a long press opens the menu a right-click does. "
        "What is playing has controls in the notifications and on the lock "
        "screen.",
      ),
      Change.added(
        "Marmelade updates itself. It looks for a new version once a day and "
        "says when there is one; Update downloads it, checks it, and opens it "
        "in place of this one, after making a copy of your library. A version "
        "that does not start is undone by itself. Settings > About has the "
        "switch, and this is the last version to unpack by hand.",
      ),
      Change.added(
        "An artist's links can be put in order: drag a row of the Links dialog "
        "by the handle at its start. The badges on the artist page follow the "
        "same order, and a new link goes at the end.",
      ),
      Change.added(
        "A Website link shows that site's own icon, the one its browser tab "
        "shows, on the artist page and in the Links dialog, with a globe until "
        "it arrives or when the site has none. Links of the Other kind fetch "
        "nothing.",
      ),
      Change.changed(
        "The Links dialog's site buttons are in three groups: the music sites "
        "on the line with Add from a site, then social sites and the rest on "
        "the line under them, a dot between. A plain website is added with the "
        "+ at the top of the dialog instead, and each link's icon sits inside "
        "its address field.",
      ),
      Change.changed(
        "A copyright's characters and artists share one row, most tracks "
        "first, headed Artists & Characters: click either word to show only "
        "those, and again to show everyone. A voice actor who is only a voice "
        "there no longer gets a card of their own; their name under their "
        "character is a link to them.",
      ),
      Change.added(
        "Home sections have a third layout, Columns: the list's rows side by "
        "side in as many columns as the window holds, stretched to fill the "
        "width. A section's layout is now chosen from the edit button at the "
        "right of its header, which shows Grid, Columns and List together "
        "and has the rest of the section's settings under them; the "
        "right-click menu no longer switches it.",
      ),
      Change.changed(
        "In a song's editor, clicking the song's own picture card opens the "
        "picture big, as on the detail pages, with Change, Crop and Remove "
        "under it. The card's edit and delete buttons still pick a file or take "
        "the picture off in one click.",
      ),
      Change.fixed(
        "OTOTOY's badge is the オ the site shows in a browser tab, and a "
        "website's fallback icon is a globe rather than the open-in-browser "
        "symbol, which looked like a button.",
      ),
      Change.added(
        "In Settings > Library, the warnings about empty albums and about "
        "missing files have a menu to ignore or delete all of them at once. "
        "Ignoring can be undone, and a song that goes missing later is a new "
        "warning.",
      ),
      Change.fixed(
        "A library export left out the home page even when asked to include "
        "it. Export again from the computer that has the layout to bring it "
        "over.",
      ),
      Change.fixed(
        "Add to a playlist did nothing until the Playlists page had been "
        "opened once, and making or renaming a playlist could end in an "
        "error.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.5.3',
    date: '2026-11-30',
    headline: 'Copyrights and fictional characters, lyrics in several languages at once, romanisations that fill themselves in, Amazon Music links, a good deal more from the home page, a filter panel on every list, group members on artist pages, a way to deal with empty albums and missing files, a way for Claude and other apps on this PC to search the library and control playback, and the Vocaloid wiki at its new address.',
    changes: [
      Change.added(
        "A Copyrights section, in the rail between Artists and Tags, lists the "
        "franchises your music comes from: an anime, a game, a series. A "
        "copyright has a picture, other titles it goes by, characters, albums "
        "and songs, and a page that gathers them -- the characters and who "
        "plays them, the other artists in it, its albums, and every song that "
        "belongs to it, to play together. New copyright makes one, and its "
        "editor sets the name, the notes, the picture, the other titles and "
        "which characters belong to it. Deleting one only lets go of what was "
        "in it: its characters, albums and songs stay in the library.",
      ),
      Change.added(
        "A song is in a copyright three ways, so a soundtrack does not have to "
        "be tagged song by song: the song was filed under it, its album was, or "
        "a character from it is credited on the song. An album is in one when "
        "it was filed under it or is credited to one of its characters. Albums "
        "and songs are filed from their own editors, under Copyright -- where a "
        "song says which franchise it follows meanwhile -- and an album's page "
        "names the franchise it is from.",
      ),
      Change.added(
        "An artist can be a fictional character. In the artist editor, an "
        "artist who is in no group has a small card each for Part of and for "
        "Fictional character; a character has Voiced by, the real artists who "
        "play it -- picked from the ones you have, or made on the spot -- and "
        "the Copyright it is from. A character's page says who plays it and "
        "where it is from, in the line the tags are in, and each links to its "
        "page. The artist who plays characters has a Roles row above their "
        "songs: a card for each, with the franchise as a link of its own. Their "
        "songs and releases are the characters' too -- All tracks is all of "
        "the songs and Releases every album they are on, Play and Shuffle play "
        "all of the songs, and the counts beside their name in the artists "
        "list, in search and on a Home tile agree -- while a character's page "
        "lists only its own songs and releases, never everything its voice "
        "has sung. So "
        "\"Madoka Kaname\" and Aoi Yuki are two artists who know about each "
        "other, not one called \"Madoka Kaname CV:Aoi Yuki\". Everything else "
        "about a character is an artist's: a picture, tags, other names, "
        "credits.",
      ),
      Change.added(
        "Search finds copyrights, by name, by another title and by a character "
        "in them, and a character by its copyright or by whoever plays it. A "
        "query can say copyright:, character: and voiced: -- voiced:\"Aoi "
        "Yuki\" is what she sang as somebody else, where artist:\"Aoi Yuki\" "
        "is what she sang as herself.",
      ),
      Change.added(
        "Copyrights, who plays whom and the copyright each artist, album and "
        "song is in travel with the library when it is moved between "
        "computers, merged the way everything else is: nothing is removed, and "
        "a copyright renamed on one computer is still the same one on the "
        "other.",
      ),
      Change.added(
        "A copyright can be pinned to the home page, like an album or an "
        "artist. Hold a tile in the Copyrights section and drop it where you "
        "want it, or choose Copyright in the dialog that adds things to a "
        "section and look it up by name. The tile shows its picture and name "
        "and says how many characters and songs it holds: click it to open its "
        "page, press its play button to queue every song that belongs to it, or "
        "right-click it for Edit copyright. Inside a collection it opens on "
        "top, the way an album does, and the copyright on an album's or a "
        "character's page opens there too. Deleting a copyright takes its tiles "
        "off the page, and they travel with the home layout when the library "
        "is moved between computers.",
      ),
      Change.added(
        "The library is looked over when the app opens, and a bar at the "
        "bottom says so if something is wrong -- albums with nothing in them, "
        "songs whose files are gone. Close it, or press Review to go straight "
        "to Settings, Library. It goes away by itself after a while.",
      ),
      Change.added(
        "Settings, Library has a Handle warnings section whenever there is "
        "something to handle. An empty album can be ignored, deleted, or "
        "combined into another album: the albums whose names look most like "
        "it are suggested first, or search for any other. Combining moves "
        "what the empty album carried -- its other titles, tags, picture, "
        "description and home page tiles -- onto the album you pick, and keeps "
        "its own title as another title of that album, so searching for it "
        "still finds it. Nothing the album you pick already has is replaced. "
        "Albums that carry nothing at all can be deleted in one go, and an "
        "album is never deleted while it has songs.",
      ),
      Change.added(
        "Settings, Diagnostics has a Tools section under the log, for quick "
        "tests and one-off maintenance. Nothing in it runs unless you press "
        "it, and each tool says in place what it did. The first is Optimise "
        "database, which lets SQLite gather the statistics it plans its "
        "queries by -- the library never asked it to. On a very large library "
        "that can be the difference between a page that takes seconds to open "
        "and one that opens at once, such as an artist with thousands of "
        "songs. It takes a moment, only touches the database's own "
        "bookkeeping rather than your music, tags or settings, and needs "
        "repeating only after the library has grown a great deal.",
      ),
      Change.added(
        "A home page section can be filled with your favourites, the way one "
        "can already be filled from recent listening: songs, albums or "
        "artists, one kind to a section. New section has a Contents menu "
        "now, and for any of the self-filling choices a count to show up to, "
        "so a long list of favourites is not quietly cut off at twenty. They "
        "are listed A to Z, and a heart on a song, album or artist is what "
        "puts it there.",
      ),
      Change.added(
        "Right-click a tile on the home page and choose Edit. An album, "
        "artist or song opens its editor, a playlist opens its page, and a "
        "search opens the dialog it was written in. It is on tiles inside a "
        "collection, on what a search found there, and on tiles in a section "
        "that fills itself, where there is nothing to remove but plenty to "
        "fix. A collection is the one tile without it.",
      ),
      Change.added(
        "Searches on the home page can be grouped. Beside Sorted by there is "
        "now Group by: songs can come under their album, artist or year, and "
        "albums under their artist or year. Each group is a tile that opens "
        "the way a collection does -- an album's with the album's cover and "
        "name and a count of the songs found on it -- and shows what is under "
        "it. Playing the search follows the groups. It is there for song "
        "searches that come back with a whole album at once.",
      ),
      Change.added(
        "A search can leave out duplicates. The new Exclude duplicates "
        "checkmark, at the left of the search dialog's footer, drops anything "
        "already in the same collection -- put there by hand, or found by a "
        "search above this one, including a search inside a collection above "
        "it, however deeply nested -- so the same song or album is not on "
        "show twice. What it plays follows suit. A search at the top of a "
        "section looks at that section.",
      ),
      Change.added(
        "A search can be a tile. It opens into a panel of what it finds, the "
        "way a collection opens into what it holds -- with Edit the search "
        "and Play all in its header -- instead of listing everything in place. "
        "At the top of a section it always is one. Inside a collection it is "
        "the choice: Add items has a Show as a tile checkmark beside Exclude "
        "duplicates, and right-clicking a search offers Show as a tile or "
        "Show as a section. A search tile can be given a picture like a "
        "collection's, chosen from what it finds.",
      ),
      Change.added(
        "Searches change between the two by dragging. In a collection, drop "
        "a search that lists its results in place among the tiles -- before "
        "one, or at the end of a run -- and it becomes a tile; drop a search "
        "tile on the line after everything, or on the bar before another "
        "search, and it lists its results in place again.",
      ),
      Change.added(
        "A collection that holds nothing but one search can be turned into "
        "that search's tile: right-click it and choose Turn into a search "
        "tile. The tile keeps the collection's name and picture.",
      ),
      Change.added(
        "Choosing a picture that is not square asks which part of it to keep, "
        "wherever a picture is chosen: for a collection or a search, and for an "
        "artist, an album, a track, a playlist or a copyright, whether it comes "
        "from a file, from a cover already in the library or from one of an "
        "artist's links. A square opens over the middle of the picture, which "
        "is what the tile would have shown anyway; drag it, click where it "
        "should go, or use the arrow keys to put it on the part that matters, "
        "and scroll or slide the zoom to keep less. Hold Ctrl while dragging "
        "and the square snaps to the middle of the picture when it comes close. "
        "How much is kept is shown at the bottom left, as its width and "
        "height. What is kept is saved as a picture of its own, a PNG up to "
        "1024 pixels across, and the original is left as it was. In a "
        "collection it is asked for the whole picture and for a single "
        "quarter alike. A picture that is square, near enough, is not asked "
        "about.",
      ),
      Change.added(
        "A picture that is already in use can be cropped again. The big "
        "preview of an artist's, album's, song's, playlist's or copyright's "
        "picture has a Crop button, and so does the dialog that sets a "
        "collection's or a search's picture, beside Change it. It opens the "
        "same square over the picture as the library holds it, square or not, "
        "so a picture can be re-centred, or zoomed into, without finding the "
        "file again. A picture that was cut before is only the part that was "
        "kept, so it can only be cut further: to start again from the whole "
        "of it, change the picture and choose the file.",
      ),
      Change.added(
        "In Artists, Albums, Songs and Copyrights, the filter icon at the left "
        "of the filter box is a button now. It opens a panel of what the list can be "
        "narrowed by, each with how many it would match: for artists their "
        "type, whether they have roles, are in a group or have members, and "
        "their tags; for albums their type, decade and tags; for songs "
        "favourites, ratings, plays, quality and decade; a few things worth "
        "tidying, like no picture, in each. Choices under one heading are "
        "either, choices under different headings are both, and the filter "
        "box still works alongside it, smart queries included.",
      ),
      Change.added(
        "A group's page has a Members row above its songs, a card for each "
        "member, the way a voice's page has its Roles. A member's page says "
        "which groups they are in, as Member of chips beside their tags, "
        "with their part in the group when one is written down.",
      ),
      Change.changed(
        "The zoom slider when cropping a picture moves the same share at "
        "every point along it, like the mouse wheel, and in steps of one "
        "per cent: before, its first stretch did most of the zooming and an "
        "arrow key moved it a tenth of the way.",
      ),
      Change.changed(
        "Settings, Connections is split into three tabs along its top: "
        "Connect apps, Permissions and Activity. Activity "
        "counts the changes waiting for you on its tab, and lists each "
        "change as a card of its own, more compact than before: Approve and "
        "Reject, or Undo once it is done, sit on its first line instead of a "
        "row of their own.",
      ),
      Change.changed(
        "Home in the navigation rail is a house icon rather than an \"m\".",
      ),
      Change.added(
        "Read from the music file, for an album's or a song's picture: the "
        "cover stored inside its own files becomes the picture again, for "
        "when the one in use is not it. It is in a new ... menu in the big "
        "preview of a picture, which also holds Crop and Remove, so the row "
        "under the picture is its name, Change the picture, ... and Close.",
      ),
      Change.fixed(
        "The window can be moved again by its top edge on a page scrolled far "
        "enough that its name sits up there: the name and the space beside it "
        "drag the window, as they do everywhere else.",
      ),
      Change.fixed(
        "A song with an album tag, kept loose in an \"[Collection] <Artist>\" "
        "folder beside the artist's picture, took that picture for its "
        "album's cover. Pictures named like artist_<name>.jpg are taken for "
        "the artist now, and an artist's collection folder only gives an album "
        "a picture named as a cover; otherwise the song's own embedded cover "
        "is used.",
      ),
      Change.changed(
        "The big preview of a picture has one row under it, as wide as the "
        "picture: its name, a Change the picture button, and icon buttons for "
        "Crop, Remove it and Close. The button used to float over a corner of "
        "the picture. Removing a picture asks first now.",
      ),
      Change.added(
        "Amazon Music links. A page on Amazon Music is recognised in every "
        "country it runs in -- music.amazon.com, .co.uk, .co.jp, .com.au and "
        "the rest -- and gets the service's own icon. Its pictures cannot be "
        "fetched for you, though: Amazon Music does not hand a page's picture "
        "to this app, so the picture picker says so and points at Browse for a "
        "file, rather than setting Amazon's logo as the artist's portrait.",
      ),
      Change.added(
        "Choosing Romanisation for an empty alias fills it in from the name or "
        "title: the kana in it read out as Latin letters, so ぴのきおぴー "
        "becomes Pinokiopii, in artists, albums and tracks alike. Kanji are "
        "not read -- that takes a dictionary, and a wrong guess looks "
        "finished -- so they are left where they were and selected, ready to "
        "be typed over. Anything already typed is never replaced, and "
        "decoration such as ★ and ♪ stays exactly as it was.",
      ),
      Change.added(
        "Right-click a song in the play queue and choose Edit track. Every "
        "other list of songs had it; the queue was the one place that showed a "
        "track and had no way to fix it.",
      ),
      Change.added(
        "The lyrics editor has the same Search the web menu the lyrics pane "
        "does, at the bottom beside Link a file and Look next to the file.",
      ),
      Change.added(
        "The translations in the lyrics editor can be dragged into any order, "
        "and the order is kept: it is the order the lyrics pane offers them "
        "in too. Rearranging counts as a change like any other, and waits for "
        "Save.",
      ),
      Change.added(
        "Settings > Connections lets other apps on this computer use "
        "marmelade: Claude Desktop, Claude Code, and Codex or ChatGPT's "
        "desktop app can search the library, look up an artist, album or "
        "song, see what is playing, and play, pause, skip or queue music. It "
        "is off until you switch it on, only programs on this PC can connect, "
        "and only with the token the page shows. Each app has a button that "
        "connects it for you -- or the snippet to paste -- and the page lists "
        "the apps connected now. Close them before updating marmelade, or "
        "Windows will not let the connector be replaced.",
      ),
      Change.added(
        "Apps connected this way can also make and fill playlists, tag things, "
        "favourite them, add other names, links, notes and lyrics, rename "
        "artists, albums and songs, and fix credits. What each kind of change "
        "may do is up to you, under What apps may do: off, ask me, or apply. "
        "Asked, a change waits in Activity -- a message says so, and Settings "
        "shows how many wait -- until you approve or reject it. Everything an "
        "app did is listed there with Undo, and undoing a rename puts the other "
        "names back exactly as they were. If you have changed the same thing "
        "since, it asks before undoing over it.",
      ),
      Change.added(
        "Apps can also set a picture from a web address -- an image, or a page "
        "such as an artist's Bandcamp -- make franchises and file albums under "
        "them, merge duplicate artists and albums, and delete playlists, tags "
        "and franchises. A picture that is not square is kept whole, with black "
        "bands, unless the app says which part to keep; a proposal shows the "
        "picture before you approve it. Merging and deleting have their own "
        "line in What apps may do and always ask you first, and undoing one "
        "puts everything back exactly as it was.",
      ),
      Change.changed(
        "In the search dialog, Find and the search's title share the first "
        "row, and each kind of thing -- albums, artists, playlists, songs, "
        "anything -- has its own icon.",
      ),
      Change.changed(
        "A song's play button on the home page sits in the middle of its "
        "cover rather than in the corner. Playing is what clicking a song "
        "does, so the button is where the whole tile is already pointing.",
      ),
      Change.changed(
        "Clicking a search tile on the home page opens what it finds instead "
        "of playing it. Its play button, and Play in its right-click menu, "
        "still do.",
      ),
      Change.changed(
        "A collection's picture no longer draws an empty square where a cover "
        "is missing. With one cover it is that picture, whole; with two they sit "
        "side by side in the middle of the tile; with three it is two on a row "
        "and the third centred beneath; with four it is the quadrant, as before.",
      ),
      Change.changed(
        "In the dialog that sets a collection's or a search's picture, Change "
        "it is in the footer at the left, with Done at the right, rather than "
        "in a row of its own under the picture, which has that room now.",
      ),
      Change.changed(
        "The artist editor is built around the name. The picture is a card "
        "beside the name card, as tall as it, with one Modify button that goes "
        "straight to the file picker; clicking the picture opens the same "
        "preview as the artist's page. The kind is an icon: pick it from the "
        "menu, which lists each kind with its icon, and an artist whose kind "
        "was never set is a person. The name, disambiguation and sort name "
        "share a row, and the sort name is behind a Change sort name button "
        "unless it says something the name does not. What Never split this "
        "name is for is behind an info icon. In Other names, under the two, "
        "clicking a name loads it to be changed: Update writes it where it "
        "was, and Cancel or Escape lets it go. The cards for what an artist "
        "may or may not have -- Notes, Voiced by, Copyright, Part of -- are "
        "full cards once they hold something, and small cards with a plus "
        "until then, sharing their row between them; a click anywhere on a "
        "small card is a click on its plus. A card that changes between the "
        "two flies to its place, and Notes opened that way has the cursor in "
        "it. Split and Merge are two cards side by side, and the explanations "
        "under the cards are gone.",
      ),
      Change.changed(
        "Songs whose files are missing are handled under Handle warnings now. "
        "The strip across the top of every page and the line under Library's "
        "counts are gone, replaced by the bar when the app opens. The choices "
        "are the same -- keep them out of the lists, see what is missing, "
        "remove them -- and there is a new one first: Look again, which "
        "rescans, for the drive that simply was not plugged in.",
      ),
      Change.changed(
        "Every language in the lyrics editor is a draft of its own now, and "
        "Save writes all of them at once. A dot on a language's tab says it "
        "has changes not yet saved, and you can move between languages "
        "whenever you like -- the editor used to refuse while anything in the "
        "open one was unsaved.",
      ),
      Change.changed(
        "The Decode artwork at full resolution switch in Settings, Appearance "
        "now says what it costs: every cover is loaded at the size it is "
        "stored at, which for a library of large covers can be several "
        "gigabytes of memory, video memory included, and can slow the whole "
        "computer down. It is for comparing how sharp covers look, and is best "
        "left off.",
      ),
      Change.fixed(
        "Track lists and Now Playing showed an artist as the file spelled "
        "them, not by their name: a renamed artist kept their old name there "
        "while the player bar had the new one, and a group credited in its "
        "files with its members (sweet ARMS 野水伊織, 富樫美鈴, ...) showed "
        "that whole line under its own page. Every artist is shown by the "
        "name set in its editor now; the file's spelling stays in the track "
        "editor, as \"(as ...)\".",
      ),
      Change.fixed(
        "Searching a name with dots or slashes in it, like S.O.S or AC/DC, "
        "found nearly everything: each letter counted as a word of its own, "
        "so S.O.S matched every Original Soundtrack, and the song itself was "
        "lost among them. A word typed with punctuation in it is now looked "
        "for as written, it is found with or without its dots (SOS finds "
        "S.O.S), and the exact name comes first.",
      ),
      Change.fixed(
        "A search on the home page that nobody had named was called "
        "\"Untitled\". It is called by its rule now, as it already was "
        "inside a collection.",
      ),
      Change.fixed(
        "A search's heading inside a collection was cut off at half the width "
        "with room to spare. It has the whole row.",
      ),
      Change.fixed(
        "In a collection's quadrant a cover that was not square -- a wide one "
        "in a round slot, say -- was drawn at its own proportions, so a portrait "
        "came out as a pill. Every cover now fills its own slot.",
      ),
      Change.fixed(
        "A collection's picture did not follow the collections inside it. One "
        "holding other collections poured all of the first one's contents into "
        "its own picture, so the first filled it, and a picture chosen for any "
        "other -- or pinned to one of its quarters -- never showed, however "
        "often it was changed. Each item has one cell now, in order: an album, "
        "artist or song gives its cover, and a collection or a search tile "
        "inside gives the picture chosen for it, or the first one it shows.",
      ),
      Change.fixed(
        "Changing a song's title did not reach the play queue, and reached "
        "the Now Playing page only once that song started again. The queue, "
        "the page and the player bar follow the library now: a title, the "
        "artists, the album or the picture, a moment after it is saved.",
      ),
      Change.fixed(
        "A refresh of the library read the same files again every time. A "
        "file's modified time was compared down to the fraction of a second, "
        "and the library keeps it only to the second, so any file whose "
        "timestamp has a fraction -- most of what a store or a ripper writes "
        "-- always looked changed. Thousands of songs were read again on every "
        "refresh, and a large library took the better part of a minute over "
        "it. Only files that have changed are read now.",
      ),
      Change.fixed(
        "An album renamed by hand did not stay renamed. When a refresh read "
        "one of its files again it looked for the album by the title in the "
        "file, found none, made a new album under the old title, moved the "
        "songs into it and left the renamed one empty. Renaming an album "
        "keeps the old title under Other titles now, and a file that still "
        "says it goes to the renamed album. An album that a refresh already "
        "emptied this way can be combined into the one that took its songs, "
        "with Handle warnings in Settings, Library, and renamed again.",
      ),
      Change.fixed(
        "An artist renamed by hand did not stay renamed either. Reading one of "
        "their files again looked for the artist by the name in the file, found "
        "nobody, made a new artist under the old name, moved the credits to "
        "them and left the renamed one with nothing -- and an album found by "
        "its album artist was lost with them. Renaming an artist keeps the old "
        "name under Other names now, and a file that still says it goes to the "
        "renamed artist. A name that was one artist stays one, and is not "
        "split again when it turns up.",
      ),
      Change.fixed(
        "Merging an artist into another kept the credits and the name of the "
        "one that went, and let the rest go with it: its other names, its tags "
        "and links, its picture and description, whether it was a favourite, "
        "the credits it held on albums, and its tile on the home page. All of "
        "it comes across now, and nothing the artist you keep already has is "
        "overwritten, as when albums are merged. The other names matter most: "
        "a scan that meets one of them finds the artist that stayed instead of "
        "making the merged one again, which makes merging the way back from a "
        "duplicate that a scan made. Tags matter beyond the artist, since a "
        "tag on an artist is a tag on every song credited to them. Who plays a "
        "character, the characters an artist plays and the copyright a "
        "character is from come across as well.",
      ),
      Change.fixed(
        "Dragging the edge of the window made the app load every cover on the "
        "page again, at a slightly different size, on nearly every frame -- "
        "for a library with covers of 3000 pixels and more, enough work to "
        "slow the whole computer down while it lasted. Covers are loaded at "
        "one of a few sizes now, so a drag asks for a new one a couple of "
        "times instead, and a cover that is being loaded at a new size stays "
        "on screen until the new one is ready.",
      ),
      Change.fixed(
        "Merging two artists, or two albums, that both had a tile in the same "
        "place on the home page left two tiles for the one that stayed. The "
        "tile of the one that went is dropped now where the one that stays has "
        "its own, and moves across otherwise. Tiles in different sections or "
        "different collections are left as they are: that is a page you "
        "arranged.",
      ),
      Change.fixed(
        "Search went on describing a song by what it used to be called. After "
        "an artist was renamed, merged into another or split in two, or an "
        "album was renamed, searching the new name found the artist or the "
        "album and none of the songs on it, and the old name still found them, "
        "until the next refresh of the library rebuilt the search. Their songs "
        "and albums are brought up to date as soon as the edit is saved, "
        "however many there are, and saving something else about an artist or "
        "an album leaves them alone. Splitting a credit in Review does the "
        "same for the songs it was on.",
      ),
      Change.fixed(
        "Adding a translation in the lyrics editor threw away whatever had "
        "been typed in the language that was open. Nothing is lost now, in "
        "any of them, until you choose to discard it.",
      ),
      Change.fixed(
        "The Vocaloid Lyrics Wiki button opened a dead Fandom page. The wiki "
        "has moved to vocaloidlyrics.miraheze.org, and the button searches "
        "there.",
      ),
      Change.fixed(
        "Importing a library bundle and choosing to prefer the incoming "
        "version failed on any lyrics that already existed here, and took the "
        "whole import with it. They are replaced as asked now.",
      ),
      Change.fixed(
        "Clicking Choose a picture twice quickly in an editor, or on a track's "
        "picture card, could ask Windows for a second file dialog while the "
        "first was still open, which it does not cope with. The button is held "
        "from the first click, as it already was on the detail pages.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.5.2',
    date: '2026-11-20',
    headline: 'OTOTOY links, and a page for every album artist.',
    changes: [
      Change.added(
        "OTOTOY links. An artist's OTOTOY page is recognised, with its own "
        "icon, and the picture picker can fetch their picture from it. An "
        "artist OTOTOY has no photo of keeps what the site itself shows for "
        "them: one of their release covers.",
      ),
      Change.fixed(
        "Clicking an album's artist opened 'Unknown artist' whenever that "
        "artist was only ever the album's artist and never credited on a "
        "track -- a label putting out a compilation of smaller artists, say. "
        "They get their own page now, with their releases on it.",
      ),
      Change.changed(
        "Built with Flutter 3.50 (beta), up from 3.45: about six months of "
        "engine and framework updates.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.5.1',
    date: '2026-11-05',
    headline: 'The favourite heart, actually filling in.',
    changes: [
      Change.fixed(
        "Favouriting a song or album wrote the change to the database but "
        "never told the list on screen -- the heart stayed empty, and it "
        "looked like nothing had happened at all.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.5.0',
    date: '2026-10-21',
    headline: 'A home page you arrange yourself.',
    changes: [
      Change.added(
        'A home page, reached from the logo at the top of the rail, and where '
        'the app now opens. It holds sections of whatever you put in them -- '
        'albums, artists, playlists, songs, groups of those, or a saved '
        'search that re-runs itself.',
      ),
      Change.added(
        'Sections can be a grid or a list, renamed, reordered and removed. A '
        'list shows ten and offers the rest; a grid shows everything.',
      ),
      Change.added(
        'Grid tiles can be nested into collections: one opens with a zoom '
        'into what is inside it, including more collections, and composes its '
        'picture from up to four of their covers. Playing one plays '
        'everything in it.',
      ),
      Change.added(
        'A "Recently played" section that fills itself in as you listen.',
      ),
      Change.added(
        'Everything on the page moves by holding it: an item dragged among '
        'its neighbours reorders them, one dropped onto a collection goes '
        'inside it, and a section held by its title bar moves among the '
        'other sections.',
      ),
      Change.added(
        'Collections can be filled from inside: open one and it offers '
        '"Add items" of its own.',
      ),
      Change.added(
        'A collection can hold searches alongside hand-picked things, in any '
        'order. Each search is a block of its own inside the collection, '
        'headed by its rule and filled with what it currently finds -- click '
        'that header to fold the block away, hold it to move it among the '
        'things around it, or right-click it to change or remove the rule. A '
        'search can be given a title of its own, which the heading shows '
        'instead of the rule.',
      ),
      Change.fixed(
        'Cover art stored inside a music file was often thrown away without '
        'a word. Where the file labelled its picture -- "Cover (front)" and '
        'the like -- the label was being read as part of the picture, which '
        'left something no longer openable as an image. On a real library '
        'that was four covers in five.',
      ),
      Change.fixed(
        'A song with no album now keeps the picture inside its own file. It '
        'was only read when the folder had no cover of its own -- which is '
        'the right rule for an album, but a loose single is never given a '
        'folder cover, so it fell back to a photo of its artist instead. '
        'Songs already in your library are put right the next time their '
        'folder is rescanned, however many of them there are.',
      ),
      Change.added(
        'The home page travels between computers. "Include home layout" is '
        'on by default when sharing, and carries your sections, '
        'collections, searches and any pictures you chose for them. '
        'Bringing a bundle in adds sections this computer does not already '
        'have; one it has by the same name is left alone unless you ask for '
        'the version from the other machine.',
      ),
      Change.added(
        'A search now says what it is looking for and how to order it: '
        '"Albums where tag:hardcore, by release year". Find gives Albums, '
        'Artists, Playlists, Songs or Any; Sorted by offers only the orders '
        'that kind can actually be put in.',
      ),
      Change.added(
        'A button beside "Sorted by" turns the order around: oldest release '
        'first, shortest first, least played first, or -- on "As found" -- '
        'the order the rule itself found things in, read backwards.',
      ),
      Change.added(
        'Dropping one tile squarely on another makes a collection of the two.',
      ),
      Change.added(
        'A collection can be given a picture: right-click it and choose '
        'between a quadrant and one whole image. A quadrant lets each '
        'quarter be pinned to something in particular; a picture fills the '
        'tile. Either way the choices are what the collection holds, '
        'searches included and resolved on the spot, or a file of your own. '
        'An artist among them keeps their round portrait.',
      ),
      Change.added(
        'Anything in the library can be put on the home page by holding it '
        'and dragging: an album, an artist, a playlist or a song. Hold the '
        'drag over the logo and the home page opens under it, still holding '
        'what you picked up.',
      ),
      Change.added(
        'Dragging opens empty slots between sections, so a new section can be '
        'made out of whatever is in hand.',
      ),
      Change.added(
        'Sections can be folded away, and given an icon of their own -- the '
        'icon takes the place of the fold arrow and still does its job.',
      ),
      Change.added(
        'A section is run entirely from its own title bar, which is one '
        'target across its whole width and lights up to say so: hovering it '
        'offers a plus to add something, clicking folds the section away, '
        'holding picks it up, and right-clicking offers layout, rename and '
        'removal.',
      ),
      Change.added(
        'A "New section" button in the top bar. A section made with it '
        'appears first, with the page scrolling up to meet it.',
      ),
      Change.fixed(
        'The albums filter box now finds a release by its other titles, the '
        'way search already did -- an album filed under its native title is '
        'found by its romanisation.',
      ),
      Change.fixed(
        'Adding or renaming an alias now updates a list already on screen '
        'instead of waiting for something else to refresh it.',
      ),
      Change.changed(
        "Choosing an album's artist now opens with the artists already "
        'credited on its tracks, most-credited first, rather than a blank '
        'search box.',
      ),
      Change.added(
        'Right-clicking a search result or a song in the play queue now '
        'offers the same menu as everywhere else, including opening the file '
        'in Explorer.',
      ),
      Change.changed(
        'Log lines now carry a date as well as a time, so a session left '
        'running for several days can be read back.',
      ),
      Change.added(
        'The log now records when the machine was suspended, and names each '
        'step of loading a track, so a freeze can be placed against a sleep '
        'rather than guessed at.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.4.2',
    date: '2026-09-23',
    headline: 'Better settings copy and about dialog',
    changes: [Change.changed("Improved copy of settings with more user-oriented labels."), Change.changed("Added about dialog and licenses page.")],
  ),
  ReleaseNotes(
    version: '0.4.1',
    date: '2026-09-22',
    headline: 'Settings, reorganised and put back together.',
    changes: [
      Change.changed(
        "Settings is tabs now -- Appearance, Library, Transfer, "
        'Diagnostics, About -- instead of one long scroll. The tab bar '
        'fills the width, and "Choose a music folder" on an empty library '
        'now actually opens on the Library tab rather than wherever '
        'settings last happened to be.',
      ),
      Change.added(
        "The diagnostics log reads the whole session's file instead of "
        'the last 200 lines held in memory, and colours it: green '
        'timestamps, a level coloured by severity, grey tags -- with its '
        'own colours for light and dark, so both stay legible.',
      ),
      Change.added(
        'Two testing switches under Appearance, for artwork that looks '
        'softer than it should on some screens: how hard a cover gets '
        'resharpened when drawn at a different size than it decoded at, '
        'and an option to decode every cover at full resolution instead of '
        'downscaling while decoding.',
      ),
      Change.fixed(
        'Renaming this computer in Transfer and pressing Cancel could '
        'throw "Once you have called dispose() on a TextEditingController, '
        'it can no longer be used." The dialog now owns its own controller '
        'properly instead of disposing it before its closing animation was '
        'done with it.',
      ),
      Change.fixed(
        "An album cover's play button, on hover in the grid, queued its "
        'tracks alphabetically by title instead of in the running order '
        'the album itself plays in -- the only place left that did.',
      ),
      Change.fixed(
        "A playlist's album heading looked shifted down against its own "
        'hover highlight -- the highlight was taller above the icon than '
        'below it, not actually centred on it.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.4.0',
    date: '2026-09-14',
    headline: 'A cover you can play from, wherever it shows up.',
    changes: [
      Change.added(
        "A play button on hover, on a tag's artist and album cards, an "
        "artist's own Releases strip, and an artist or album result in "
        'search -- one click to play instead of one to open the page and a '
        'second to press Play there.',
      ),
      Change.changed(
        "Those same cards -- a tag's artists and albums, an artist's "
        'releases -- now grow a touch on hover, the same lift every other '
        'cover in the app already had. They were the last ones missing it.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.3.2',
    date: '2026-09-09',
    headline:
        'A player that remembers its place, seeks where it is told, '
        'and stops crackling.',
    changes: [
      Change.fixed(
        'Playback could crackle and sound muffled, on and off, for no '
        'obvious reason. The mixer buffer had been sized down for a sharper '
        'visualiser, which left the visualiser -- always running as the '
        "player bar's ambience, not only while a visualiser view is open -- "
        'too little headroom on the mixing thread, and it would '
        'occasionally miss a callback deadline.',
      ),
      Change.fixed(
        'Dragging the seek bar to set up where to resume, then pausing, '
        'sometimes snapped back to wherever playback last was. A seek made '
        'while paused had nothing to make the bar notice it, since its '
        'position only polls while playing.',
      ),
      Change.fixed(
        "The seek bar's knob could clip against the player above it when "
        'hovered.',
      ),
      Change.fixed(
        'Resizing the window could leave the play queue no longer showing '
        'the now-playing row, or showing the wrong "Jump to playing" pill '
        '-- nothing was watching for the viewport itself changing size, '
        'only scrolling and track changes.',
      ),
      Change.fixed(
        'Pressing play after relaunching the app always restarted the '
        'restored queue from the top. It now resumes at the track that was '
        'actually playing when the app closed.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.3.1',
    date: '2026-09-09',
    headline:
        'The real reason some tracks silently refused to play, found '
        'and fixed.',
    changes: [
      Change.fixed(
        'Some tracks failed to play with no explanation, always on files '
        'under deeply nested folders. The cause: SoLoud opens files by path '
        'natively, which on Windows is capped at 260 characters regardless '
        'of how long a path the OS otherwise allows -- reading the file '
        "ourselves and handing SoLoud the bytes directly sidesteps it, "
        'whatever the path looks like.',
      ),
      Change.added(
        'A failed play now says so on screen, with a Details button for the '
        'exact log lines -- which file, which codec, the raw error -- and a '
        'Copy button. Session logging is far more thorough throughout '
        'playback, and a new Log level setting controls how much of it gets '
        'written.',
      ),
      Change.added(
        'A right-click menu on every track row, everywhere one shows up -- '
        'previously only Songs had one. Open in Explorer and Edit track are '
        'new; the rest (play next, queue, playlists, tags) already existed '
        'in Songs and now reach every other list too.',
      ),
      Change.changed(
        'The "Add a tag" dialog shows what a track, album or artist already '
        'carries as removable chips, and applies every change immediately '
        'instead of collecting one pick to apply when the dialog closes.',
      ),
      Change.added(
        "A tag's own page lists the artists it reaches, the same way it "
        'already listed albums: artists wearing the tag directly first, '
        'then artists whose entire output happens to carry it anyway, both '
        'ordered by how much of their work is tagged.',
      ),
      Change.changed(
        "A track's Picture section shows the real fallback chain -- artist, "
        "then album, then the track's own picture, in the order each "
        'overrides the last -- instead of a single control with no sign of '
        'where the picture actually comes from. Whichever stage wins is '
        'highlighted; the album and artist cards jump to that page, and the '
        "track's own picture can be replaced or removed right there.",
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.3.0',
    date: '2026-09-08',
    headline:
        'A detail page keeps its name in reach, and a playlist tree '
        'finally looks like one.',
    changes: [
      Change.added(
        'Scrolling down an album, artist, tag or playlist page hands its '
        'name and its Play button to the window\'s title bar once the '
        "header itself has scrolled away, so they're never more than a "
        'glance off. Proven first on tags, now everywhere.',
      ),
      Change.added(
        "A tag's own page lists the albums it reaches, above the songs, "
        'with a Singles card for whatever has no album at all. Editing the '
        'tag moves from the title bar to beside its name, revealed on hover.',
      ),
      Change.added(
        'The play queue follows what is playing: stepping to the next or '
        'previous track scrolls just enough to keep the playing row on '
        'screen, and a "Jump to playing" pill appears when you have scrolled '
        'away from it yourself.',
      ),
      Change.added(
        'Playlists that include other playlists now actually look like it: '
        'an included playlist is indented under whatever includes it, with '
        'a chevron to fold the branch away. It used to sit at the top level '
        'with no sign it belonged anywhere.',
      ),
      Change.changed(
        'Switching to Search puts the caret in the field and selects '
        'whatever was already typed, the same as Ctrl+F. The smart-playlist '
        'sparkle icon is gone -- the row underneath already says "Follows a '
        'search".',
      ),
      Change.removed(
        'The edit-picture button over the now-playing artwork. It opens '
        'large on a click either way; the album, artist and track pages are '
        'still where you change the picture.',
      ),
      Change.fixed(
        'A hovered cover in Albums or Artists looked slightly soft compared '
        'to its neighbours -- the tile lifts a few per cent on hover, and the '
        'bitmap underneath was decoded to exactly its resting size.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.2.4',
    date: '2026-09-07',
    headline:
        'Colours that follow the music, and a player that plays what '
        'you clicked.',
    changes: [
      Change.added(
        'An "Adaptive" accent colour, which takes the whole interface -- '
        'player included -- from the artwork of whatever is playing. It '
        'survives a pause, and falls back to the Windows accent when nothing '
        'is loaded.',
      ),
      Change.added(
        "A Contrast setting: muted, default, high or highest. Material's own "
        'contrast levels, so the colours stay the colours and only the gap '
        'between text and what is behind it changes. Muted stops short of '
        'the level that would put small text under the readable minimum.',
      ),
      Change.added(
        'Eight palette styles, from the Material default through Faithful -- '
        'which keeps a muted cover muted instead of brightening it -- to '
        "Swapped, which builds the whole palette from the accent's opposite. "
        'Monochrome and the two playful ones are there for the asking.',
      ),
      Change.added(
        'The blurred artwork behind the now-playing view, and behind album '
        'and artist pages, turns its colours to match a palette style that '
        'moves the hue, so the ambiance and the interface agree rather than '
        'arguing. A switch, and it only appears when it applies.',
      ),
      Change.changed(
        'The now-playing view gives its height to the artwork: the song is '
        'named in the title bar instead of the middle of the page, and the '
        'artist and album fold onto one line once the picture would suffer '
        'for the second. Worth 40 to 120 pixels of cover on a short screen.',
      ),
      Change.fixed(
        'Clicking a song in an album that was already playing sometimes '
        'started a neighbour instead, with the right title on screen. A track '
        'ending and a click landing together were both moving the same index; '
        'they take turns now, and an advance that has been overtaken is '
        'dropped.',
      ),
      Change.fixed(
        'An artist can be found by the other names they go by. The search bar '
        'always could -- the filter boxes in Artists and Albums could not, '
        'which is what made this look like something that broke.',
      ),
      Change.added(
        'Tags on an artist reach their music: tag: in the Songs and Albums '
        "filters finds their work, the tag's own page lists both the artists "
        'wearing it and their tracks, and searching a tag name turns up the '
        'artists. The tag stays off the individual song, where it would say '
        'more about the cast than the recording.',
      ),
      Change.added(
        'A library that has lost track of files says so on launch and keeps '
        'saying so in settings. They can be kept out of the lists without '
        'deleting anything -- they come back when the drive does -- or '
        'removed outright, which asks first.',
      ),
      Change.added(
        'Lyrics that are not on this machine get a "Search the web" menu, and '
        'timing them by hand is now Ctrl+Enter: one keystroke per line, '
        'hands where the typing is.',
      ),
      Change.fixed(
        'Closing the app is immediate again. The window goes first and the '
        'cleanup happens out of sight, so a slow database close is no longer '
        'something to sit and watch.',
      ),
      Change.fixed(
        'The window can be dragged by its title bar again while the '
        'now-playing view is open.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.2.3',
    date: '2026-09-05',
    headline: 'Music that has gone walkabout, and being told about it.',
    changes: [
      Change.added(
        'A library that has lost track of files now says so on launch, and '
        'keeps saying so in settings until the files come back or are '
        'removed. Songs whose files are gone can be kept out of the lists '
        'without deleting anything -- they return by themselves when the '
        'drive does -- or removed outright, which asks first and says what '
        'goes with them.',
      ),
      Change.changed(
        'An album only counts as gone when every track on it has gone: one '
        'missing song is a gap in a record, not a missing record. A song held '
        'as both a FLAC and an MP3 is fine as long as one of them is here.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.2.2',
    date: '2026-09-05',
    headline: 'An import that brings the music too.',
    changes: [
      Change.added(
        'An import now copies the music a bundle carries into the library and '
        'indexes it, so the tags and ratings arriving with it have something '
        'to land on. Before, the files stayed in the bundle and every track '
        'they described was reported missing.',
      ),
      Change.added(
        'Importing into a library with no music folder says so and offers to '
        'add one, instead of bringing in metadata for files that can never '
        'exist. With several folders it asks which one the music goes in.',
      ),
      Change.changed(
        'A bundle that carries no music now says so in the import dialog. '
        'Exporting still leaves the music files off by default -- a bundle '
        'with them is as big as the library -- so this is the difference '
        'between "nothing happened" and "turn that on before exporting".',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.2.1',
    date: '2026-09-05',
    headline: 'Importing a library onto a machine that has none.',
    changes: [
      Change.fixed(
        'Importing into a library with nothing in it yet failed outright, '
        'reporting "Null check operator used on a null value" and bringing '
        'nothing in -- which is every first import on a new machine.',
      ),
      Change.fixed(
        'An import could fold two records that share a name into one, so an '
        'album released twice in different years arrived as a single album. '
        'Everything in a bundle now keeps its own identity.',
      ),
      Change.added(
        'A library with no folders yet offers to choose one, or to open '
        'settings, rather than explaining what to do and leaving no way to '
        'do it.',
      ),
      Change.fixed(
        'A transfer that fails now writes what went wrong to the log instead '
        'of only showing a line on screen.',
      ),
    ],
  ),
  ReleaseNotes(
    version: '0.2.0',
    date: '2026-09-04',
    headline:
        'Lists you can work through, metadata you can fix in place, and '
        'a library that can move between computers.',
    changes: [
      Change.added(
        'A filter box in Albums, Songs and Artists that narrows the list as '
        'you type, matching titles, artists and albums, and folding accents.',
      ),
      Change.added(
        'Right-click menus on songs, albums and artists: play, play next, '
        'queue, add to a playlist, tag, and jump to the album or artist.',
      ),
      Change.added(
        'Ctrl-click and Shift-click to select several rows, with bulk actions '
        'for queueing, playlists and tagging. Selecting two or more artists '
        'also offers to merge them.',
      ),
      Change.added(
        'Artists and albums can be created from the pickers, so a credit can '
        'be corrected without leaving the editor to go and make one first.',
      ),
      Change.added("A track's album can be changed or cleared from its editor."),
      Change.added(
        'Tags can be dragged between categories, and a category can be given '
        'an icon and a colour, which every one of its tags then wears '
        'wherever it appears.',
      ),
      Change.added(
        'Playlist groups fold away by clicking their heading, with a collapse '
        'all button above the list.',
      ),
      Change.changed(
        'A playlist page no longer lists its tracks twice. The contents '
        'section shows only the playlists included in it, which is the one '
        'thing the track list cannot express.',
      ),
      Change.added(
        'Clicking the artwork on an album, artist, playlist or now-playing '
        'page opens it large; hovering it offers to change the picture.',
      ),
      Change.added(
        'The smart playlist query field suggests what can come next, '
        'including real artists, albums and tags from the library.',
      ),
      Change.added(
        'Playlists can be sorted and grouped, and arranged by hand. An '
        'arrangement is remembered, applies to tracks added later, and '
        'survives a change to a smart playlist query.',
      ),
      Change.added(
        'A library can be exported and imported on another computer, so tags, '
        'aliases, links, playlists and lyrics travel with the files instead '
        'of being typed twice. Both sides may have moved on in the meantime: '
        'an import merges rather than overwrites, and shows what it would '
        'change before it changes anything.',
      ),
      Change.added(
        'Two machines can keep up with each other through one shared folder, '
        'with no server involved -- each writes only its own corner of it, so '
        'there is nothing to collide over. Sending the audio files themselves '
        'is off unless asked for.',
      ),
      Change.added(
        'The query language behind smart playlists now works in Search and in '
        'the Albums, Songs and Artists filter boxes: contains by default, '
        'exact with =, regular expressions in r"...", is: for favourites and '
        'singles, not: to invert a clause, and OR between them.',
      ),
      Change.added(
        'Suggestions appear on one line under the field rather than pushing '
        'it open, and the arrow keys and Enter pick one.',
      ),
      Change.added(
        'A playlist can be turned into a smart playlist, and a smart playlist '
        'frozen back into a fixed list of what it currently holds.',
      ),
      Change.added(
        "An artist's picture can be taken from one of their own links -- the "
        'same idea as offering a playlist the covers of the tracks in it.',
      ),
      Change.added(
        "A page's own actions sit next to its name: edit, links, and add a "
        'tag. Its links show as site badges beside its tags, one click from '
        'the page they point at.',
      ),
      Change.added('Every playlist in the list has a play button.'),
      Change.added(
        'Lyrics have their own dialog, with a scrubber for lining timings up '
        'against the song, and can be linked or dragged in from a file.',
      ),
      Change.added('The hardware media keys play, pause and skip.'),
      Change.changed(
        "Every view's toolbar now lives in the window's title bar instead of "
        'a second row beneath it, which gives the lists back a row of height '
        'and leaves one bar where there were two.',
      ),
      Change.changed(
        'Tag editing moved out of the editor forms and onto the pages the '
        'tags belong to.',
      ),
      Change.fixed(
        'The app could refuse to close. The window sat waiting on cleanup '
        'that never finished, and killing it left the library file needing '
        'repair on the next start -- which is how a library got genuinely '
        'corrupted. Nothing in the shutdown can hold the app open now, and '
        'the database is always left whole.',
      ),
      Change.fixed(
        'Links saved without an https:// prefix now open, show which site '
        'they point at, and are recognised by their domain.',
      ),
      Change.fixed(
        "A Bandcamp link that lands on a release no longer takes the record's "
        "cover as the artist's picture.",
      ),
      Change.fixed(
        'Damage to the search index is noticed and rebuilt on the spot '
        'instead of leaving search broken until the next scan.',
      ),
    ],
  ),
  ReleaseNotes(version: '0.2.0-beta.1', date: '2026-08-31', headline: 'Testing our updates', changes: [Change.added('Changelogs')]),
  ReleaseNotes(
    version: '0.1.0',
    headline: 'The first build worth handing to someone else.',
    changes: [
      Change.added(
        'Artist credits are split into the artists they name, so a track '
        'tagged "Name1 x Name2" belongs to both and is found under either.',
      ),
      Change.added(
        'A review inbox for credits marmelade would rather ask about than '
        'guess at, with the interpretation it declined offered as one click.',
      ),
      Change.added(
        'Editors for artists, albums and tracks: names, other names in any '
        'script, pictures, and splitting or merging an artist.',
      ),
      Change.added(
        'Tags on tracks, albums, artists and playlists. An album or playlist '
        'passes its tags down to every track it holds.',
      ),
      Change.added(
        'Playlists that hold tracks and other playlists, and smart playlists '
        'that are a query rather than a list.',
      ),
      Change.added(
        'Search over artists, songs, albums, tags and playlists at once, '
        'matching prefixes as you type, folding diacritics, and handling '
        'substrings and Japanese.',
      ),
      Change.added(
        'Lyrics in markdown with timestamps, translations beside the '
        'original, and support for linking a file you keep editing elsewhere.',
      ),
      Change.added(
        'Light and dark themes, with the accent taken from Windows or picked '
        'from a set of colours.',
      ),
      Change.added(
        'A player with a queue, shuffle, repeat, a spectrum visualiser and a '
        'now-playing view that takes over the window.',
      ),
    ],
  ),
];
