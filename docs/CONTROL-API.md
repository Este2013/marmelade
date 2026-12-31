# The control API

marmelade can let other programs on the same computer search the library and
drive playback. The core is a small HTTP + WebSocket API inside the running app.
Every client goes through it:

- `marmelade_mcp.exe`, the MCP adapter that Claude Desktop, Claude Code and
  Codex / ChatGPT desktop start;
- later, a Stream Deck plugin.

MCP is one client of the API, not the protocol itself.

```
Claude / Codex ──stdio──▶ marmelade_mcp.exe ──HTTP──▶ ┐
Stream Deck plugin ─────────────HTTP + WebSocket────▶ ├─ marmelade (127.0.0.1:<port>)
                                                      ┘    └─ repositories ─▶ marmelade.db
```

No other process ever opens `marmelade.db`. Reads and playback go through the same
repositories and the same `PlayerController` the screens use.

It's off by default. **Settings > Connections** turns it on, and nothing else can.

## Where the code is

| Path | What |
|---|---|
| `packages/marmelade_control/` | The wire contract: version, refs, DTOs, events, policy, discovery file. Pure Dart, no dependencies; the app and every Dart client share it. |
| `lib/services/control/control_handler.dart` | All routes as one shelf `Handler`, plus the gate (Origin, Host, token, closing). No socket. |
| `lib/services/control/repository_backend.dart` | Builds the API's types from the repositories and the player. No SQL. |
| `lib/services/control/event_hub.dart` | `/v1/events`: seq numbers, topics, debouncing. No socket. |
| `lib/services/control/control_server.dart` | The only file that opens a socket: `HttpServer` on 127.0.0.1, the WebSocket, the discovery file, a DB-safe `stop()`. |
| `lib/services/control/control_service.dart` | The Riverpod notifier that owns the server, the switch, the token and the policy. The only writer of `control.*` settings. Also the edit and Activity providers. |
| `lib/services/control/edits/` | The write pipeline: `ChangeService` (policy, dry run, journal, undo), the `Operation` framework, and the operations by tier (`ops_*.dart`). |
| `lib/data/repositories/change_repository.dart` | The `control_changes` journal. |
| `lib/features/settings/connections_activity.dart` | Activity: approve, reject, undo. |
| `lib/features/settings/connections_section.dart` | The settings page. |
| `mcp/` | The MCP adapter, its own Dart package and executable. |

To add a transport later (LAN, remote), wrap the same handler in another server
with its own authentication. The handler, backend and contract don't change.

## Finding the app

While the API is on, the app writes `<data>/control/<instance>.json`:

- `<data>` is `%APPDATA%\dev.este2013\marmelade`.
- `<instance>` is `release` or `debug`. A debug and a release build share one data
  folder (and one database), so the build mode is what keeps their files apart.

```json
{ "port": 53817, "token": "…", "pid": 1234, "instance": "release",
  "appVersion": "0.5.3", "startedAt": "2026-11-26T14:00:00.000Z",
  "api": { "version": 1, "revision": 0 } }
```

- The file is written atomically (temp file, then rename) and deleted when the
  server stops.
- If a file is left behind by a crash, connecting to its port is refused.
- The app tries the last port it used first, so a client set up by hand survives a
  restart. If that port is taken, any free port does.

## The gate

Every request, the WebSocket upgrade included, passes these checks in order:

1. **Any `Origin` header → 403 `forbidden_origin`.** Browsers send it; no client of
   this API is a web page. This is what stops an open website from driving the
   player.
2. **`Host` must be exactly `127.0.0.1:<port>` → else 421 `bad_host`.** This defends
   against DNS rebinding. `localhost` is refused too.
3. **`Authorization: Bearer <token>` → else 401 `unauthorized`.** The comparison is
   constant-time.
4. **While the server is stopping → 503 `unavailable`.** The request never reaches
   the backend, because the database may be closing.

An optional `X-Marmelade-Client: <name>/<version>` header names the client in the
settings page.

## Conventions

- **Refs, not bare ids.** `"artist:12"`, `"album:3"`; the kinds are `artist`,
  `album`, `track`, `copyright` (a franchise), `playlist`, `tag` and, from
  revision 3, `part` (a piece of a franchise's structure). Path segments take the
  bare number (`/v1/artists/12`).
- **Absent means null.** Null fields are left out.
- **Enums are strings** (`"mainArtist"`, `"playing"`), never indexes.
- **Credits keep both names.** `name` is the artist as the library knows them.
  `creditedAs` is how this file spelled them, when that differs.
- **Free library text is untrusted.** Notes (and later lyrics) come as
  `{"untrusted": true, "text": "…"}`, so a client handing it to an LLM can mark it
  as data.
- **Pages.** `{"items": […], "offset": 0, "limit": 50, "total": 312}`. The default
  limit is 50 and the maximum is 200; a limit outside that is a 400, not a silent
  trim.
- **Errors.** `{"error": {"code": "not_found", "message": "No artist:12",
  "details": {}}}`. The codes are `bad_request`, `unauthorized`,
  `forbidden_origin`, `bad_host`, `not_found`, `policy_denied`, `unavailable` and
  `internal`.

## Routes (`/v1`)

| Method | Path | Returns |
|---|---|---|
| GET | `/info` | API version and revision, app version and mode, `capabilities`, the policy in force |
| GET | `/search?q=&kinds=artist,album&limit=10` | `candidates` (best first, then by kind), `totals`, `truncated`, `best`. Each candidate: `ref`, `kind`, `name`, `disambiguation`, `artistKind`, `matchedName` (the other name or credit spelling that matched), `context`, `subtitle`. Unknown kinds are ignored. |
| GET | `/artists/{id}` | Name, kind, sort name, disambiguation, other names, links, members / memberOf, voices, copyright, tags, counts, notes (untrusted) |
| GET | `/artists/{id}/tracks?offset&limit` | Page of tracks, album then track order, characters' songs included |
| GET | `/artists/{id}/albums?offset&limit` | Page of album summaries |
| GET | `/albums/{id}` | Album summary, other names, copyrights, tracks in running order |
| GET | `/tracks/{id}` | Track with credits, album, copyright, other names; from revision 4 its `versions`: each group it is in (`group`, `kind`, `variant`, `trackCount`); from revision 7 its `subjects`, who it is about (`ref`, `name`), when it is about anyone |
| GET | `/copyrights/{id}` | Franchise, other names, characters, counts; from revision 3 its `parts` (parents first, each with `parent`, `kind`, `position`, `releaseDate`, `trackCount`) and `notPlacedCount`; from revision 8 its map `links` (`from`, `to`, `label`, `style`, `oneWay`) |
| GET | `/parts/{id}` | One part (revision 3), with its `tracks` in order: `ref`, `name`, `role`; from revision 5 its `height` and `branchOf` when it is on the Path; from revision 6 `hasPicture`; from revision 8 its map `shape` and the `links` touching it |
| GET | `/versions/{id}` | One version group (revision 4): `name`, `kind`, `notes` (untrusted), its `tracks` in order, each `track`, `variant` (null for the original), `album`, `artistName` |
| GET | `/versions/suggestions?scope=album:3&limit=50` | Version groups read from titles, not yet made (revision 4): `suggestions` (each `name`, `tracks` with the `variant` read, `group` when they belong in one that exists) and `truncated`. `scope` keeps those with a song in it; 404 for a scope that is not there |
| GET | `/player` | Status, current track (with `creditedAs`), position, volume, speed, repeat, shuffle, queue index and length |
| GET | `/queue?offset&limit` | Page of queue entries |
| POST | `/player/toggle`, `/play`, `/pause`, `/next`, `/previous`, `/stop` | The player afterwards |
| POST | `/player/seek` `{"positionMs": 5000}` | 〃 |
| POST | `/player/volume` `{"volume": 0.5}` | 〃 |
| POST | `/player/repeat` `{"mode": "off"\|"all"\|"one"}` | 〃 |
| POST | `/player/shuffle` `{"on": true}` | 〃 |
| POST | `/player/play` `{"items": ["album:3"], "mode": "replace"\|"next"\|"append", "start": 0}` | 〃 |
| POST | `/queue/remove` `{"index": 2}`, `/queue/move` `{"from": 3, "to": 1}`, `/queue/clear` | 〃 (revision 1, capability `queue.edit`) |
| GET | `/playlists`, `/playlists/{id}?offset&limit` | Every playlist and folder; one with a page of its tracks (revision 1) |
| GET | `/tags`, `/tags/{id}?offset&limit` | Every tag; one with its artists, albums and a page of tracks (revision 1) |
| GET | `/tracks/{id}/lyrics` | The original and each translation, text untrusted (revision 1) |
| GET | `/operations` | The edit operations: name, tier, title, description, JSON Schema of the arguments (revision 1) |
| POST | `/changes` | Edits -- see below (revision 1, capability `edits`) |
| GET | `/changes?status=&offset&limit`, `/changes/{id}` | Changes and where they stand |
| POST | `/changes/{id}/withdraw` | A client takes back its own pending change |
| GET (WebSocket) | `/events` | See below |

Every `POST /player/*` and `/queue/*` is checked against the **playback** policy.
When it's Off, the response is 403 `policy_denied` with `details.tier`. Reads are
always allowed while the API is on.

**Reserved** for later milestones, and not advertised until they exist:
`/artwork/{ref}?size=`, picture bytes for the Stream Deck.

## Edits (revision 1; merges, deletes, franchises and pictures in 2)

A client sends a **change**: one or more operations, done together or not at all.

```json
POST /v1/changes
{ "summary": "Night drive playlist",
  "ops": [ {"op": "playlist.create", "name": "Night drive"},
           {"op": "playlist.addItems", "playlist": "$0", "items": ["album:3", "track:9"]} ],
  "preview": false }
```

- `GET /v1/operations` lists every operation and its arguments, so no client
  hard-codes them. `"$N"` refers to what operation N of the same change created.
- The app decides what happens from the strictest tier among the operations:
  - **Off** refuses with 403 `policy_denied`, naming the tier and the operations;
  - **Ask me** keeps the change for the person: **202** and status `pending`;
  - **Apply** does it: **200** and status `applied`.
- A change that can't be done as asked is **400**, with `details.ops`: one
  `{index, op, message}` per problem. Nothing is written or recorded.
- `preview: true` checks and describes the change without doing or recording it:
  200, id 0, and the status it *would* get.
- The answer's `change.ops` says, per operation, what it did in a sentence, any
  `created` ref, and `noop` when there was nothing to do.
- **No route approves, rejects or undoes.** Only the person can, in Settings >
  Connections > Activity (or the snackbar's Undo). `change.updated` events tell a
  client when that happens.

How it works inside (`lib/services/control/edits/`):
1. Every operation calls exactly one repository method (or a short fixed
   sequence), so a rename keeps the old name, search is reindexed, and so on.
2. Each change is first run inside a transaction that is rolled back: this checks
   every argument against the library as it is (later operations see what earlier
   ones did) and produces the sentences, without writing.
3. If it is to happen, it runs again for real, in one transaction with its journal
   row in `control_changes` (schema v16, local only, never in a transfer bundle).
4. Each operation records its **inverse**. Undo runs those, last first. An inverse
   carries `_expect`, the state it must still find; if something was edited
   since, undo stops with "changed since", and the person can force it.
5. Undoing a rename is exact: renaming back is followed by a step that removes
   the former name the repository kept and restores any alias the rename
   swallowed. Undoing a filing (`album.setCopyright`, `track.setCopyright`)
   puts back the verified mark too. What can't be reverted otherwise: rows the
   app marked verified stay verified, and re-added rows get new ids.
7. **Merges and deletes are undone exactly** (revision 2). Before one runs,
   `SnapshotRepository` captures every row around the artists, albums,
   playlists, tags or franchises involved -- their own rows, everything that
   points at them, their Home tiles -- with ids and raw values. Undo
   (`snapshot.restore`) deletes what is there now and puts the capture back in
   one transaction, foreign keys deferred, then reindexes search. Its `_expect`
   is a fingerprint of that neighbourhood taken right after the change, so an
   edit made since stops the undo. That fingerprint ignores bookkeeping
   (`updated_at`, `added_at`, `is_verified`, the ids of related rows): by the
   time a merge is put back, the later steps of the same change have been
   undone, and their undos restore content but stamp new times and ids --
   which, compared exactly, read as an edit nobody made. A test reads `PRAGMA foreign_key_list` and
   fails if a new foreign key to one of those tables isn't in the capture spec.
8. **Some work can't wait inside a transaction.** `Operation.resolve` runs once,
   when the change is sent, before the dry run and outside any transaction:
   `picture.set` fetches and squares its picture there and stores it in the art
   store (content-addressed, so harmless if never approved). What it found is
   added to the op as `_picture` -- an underscore key, which a client can't send
   (they are stripped on the way in) -- and kept with a proposal, so approving
   sets exactly the picture that was shown, without fetching again.
6. `EditContext.settle()` waits one timer tick before every operation, and
   between a write and a read that must see it. Drift keeps a stream's last
   result for a tick, and writes made in a nested repository transaction don't
   invalidate it, so without this a read right after a write gets the old rows.

Operations by tier (see `/v1/operations` for the arguments):

| Tier | Operations |
|---|---|
| `collections` | `playlist.create`, `.rename`, `.setDescription`, `.addItems`, `.removeTracks`, `.moveTrack`; `tag.create`, `.rename`, `.attach`, `.detach`; `favourite.set` |
| `notesNamesLinks` | `{artist,album,track,copyright}.addOtherName` / `.removeOtherName`; `artist.setNotes`, `copyright.setNotes`; `artist.addLink` / `.removeLink`; `track.setLyrics` / `.removeLyrics` |
| `notesNamesLinks` (revision 2) | `picture.set` `{target, url, crop?}`; from revision 6 `target` may be a part |
| `renameKindCredits` | `artist.update`, `album.update`, `track.update`; `track.setCredits`, `track.setAlbum`; `artist.create`; `artist.addMember` / `.removeMember`; `character.setCopyright`, `.addVoice`, `.removeVoice`; `album.setCopyright`, `track.setCopyright`; `copyright.create` (revision 2); `track.setSubjects` `{track, subjects}` (revision 7) |
| `renameKindCredits` (revision 3) | `part.create` `{copyright or parent, name, kind?, releaseDate?, notes?, position?, tracks?, albums?, role?}`, `part.update`, `part.addTracks` `{part, tracks?, albums?, role?}`, `part.removeTracks`, `part.setRole` |
| `renameKindCredits` (revision 5) | `part.create` and `part.update` take `height` (a number, or null) and `branchOf` (a part, `"$N"`, or null) |
| `renameKindCredits` (revision 8) | `part.setShape` `{part, shape}` (null takes it off the map), `part.link` `{from, to, label?, style?, oneWay?}`, `part.unlink` `{from, to}` |
| `renameKindCredits` (revision 4) | `versions.create` `{tracks, name?, kind?, notes?}`, `versions.update`, `versions.addTracks` `{versions, tracks}`, `versions.removeTracks`, `versions.setVariant` `{versions, tracks, variant}` |
| `mergeSplitDelete` (revision 2) | `artist.merge` `{keep, merge}`, `album.merge` `{keep, merge}`; `playlist.delete`, `tag.delete`, `copyright.delete`; `part.delete` (revision 3); `versions.delete` (revision 4) |

**Parts** (revision 3). A franchise's structure is a tree of parts -- a
game, a season, an act, a region, a floor -- and each part holds songs in an
order, each with an optional role (`opening`, `boss`, `area`...). `kind` and
`role` are open words: the app draws the ones it knows with an icon and shows
any other as written. A part only arranges the franchise's own songs (filed
under it, on an album filed under it, or sung by one of its characters); a song
can be in several parts. `albums` on `part.create` and `part.addTracks` puts in
an album's songs, in disc and track order. `parent` may be `"$N"`, a part made
earlier in the same change, so a whole tree goes in as one change. Playing a
`part:` ref plays it and the parts inside it in the page's order.

**The Path** (revision 5). A part with a `height` is a stop on the franchise's
Path view, and the parts with a height under one parent make one trail. Higher
numbers sit higher up: a climb counts up from its start (0, 1, 2...), a
descent down (0, -1, -2...). A trail whose heights add up above zero is a
climb, drawn summit first and played from its lowest stop; any other is read
and played from the top down. Siblings at the same height are a fork, drawn
side by side. `branchOf` makes a part a side path leaving from another stop (a
secret floor off a chamber): give it a height between the stops it lies
between, and it is drawn beside the trail there, after any stop at the same
height. A stop holds its own songs and those of the parts inside it, unless
those have a trail of their own; a stop with no songs is not drawn. Deleting a
stop leaves its side branches on the Path as plain stops, and undoing the
delete links them again. From revision 6 a part can have a picture of the
place (`picture.set` with a `part:` target), shown behind its tile on the
Path; without one, the tile shows the cover most of its songs share.

**Maps** (revision 8). A part with a `shape` is a place on its parent's
map; the top-level parts with shapes make the franchise's own map. A shape is
either a node, `{"node": [x, y], "size": 40}` (a round marker, `size` its
radius), or an outline, `{"outline": [[x, y], ...], "smooth": false}` (at
least 3 points, at most 400; `smooth` curves through them). Both take
`border` (`"#RRGGBB"` or `"#AARRGGBB"`, else a colour of the app's choosing),
`fill` (`"auto"`, the place's picture when it has one; `"picture"`; `"none"`;
or a colour) and `label` (`[x, y]`, where its name is written). x runs right
and y down, in any unit: each map is scaled to fit what is drawn on it, so
only the places' positions relative to one another matter. Rain World-style
maps are nodes; Hollow Knight-style maps are outlines that touch. A place
whose own parts have shapes opens onto their map; any other opens its songs.
A place holds its own songs and those of every part inside it, drawn or not;
songs in no drawn place are listed beside the top map.

`part.link` joins two places of the same franchise with a way (a gate, a
road, a tram line): `label` is written halfway along, `style` is `"solid"`
or `"dashed"` (a secret or hidden way), `oneWay` draws an arrow from `from` to
`to`. A pair holds one way: linking it again, in either direction, replaces
it, and `part.unlink` takes it away whichever end is named. A way is drawn
only when both places are on the same map. Deleting a place takes its ways
with it; undoing the delete brings them back. Shapes and ways travel with a
library export; an import keeps a shape already drawn here and adds a way
only between places not already joined.

**Who a song is about** (revision 7). `track.setSubjects` says who a track
is about -- a character's theme, a boss's battle music, a character demo --
as a list of artist refs in order; an empty list clears it. It is not a
credit: the track's performers, its franchise, the artists' own song lists
and their counts are untouched. The app's Cast view on a franchise page
shows a character's themes beside the songs they sing, and a character's
page has a Themes row. Merging artists carries the links to the one kept;
deleting an artist takes them with it, and undoing the delete puts them
back.

**Versions** (revision 4). A version group holds songs that are versions of
one song -- the original, its instrumental, remixes, a music-box or live
version, the same recording on another album -- from anywhere in the library:
nothing ties a group to an album, an artist or a franchise. Each song has a
`variant`, a short label (`Instrumental`, `Music Box`, `Kubbi Remix`), or null
for the original; a group can hold two originals when the same recording came
out twice. `tracks` items are a track ref or `{track, variant}`; on
`versions.addTracks` a bare ref leaves an existing song's variant alone. `kind`
is `versions` (default) or `thread`, a looser family in order (a leitmotif); a
song is in at most one `versions` group, and the refusal names the one it is
in. `name` defaults to the original's title with its version read off.
Suggestions read titles: a version at the end, in brackets or after a dash
("(Instrumental Ver.)", "- Relics of the Past Mix"), `(Original Mix)` as the
original, `[Bonus Track]` and `(feat. ...)` as not versions; songs pair when the
rest matches and they share an album or someone credited, and two that name no
version only when they also last about as long. Playing a `versions:` ref plays
its songs in order.

**Pictures** (`picture.set`). `url` is an image, or a page whose own picture
(`og:image` and the like, as the app's link picker reads it) is used.
- A part's picture is a place, shown wide: it is kept as it came, never made
  square, and `crop` is refused for it.
- Other pictures are square. `crop` `{x, y, size}` is the square to keep, in the
  picture's own pixels, kept inside it. Without one, a picture square to within
  2% is kept as it came; anything else is kept whole and padded with black bands
  to a square. Cut or padded pictures are PNG, at most 1024 across. The app's
  own crop dialog is unchanged: this is only for apps, which have no one to ask.
- Fetching goes through `PictureFetcher`: http and https only; every hop's host
  is resolved and refused if any address is loopback, private, link-local,
  carrier-grade NAT, unique-local, multicast or unspecified (IPv4-mapped, NAT64
  and 6to4 forms judged by the IPv4 inside); redirects are followed by hand, at
  most 5; 20 MB and 15 s per request. Residual risk: a name that resolves to a
  public address when checked and a private one when connected (DNS
  rebinding). Accepted for a tool that fetches pictures for the person's own
  library.
- The answer's `change.ops[i].picture` `{storedPath, width, height, shaping,
  from}` describes the picture as stored; Activity shows it beside the line.
- Undo (`picture.restore`) puts back the previous picture -- or none -- and the
  verified mark.

**Merges and deletes** are in `mergeSplitDelete`: always a proposal, whatever the
setting says (Off or Ask me; Apply is not offered). Each undoes exactly (see 7
above). A playlist delete takes the playlists inside it too; a franchise delete
leaves what was filed under it, unfiled. `playlist.delete` and `tag.delete`
were undo-only steps before; they keep their names and their `_expect` shapes, so
undoing a change journalled back then still works.

Left out on purpose: artist split, deleting artists, albums or tracks, a picture
from a file on disk, tag pictures, smart-playlist queries, and album
descriptions, track notes and ratings. No screen shows those last three, and an
edit nobody can see is a bad edit.

**Sync.** Library sync only adds. A rename on this machine arrives on another as a
new artist or album, because the importer matches by name. A rename's review
sentence says so when a sync folder is set.

## Events: `/v1/events`

Server to client, every message has this shape:

```json
{ "v": 1, "seq": 42, "type": "player.changed", "at": "…", "data": { … } }
```

| type | When | data |
|---|---|---|
| `hello` | First, on every connection | `api`, `capabilities`, `player`, `topics` |
| `change.updated` | A change was made, proposed, decided, undone or withdrawn (revision 1) | `id`, `status`, `client`, `summary` |
| `player.changed` | Status, track, volume, repeat, shuffle or error changed. A burst is sent once. | The whole player |
| `player.position` | Once a second while playing, opt-in | `positionMs`, `durationMs` |
| `queue.changed` | Queue order or length changed | `queueLength`, `queueIndex` (re-read `/queue`) |
| `library.changed` | After the library has been quiet for 500 ms (a scan is one message) | `kinds`: `["artist", "track", …]` |
| `server.closing` | App closing, switch off, token regenerated | `reason` |

- `seq` starts at 1 per connection and goes up by one. A gap means re-read.
- The client to server message is
  `{"type": "subscribe", "topics": ["player", "position", "queue", "library", "changes"]}`.
  By default a connection gets everything except `position`. Anything else a client
  sends is ignored.

## Versioning

`/v1` only grows. New fields, routes, event types, enum values and capabilities can
appear at any time, and `revision` counts them. Clients ignore what they don't
know, and test for a `capability` rather than comparing numbers. A breaking change
means `/v2`, served beside `/v1` for at least one release.

## Policy

There's one tier setting each: **Off / Ask me / Apply**.

| Tier | Covers | Status |
|---|---|---|
| `playback` | Transport and queue | Off or Apply (default Apply once the API is on) |
| `collections` | Playlists, tags, favourites | Off, Ask me or Apply (default Apply) |
| `notesNamesLinks` | Notes, other names, links, lyrics, pictures | Off, Ask me or Apply (default Off) |
| `renameKindCredits` | Renames, kinds, credits, filing | Off, Ask me or Apply (default Off) |
| `mergeSplitDelete` | Merge, delete (split later) | Off or Ask me (default Off); **never** Apply |

The app enforces the policy, not the client. No route can change the policy, the
token, the port or the switch.

## Lifecycle

`main()` builds the `ProviderContainer` itself (`UncontrolledProviderScope`) so the
window-close path can reach the control service. On close,
`AppServices.dispose(first: [...])` stops the control server before the audio
engine and the database. `ControlServer.stop()`:

1. refuses new requests (503);
2. sends `server.closing` on every socket and closes it;
3. lets in-flight requests finish (bounded, 2 s);
4. closes the listener gracefully, then forcibly if it overruns;
5. deletes the discovery file.

The backend's database watches are cancelled before the database closes. This is
pinned by `test/app/shutdown_order_test.dart`.

## The MCP adapter

`mcp/bin/marmelade_mcp.dart` is compiled to `marmelade_mcp.exe` and shipped beside
`marmelade.exe`. It's a hand-rolled JSON-RPC 2.0 server over stdio: initialize
(protocol versions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05), ping,
tools/list and tools/call.

- It reads the discovery file on every call, so a restart or a new token needs no
  client restart.
- It says plainly when marmelade isn't running.
- It forwards the MCP client's name.
- It moves untrusted library text out of the JSON into marked `library data`
  blocks.
- It lists only the tools whose capability the app advertises, and whose
  operations the app's `/v1/operations` offers.

Reading: `find`, `get_artist`, `list_artist_tracks`, `list_artist_releases`,
`get_album`, `get_track`, `get_copyright`, `get_part`, `get_versions`,
`suggest_versions`, `list_playlists`, `get_playlist`, `list_tags`, `get_tag`,
`get_lyrics`, `now_playing`. Parts and version groups are edited through
`apply_changes`.

Playing: `play`, `playback`, `edit_queue`.

Editing, each sending one change: `create_playlist`, `edit_playlist`,
`tag_items`, `set_favourite`, `edit_names_and_links`, `set_lyrics`,
`edit_artist`, `create_artist`, `edit_album`, `edit_track`, `set_credits`,
`set_picture`, `create_copyright` (with albums, tracks and characters to file),
`merge_artists`, `merge_albums`, `delete_items`, plus `apply_changes` for a batch
and `change_status`. Notes on the edit tools:
- Every edit tool takes `summary` (shown to the person reviewing) and `preview`.
- The result says plainly whether the change was done, is waiting for approval
  ("do not send it again"), or was refused, and why, per operation.
- `apply_changes` builds its description from the running app's catalogue.
- Merge and delete tools say they always wait for approval. `set_picture` is the
  one tool with `openWorldHint` true: it makes the app fetch from the web.

Every tool except `find` and the list tools takes refs.

```powershell
cd mcp; dart pub get; dart test
dart compile exe bin/marmelade_mcp.dart -o ..\build\windows\x64\runner\Debug\marmelade_mcp.exe
```

A release has the adapter twice: in the Windows zip, and by itself as
`marmelade_mcp-<version>-windows-x64.exe`. `flutter build` does not make one, so a
build from source has none until it is compiled as above.

Settings > Connections runs the adapter with `--version`. When it is missing, does
not start, or was made for another version, the page offers to download the one from
the running version's own release (`lib/services/control/mcp_adapter.dart`), checked
against GitHub's size and SHA-256 like an update is. One compiled by hand says
`source`, and is left alone. To give it a version, add
`"-DMARMELADE_VERSION=<version>"`.

MCP clients keep the adapter running, and Windows won't overwrite a running exe. It
can be renamed though, which is how both the updater and that download replace it.
The client uses the new one once it is restarted. Unpacking a new version by hand
over the old one does need the clients closed first.
