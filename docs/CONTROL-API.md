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
  `album`, `track`, `copyright` (a franchise), `playlist` and `tag`. Path segments
  take the bare number (`/v1/artists/12`).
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
| GET | `/tracks/{id}` | Track with credits, album, copyright, other names |
| GET | `/copyrights/{id}` | Franchise, other names, characters, counts |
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

## Edits (revision 1)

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
   swallowed. What can't be reverted: rows the app marked verified stay
   verified, and re-added rows get new ids.
6. `EditContext.settle()` waits one timer tick before every operation, and
   between a write and a read that must see it. Drift keeps a stream's last
   result for a tick, and writes made in a nested repository transaction don't
   invalidate it, so without this a read right after a write gets the old rows.

Operations by tier (see `/v1/operations` for the arguments):

| Tier | Operations |
|---|---|
| `collections` | `playlist.create`, `.rename`, `.setDescription`, `.addItems`, `.removeTracks`, `.moveTrack`; `tag.create`, `.rename`, `.attach`, `.detach`; `favourite.set` |
| `notesNamesLinks` | `{artist,album,track,copyright}.addOtherName` / `.removeOtherName`; `artist.setNotes`, `copyright.setNotes`; `artist.addLink` / `.removeLink`; `track.setLyrics` / `.removeLyrics` |
| `renameKindCredits` | `artist.update`, `album.update`, `track.update`; `track.setCredits`, `track.setAlbum`; `artist.create`; `artist.addMember` / `.removeMember`; `character.setCopyright`, `.addVoice`, `.removeVoice`; `album.setCopyright`, `track.setCopyright` |

Left out on purpose: merge, split, deletes (other than undoing an app's own
creations), pictures, smart-playlist queries, and album descriptions, track
notes and ratings. No screen shows those last three, and an edit nobody can see
is a bad edit.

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
| `notesNamesLinks` | Notes, other names, links, lyrics | Off, Ask me or Apply (default Off) |
| `renameKindCredits` | Renames, kinds, credits, filing | Off, Ask me or Apply (default Off) |
| `mergeSplitDelete` | Merge, split, delete | Not available yet; **never** Apply |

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
`get_album`, `get_track`, `get_copyright`, `list_playlists`, `get_playlist`,
`list_tags`, `get_tag`, `get_lyrics`, `now_playing`.

Playing: `play`, `playback`, `edit_queue`.

Editing, each sending one change: `create_playlist`, `edit_playlist`,
`tag_items`, `set_favourite`, `edit_names_and_links`, `set_lyrics`,
`edit_artist`, `create_artist`, `edit_album`, `edit_track`, `set_credits`, plus
`apply_changes` for a batch and `change_status`. Notes on the edit tools:
- Every edit tool takes `summary` (shown to the person reviewing) and `preview`.
- The result says plainly whether the change was done, is waiting for approval
  ("do not send it again"), or was refused, and why, per operation.
- `apply_changes` builds its description from the running app's catalogue.

Every tool except `find` and the list tools takes refs.

```powershell
cd mcp; dart pub get; dart test
dart compile exe bin/marmelade_mcp.dart -o ..\build\windows\x64\runner\Debug\marmelade_mcp.exe
```

Windows won't replace a running exe, and MCP clients keep the adapter running.
Close them before updating marmelade.
