# Changelog entries for the unfinished franchise work

The franchise views are in the code and off in released builds (see
`lib/core/experimental.dart`). These are their entries, to put back in
`lib/core/changelog/changelog.dart` in the version that turns them on.

Their tables shipped with 0.5.4, database version 23. A change to them is a new
version with a step in `onUpgrade`, which adds only what is missing: an older
version may have opened the library since.

```dart
      Change.added(
        "A copyright can have parts -- its games, seasons, acts, regions, one "
        "inside another -- and its All tracks can be shown as Chapters: its "
        "songs under each part, each with what it is there (opening, boss, "
        "area...), and the songs in no part last. A switch beside the heading "
        "goes back to the plain list. Parts are made and filled by connected "
        "apps for now; there is no editor in the app yet. Parts travel with "
        "a library export, and an import merges them into the ones already "
        "there.",
      ),
      Change.added(
        "A copyright whose parts have a height on the way up or down can be "
        "shown as a Path: a climb drawn summit first with its start at the "
        "bottom, or a descent from the top down, each stop a tile on a rail "
        "with a picture of the place behind its name. Stops at the same height "
        "are a fork, side by side, and a side path -- a secret floor off a "
        "chamber -- curves off the rail at its own height. Click a tile to see "
        "its songs, with a way back (or Escape); its play button plays from "
        "there on. Several trails sit side by side when the window has room, "
        "and tabs page through them when it has not. Right-click a tile to "
        "choose its picture, which is kept wide; without one it shows its "
        "songs' cover. Play plays it the way it is travelled. Heights and "
        "side paths are set by connected apps for now, and all of it travels "
        "with a library export.",
      ),
      Change.added(
        "A copyright with seasons or films can be shown as Seasons: a card "
        "for each season, film or collection, its picture and year over its "
        "opening, its ending and the rest of what it is remembered by, and "
        "how many more songs it has. Click a song on a card to play from it, "
        "or the card to see all of its songs. Right-click a card to choose "
        "its picture.",
      ),
      Change.added(
        "A song can be the theme of a character -- or a boss, or anyone -- "
        "without being sung by them: set it under Theme of in the track "
        "editor. It is not a credit, so it does not count among their songs; "
        "a character's page shows their themes in a row of their own.",
      ),
      Change.added(
        "A copyright with characters can be shown as Cast: a tile for each "
        "character with a song, who voices them, how many songs they sing "
        "and how many are about them, and where in the franchise they are "
        "heard. Click a tile for their songs and then their themes; playing "
        "from a tile stays with that character.",
      ),
      Change.added(
        "A copyright whose places are drawn can be shown as a Map: each place "
        "a node or an outline -- straight or curved -- with its own border "
        "colour and its picture or a colour inside, and the ways between "
        "them drawn as lines, dashed or one way, with a name halfway along. "
        "Click a place to see its songs, or to go into the map inside it; a "
        "bar above steps back out, and All songs plays everything on the "
        "map you are on. Playing from a place stays in that place. Shapes "
        "and ways are drawn by connected apps for now, and travel with a "
        "library export.",
      ),
      Change.added(
        "Songs can be grouped as versions of one another -- the original, its "
        "instrumental, a music box arrangement, a remix, the same recording "
        "on a single and an album -- wherever in the library they are. On an "
        "album page, and in a copyright's Versions view, a song shares its "
        "line with its versions, the original first; where the window is too "
        "narrow, the versions fold into squares beside it, each showing an "
        "icon, the artist's or album's picture, or its initials, as chosen "
        "from its right-click menu once for the whole library. Play still "
        "plays everything in order, and the chevron beside it plays one "
        "version: the originals, or every instrumental. A song's right-click "
        "menu also lists its other versions anywhere. Looser families of "
        "songs -- a leitmotif heard through a soundtrack -- are threads, "
        "which a copyright can list under each thread. Versions and threads "
        "are made by connected apps for now, which can also ask for "
        "suggestions read from the titles. They travel with a library "
        "export; an import adds songs to the groups already there and never "
        "changes what a song is marked as.",
      ),
```
