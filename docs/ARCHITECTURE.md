# Architecture

## Target and constraints

Windows is the primary and only supported target for now. The code avoids
Windows-only APIs where a portable equivalent exists, and isolates the rest
behind interfaces (`lib/platform/`), so adding Linux/macOS later is a matter of
writing new implementations rather than untangling the app.

Out of scope, deliberately: video, streaming services, online metadata
lookup, accounts, telemetry.

## Layers

```
lib/
  app/          MaterialApp, router, theme, window management
  features/     one folder per screen area; UI + its controllers
  domain/       pure Dart: models, artist matching, search grammar
  data/         drift database, DAOs, metadata parsing, filesystem scanning
  services/     audio engine, remote-control socket, updater, art store
  platform/     thin OS-specific wrappers (file identity, media keys, accent)
```

Dependencies point inward: `features` → `domain` ← `data`. `domain` imports
nothing from `data` or `features`, which keeps the artist-matching and search
logic unit-testable without a database or a Flutter binding.

## Key decisions

### State management: Riverpod 3

Providers are the seam between UI and services. `riverpod_generator` is used for
brevity. `riverpod_lint`/`custom_lint` are **not** installed — they currently
pin `analyzer ^6` and cannot resolve against Riverpod 3 / `riverpod_annotation`
4. Revisit when upstream catches up.

### Database: drift over SQLite

SQLite via `package:sqlite3` 3.x, which ships the native library through
Dart **native assets** — no `sqlite3_flutter_libs` (that package is now an
EOL no-op shim) and no manual DLL wrangling. Verified: SQLite 3.53.4 with FTS5
(`unicode61` tokenizer) and WAL journaling, with `sqlite3.dll` placed in the
bundle automatically by the build.

FTS5 matters: it backs the unified search index that makes every artist, album,
tag and alias reachable from one query.

Generated drift code is committed. It keeps CI from needing a codegen step
before it can compile, and makes schema changes visible in review.

SQLite plans queries from statistics that only `ANALYZE` gathers, and the app
never asks for them by itself. Without them a page can be planned from a bad
guess: on a synthetic library of twenty thousand songs one artist's page took
about fifteen seconds -- the planner read every "main artist" credit in the
library to find each song's picture -- and about a millisecond once the
statistics existed. The real library has not been measured, so it is a button
and not a startup step: Settings, Feedback, Tools, Optimise database runs
`PRAGMA optimize(0x10002)` (`MarmeladeDatabase.optimize`), which analyses only
the tables that have none or have grown 25-fold, over *every* table rather than
the ones this connection happened to plan a query for. It says what it changed by
comparing `sqlite_stat1` before and after, because SQLite's own answer is never
"nothing to do": an empty table never gets a statistics row, so it offers to
analyse it again every time.

### Audio: flutter_soloud

Chosen over `just_audio`/`media_kit` because it is the only option that covers
every audio requirement in one engine, on Windows, natively:

| Requirement | SoLoud provides |
|---|---|
| MP3 / FLAC / WAV decode | miniaudio + bundled FLAC/ogg/vorbis/opus |
| Spectrum visualizer | FFT + waveform taps (`AudioData`) |
| Equalizer | parametric EQ, 1–64 bands, log-spaced 30 Hz–16 kHz |
| Playback speed | `setRelativePlaySpeed` |
| Output device choice | `listPlaybackDevices` / `changeDevice` |
| Gapless / crossfade | `playClocked`, `playScheduled`, `fadeVolume` |
| Waveform seek bar | `readSamplesFromFile` |

It is wrapped behind a `PlaybackEngine` interface (`services/audio/`) so the
engine can be swapped without touching player logic.

Two SoLoud behaviours worth remembering, both found the hard way:

- The visualization tap reads **post-mix output**. Playing at volume 0, or
  during a track's silent intro, yields an all-zero FFT buffer. That is not a
  bug in the tap.
- `bufferSize: 1024` gives visibly better FFT resolution than the 2048 default,
  so that is the app default.

`LoadMode.memory` is the default: instant seeking at the cost of RAM (a decoded
4-minute stereo track is ~80 MB). `LoadMode.disk` is exposed as a setting for
people who would rather trade seek latency for memory.

### Metadata: audio_metadata_reader, raw parsers only

The package is pure Dart, handles ID3v1/ID3v2/Vorbis/RIFF/APE, and can **write**
tags — which the app needs for pushing database edits back into files.

The app calls `readAllMetadata()` and maps the format-specific `ParserTag`
itself. It deliberately does **not** use the convenience `readMetadata()`
wrapper, because that wrapper loses exactly the information the credits model is
built on:

- for MP3 it resolves `artist` as `TPE2 ?? TPE1`, so the *album* artist shadows
  the *track* artist;
- for FLAC it takes `artist.firstOrNull`, discarding multi-value `ARTIST`
  fields — the one case where the file already told us there are several artists.

Mapping the raw frames instead also gives access to `TCOM` (composer), `TEXT`
(lyricist), `TPE4` (remixer), `TOPE` (original artist), `TLAN` (language),
`TXXX` custom frames, `POPM` (rating), embedded `APIC` pictures with their
declared type, and Vorbis ReplayGain fields.

### Theme: Material 3 with the Windows accent colour

`dynamic_color`'s `SystemAccentColor` seeds the scheme from the OS accent.
Album art recolouring uses Flutter's built-in
`ColorScheme.fromImageProvider()` (`palette_generator` is discontinued, and the
built-in is a better fit: it yields a whole coherent M3 scheme, not just a
swatch).

### Searching: tiers, not a score

Two FTS5 indexes back the search box, and both are needed. `search_tokens`
(`unicode61`, diacritics folded) gives ranked word and prefix matching, which is
what makes results appear while you type. `search_trigrams` gives substring
matching, which is the only thing that works mid-word and the only thing that
works at all for a run of Japanese — `unicode61` treats one as a single token,
so a substring of it can never match there.

Ranking is a small integer tier rather than a relevance score. A single opaque
number is impossible to argue with when a result looks wrong, and "the exact
name you typed comes first" is a promise worth being able to check:

| tier | what matched |
| --- | --- |
| 4 | the name is exactly what was typed |
| 3 | the name, or another name it goes by, starts with what was typed |
| 2 | every word matched the name or an alias |
| 1 | matched something else — a credited artist, the album, a tag's category |
| 0 | matched only as a substring |

Within a kind, a tie is broken by how much music the thing accounts for, then by
name. Across kinds — which only decides the single result the view leads with —
an artist named *Amiga* beats a track called *Amiga*.

Two details that are easy to get wrong:

- **User text never reaches `MATCH`.** FTS5 reads `AND`, `OR`, `NOT`, `NEAR`,
  `-`, `*`, `:` and `"` as syntax, so `AC/DC -` would be a syntax error rather
  than a search. Only runs of letters, digits and marks are kept, each quoted as
  its own prefix phrase.
- **What was typed without a space is one word.** The tokenizer splits on
  punctuation, so `S.O.S` is three one-letter tokens; ANDed as separate
  prefixes they matched every "Original Soundtrack". `searchWords` groups the
  terms by the spaces they were typed with, and each group is matched as a
  phrase, `("s o s"* OR "sos")`, so the letters must stand together. A short,
  all-letter word also tries itself spelled out (`SOS` finds `S.O.S`), letters
  typed one by one (`S O S`) count as one word, the substring needle keeps the
  inner punctuation (`s.o.s`), and the exact-name check ignores punctuation.
- **A trigram `MATCH` needs three characters.** Two of them is an ordinary
  Japanese word, not half a typed one, so a short query containing a script
  written without spaces falls back to scanning the same haystack with `instr`.

Results are hydrated through the same queries the library grid and lists use, so
a card in search shows exactly what that card shows anywhere else. The ranking
decides *which* things; it never decides what a thing looks like.

The index is maintained per edit, and **Settings → Library → Search index**
rebuilds it. That repair path is not optional: a bug in the bookkeeping leaves
search quietly wrong — finding a name nobody has used for months, or missing one
that is right there — and for a while one did exactly that, because every caller
passed `'artist'` where the index stores `'art'`. `SearchEntity` is now an enum
that carries its own key, so the two cannot disagree again.

What a row says is *copied* into the index when it is written: a track's text
names everyone credited on it and the title of its album, an album's names its
album artist. So an edit that changes a name has to write it again for every row
that copied it -- renaming, merging or splitting an artist, renaming an album,
and splitting a credit in the review queue -- or searching the new name finds the
artist and none of their songs, and the old name goes on finding them, until the
next scan's rebuild. Those edits call `SearchIndexer.reindexWorkOf` (an artist's
songs and albums), `reindexTracksOfAlbum` and `reindexTracks` (a list of ids),
which are one delete and one insert per index however many rows there are. That
matters: the entity columns of an FTS5 table are `UNINDEXED`, so every
per-entity delete reads the whole table, and `reindexEntity` once per song of an
artist with a few thousand is a few thousand scans. A save that does not change
the name does not call them.

### Suggesting a romanisation: kana yes, kanji no

A title in Japanese is found by someone typing it in Latin letters only if
somebody wrote that down as an alias. Choosing **Romanisation** for an empty
alias field now fills it in (`domain/text/romanize.dart`, wired in
`AliasSection`, which the artist, album and track editors all share).

It reads **kana**, which is a syllabary with fixed readings, and nothing else.
A kanji's reading depends on the word around it, so reading one takes a
dictionary, and a plausible wrong reading looks finished when it is not. They
stay where they were, spaced off from the kana beside them and *selected*, so the
first can be typed over; a note says they were left. Two ways of reading them were
looked at and are not used: Windows has a Japanese reading engine
(`JapanesePhoneticAnalyzer`) but it answers only when the Japanese language pack
is installed, and returns an empty list otherwise; and a dictionary is tens of
megabytes for a convenience.

The conventions are the ones that make the result a **search key somebody can
type**, which is what the matcher in `normalize.dart` rewards:

- ASCII with long vowels doubled (`toukyou`, `suupaa`), not macrons -- nobody
  types a macron, and `ō` folds to `o` anyway.
- No apostrophe after ん (`shinya`): the matcher turns punctuation into a word
  break, which would split what was typed as one word.
- は, へ, を read as particles (`wa`, `e`, `o`) where a title has them -- after a
  kanji, a katakana or Latin word, a space, or a final へ -- and are set apart
  with spaces, which is what turns `君の名は` into a title and not a word. の is
  set apart the same way (`ミクのうた` becomes `Miku no Uta`) though it reads the
  same anywhere. After hiragana there is no telling は from the end of a word, so
  it stays `ha`: the one known wrong answer (`こんにちは`), and a one-letter fix.
- Anything with no rule -- `★`, `♪`, `†`, brackets, other scripts -- is left exactly
  as it was. Decoration is part of the title.

It never overwrites what somebody typed, takes its own suggestion back if the
kind changes again, and offers nothing when there is nothing to read (a name
already in Latin letters), when it would only change width (`ＲＥＯＬ`), or when the
alias already exists.

### Smart playlists: the query is the playlist

A smart playlist stores no tracks. It is a query plus the library, evaluated when
you look at it, which is why there is no cache to go stale and no "refresh"
button to explain. It stores the text as typed, in a small grammar meant to be
retyped from memory:

```
artist:Nanahira tag:hardcore -tag:remix added:<30d year:>=2015
```

Bare words go through the search index, so a smart playlist inherits the credit
splitting for free: `camellia` collects the collaborations, not just the tracks
where that name happens to be first. Everything with a field becomes SQL against
the catalog, where dates and numbers belong. `tag:` reads the effective tags, so
a tag on the album counts here exactly as it counts everywhere else. So does
`copyright:`, which reads the same view a franchise's own page does, and so agrees
with it; `character:` is `artist:` narrowed to fictional characters; and
`voiced:"Aoi Yuki"` is the songs of the characters she plays, where
`artist:"Aoi Yuki"` is her own -- the two together are all of hers.

Two deliberate choices:

- **Nothing is rejected.** A query is typed one character at a time, and
  `year:>` is a state on the way to `year:>2015`. An unparseable field value is
  kept as a search word instead of being dropped, and the field says back what
  it understood as you type.
- **`<` reads as "within".** `added:<30d` means added in the last thirty days,
  which is what someone typing it means, even though the comparison on the
  stored timestamp runs the other way. The inversion is written out rather than
  being clever, because it is exactly the kind of thing a refactor reverses.

A *hybrid* playlist is the query's results plus rows added by hand, minus
explicit exclusions. The exclusion is the reason hybrid exists: one otherwise
perfect query with one song you never want to hear.

### Franchises and characters: a song belongs through three routes

A *copyright* is a franchise -- an anime, a game, a series. It has a picture,
other titles, characters, albums and songs, and a page and a rail destination of
its own, the way an artist does. A *character* is not a new table: it is an
artist of kind `character`, so it keeps everything an artist has (a picture, tags,
aliases, credits), and all it adds is a franchise and the real artists who play it
(`character_voices`, many to many). That is what lets "Madoka Kaname" and "Aoi
Yuki" each have a page while being linked, instead of one artist called
"Madoka Kaname CV:Aoi Yuki".

Nobody should have to tag every song of a soundtrack by hand, so which franchise a
song is in is read rather than stored. `v_track_copyrights` has three routes: the
song's own filing, its album's, and a character credited on it in any role. The
song's own wins over its album's -- a crossover on a compilation is not the
compilation's. `v_album_copyrights` has two: filed under it, or credited to one of
its characters, because a character's single belongs to its franchise whether or
not anybody filed it. The same franchise can arrive by two routes, so everything
that counts, counts `DISTINCT`.

Two rules keep it from lying:

- **Only while it is a character.** A franchise on an artist counts only while its
  kind is `character`. It is kept when the kind is changed away, so changing it
  back forgets nothing, but nothing lists a former character as one.
- **Whatever rewrites an artist carries it.** A rename keeps the old name as an
  alias, a franchise's too. Merging carries the voices both ways and the
  franchise. And three search rows are built from these links -- a franchise's
  names its characters, a character's names its franchise and its voices, a voice's
  names the characters they play -- so renaming an artist, changing its kind,
  merging it and splitting it all refresh those neighbours
  (`SearchIndexer.neighboursOfArtist`, read *before* a delete, because the links
  go with the artist).

An artist's own songs follow the same idea, in `v_artist_tracks`: what they are
credited on, in any role, plus the songs of the characters they play. A voice
actor's page, the track count beside their name and what a Home tile plays all read
it, so "All tracks" is all of them and the list and the number cannot disagree. It
runs one way and one step: a character's page is its own songs and never its
voice's, a character that has stopped being one is nobody's role, and a song
credited to both the actor and the character is one row. (`artist:` in a smart
query is deliberately still *their own* credits; `voiced:` is the characters'.)

Their releases have a twin view, `v_artist_albums`, read by the same kind of
consumers: the Releases row, the "N releases" headline over it and the release
count in a search result. An album is theirs when they are its album artist, when
any song on their page is on it (so it is defined *through* `v_artist_tracks`, and
the two cannot disagree about what "theirs" means), or when it is credited to a
character they play. The same two rules apply: a character's releases are its own
and never its voice's, and it goes one step only. A song on no album adds nothing.

A franchise can be pinned to the home page: `HomeItemKind.copyright`, the seventh
kind. Kinds are stored by name, so it needed no migration, and a tile reads its
name, picture and counts from the same tables and views the Copyrights grid does
(`COUNT(DISTINCT)` over `v_track_copyrights`), so the two cannot disagree. Playing
a tile asks the library for the franchise's songs rather than running a second
query, so it queues exactly what the franchise's page lists. `home_items.ref_id` is
not a foreign key, so nothing cascades: `CopyrightRepository.delete` removes the
franchise's tiles itself, and `HomeRepository.watchHome` reads `copyrights` so a
rename or a new picture redraws the page.

### One open copy per library (Windows)

`OneAtATime.claim` runs before anything else touches the library. It locks
`marmelade.lock`, next to the database, for as long as the app runs, and writes
its process id there. The system drops the lock when the process ends, so a
crash does not leave the app unable to start.

A start that finds the lock taken looks for that process's window. If it shows
one, it is brought to the front and the new start ends with code 0. If it does
not, that copy is closing, or still starting, and is waited for.

It is the library that is locked, so a copy with its own, through
`MARMELADE_DATA`, is not affected. `--self-test` opens no library and does not
ask. The updater waits for the old process to end before it starts the new
version, and the installer does not start while a copy is open.

### Transfer between computers: merge, never restore

The same music on two machines, with the tagging done on whichever one it was
downloaded to. A bundle of portable JSON carries everything hand-entered, keyed
by what things *are* — a normalised name, an image's sha256, a track's payload
fingerprint — so it means the same thing on a machine that has never seen this
library. Files are matched on `quick_key`, which covers the audio bytes only and
therefore survives retagging.

The decision that shapes it: **both machines get used**, and nothing in the
schema reliably says which edit came first — favourite toggles and play counters
are written with raw SQL that never touches `updated_at`, and ten tables have no
timestamp at all. So there is no last-writer-wins. Collections are unioned,
scalars only fill blanks, flags are additive, counters take the larger side, and
disagreements are counted rather than resolved silently. The cost is that
deletions do not propagate; of the two ways to be wrong, resurrecting a tag is
the one you can see.

Sharing is a folder, not a service: each machine writes only
`<folder>/machines/<its own id>/` and reads the others, so no two computers ever
write the same file and a cloud client can sync it whenever it likes. Put the
folder in Drive or Dropbox and that is the integration. Audio is opt-in.

Two devices on the same Wi-Fi can also do it directly, songs included. The same
bundle and the same merge, over a connection between the two.

See [TRANSFER.md](TRANSFER.md) and [NEARBY.md](NEARBY.md).

### Lyrics: markdown with timestamps

One format covering the three states lyrics actually arrive in -- a block of
text pasted from anywhere, an LRC file where every line is timed, and the one
this app is for: markdown where a timestamp on its own line starts a new
paragraph, so a song scrolls a verse at a time rather than a word at a time.

Markdown is deliberately a subset: headings, emphasis, `>` notes, paragraphs.
Lyrics are short structured text with the occasional aside, and every construct
beyond that list is one more thing that renders differently from what someone
typed. Nothing throws -- files come from strangers and the editor feeds it text
that is half-typed by definition, so a malformed timestamp becomes text.

Translations are separate rows keyed by `(track, language)`, aligned to the
original by timestamp when both are timed and by position when they are not. A
verse the translation skipped stays untranslated rather than pairing with
whatever timestamp is nearest.

Translations are shown in the order the person gives them, kept in a nullable
`position` on the row. Null means "not arranged" and sorts after every number,
then by language -- which is the only order there was before the column, so
nothing stored earlier changes place, and a translation that turns up later (a
linked `song.fr.md`) lands after the arranged ones instead of among them. The
editor holds a draft per language, and one Save writes every changed draft and
the order in a single transaction (`LyricsRepository.saveAll`): half a save --
the English written, the Japanese not -- is worse than either.

A document can be pasted or linked. When it is linked the file is the source of
truth and the stored text is a cache, re-read when the file is newer; saving in
the editor takes ownership back and unlinks. A document cannot be both, because
one of the two would silently win on the next refresh.

**The highlight animates opacity, not text style.** Animating between two font
sizes re-lays out the paragraph on every frame of the transition and moves every
semantics rectangle with it -- measured at three times the accessibility-bridge
errors (17 against a baseline of 5), on the same bridge where a zero-area node
once crashed the app outright. Opacity animates a render object and leaves
layout alone.

## Testing strategy

- `domain/` is covered by plain `dart test` — separator tokenizing and artist
  resolution are pure functions over strings, and that is where the interesting
  bugs live.
- The database layer is tested against an in-memory SQLite instance.
- `tool/diagnostics.dart` is a runnable integration probe for the native stack.

Test fixtures live in the music library under `_marmelade_fixtures/` and are
generated with ffmpeg. They cover MP3/FLAC/WAV, 16/24-bit, 44.1/48/96 kHz,
untagged files, duplicate content at two paths, and a deliberately hostile set
of artist strings: `Camellia x Nanahira`, `AC/DC`, `Simon & Garfunkel`,
`Earth, Wind & Fire`, `PinocchioP, Hatsune Miku feat. Kasane Teto`,
`初音ミク、重音テト`, `REOL ✕ Giga`, `t+pazolite | Nanahira`.

The last group is the point: a correct implementation must split the first,
sixth, seventh, eighth and tenth while leaving `AC/DC`,
`Simon & Garfunkel` and `Earth, Wind & Fire` intact.

## Updates

GitHub Actions builds a Windows release on tag. Binaries are published as
**GitHub Release** assets; the `gh-pages` branch hosts a small `latest.json`
manifest plus a landing page. The app polls the manifest, compares against its
own version, and offers the download.

Release binaries do not live on `gh-pages` itself: every build committed to a
branch stays in git history forever and would bloat the clone without limit.

## Debugging on Windows

### Isolates stuck "paused on entry"

A debug session that opens with both `main` and `Drift isolate worker for
…marmelade.db` showing *paused on entry*, needing a manual resume each, is not
the app. Flutter starts the main isolate paused so the debugger can install
breakpoints, and the extension resumes it; the drift worker
(`NativeDatabase.createInBackground`, [`lib/data/db/database.dart`]) is a second
isolate that gets the same treatment.

My first theory here — more than one VM service client holding the resume —
was checked and **ruled out**: no second client was attached (checked the Call
Stack panel, DevTools, and stray `dart`/`flutter_tester` processes) and the
pause still happened. That explanation was wrong; this note previously stated
it as fact, which it should not have.

The working theory now: the drift worker isolate spawns roughly 600ms after
`main()` starts (`AppServices.start`, [`lib/app/providers.dart`]), which is
squarely in the window where VS Code's debug adapter may still be attaching to
the *first* isolate. A second isolate starting mid-attach is a known shape of
Dart-Code/DAP bug where the adapter's isolate bookkeeping gets confused for
both isolates at once, matching what is seen here — not a slow resume, but one
that never arrives without a manual click, on *both* isolates, though only the
second one is new. `AppServices.start` now waits 1.2s before opening the
database, **only in debug builds**, to put more space between the two isolates
starting. **This is unverified** — there is no way to drive an actual VS Code
DAP session from here to confirm it. If the pause still happens with this in
place, the isolate-spawn-timing theory is wrong and the cause is upstream in
the SDK tooling (worth checking on a Flutter beta channel this fresh: `flutter
--version` reads 3.45.0-0.1.pre / Dart 3.13.0-103.1.beta at the time of
writing), not something app code can reach.

`.vscode/launch.json` holds an explicit configuration so F5 is not guessing one.

### Accessibility bridge errors

`accessibility_bridge.cc … Failed to update ui::AXTree` on stderr means the
Windows bridge rejected a semantics update. The line itself is only noise, but a
rejected update can leave the bridge's copy of the tree out of step for the rest
of the process, and a later update that touches the stale part kills it -- see
"The crash itself" below.

**Four app-code causes have been found and fixed**, all the same shape —
something that **adds, removes or re-creates a semantics node every frame**:

- an interactive widget parked at zero size (`SizedBox(width: 0)`),
- a `Transform` (e.g. `AnimatedScale`) wrapped around a subtree that contains an
  interactive node, which moves that node's geometry every frame,
- a button flipped between `onPressed: null` and a callback on hover, which
  rewrites the node rather than updating it,
- (see below) not app-fixable, but confirmed to correlate with the same fault
  shape rather than something else.

**A methodology correction, since it changes what the numbers below mean:**
the first pass at measuring this drove input with `SendKeys(' ')` aimed at
screen coordinates, with no real mouse click — which turned out to not
reliably focus or open anything at all. A real click needs an actual
`mouse_event` button-down/up, not just moving the cursor there. Redone with
real clicks: typing 25 real keystrokes into a plain `TextField` now measures
**~1 error total**, not "one per two keystrokes" as previously written here —
that earlier number was very likely stray hover/startup noise picked up while
the fake "click" did nothing. Typing itself looks clean. Take any AXTree
number in this file from before this correction with that in mind.

**Confirmed, with real clicks, and not fixable here:**

- **scrolling** — roughly one error per scroll tick, present with all hover
  handling removed entirely, so it is the `Scrollable`'s own semantics update;
- **app startup** — exactly **2** errors on a totally cold launch with zero
  interaction, same two node ids every time (106, 97). `MARMELADE_NO_SEMANTICS`
  removes one of the two, not both — the remaining one is likely above the
  app's own widget tree (root/window-level semantics setup), out of reach from
  application code. This is what "switching to any view, even empty search"
  actually was: the view that happens to be on screen when this fires reads as
  the cause, but a controlled test (open search once, switch to albums,
  re-open search) shows the count fixed at startup and never climbing on any
  later switch, including a second visit to the same section.
- **opening any overlay menu** (a `PopupMenuButton`, the existing right-click
  context menu) can produce a distinct, repeating shape: "Nodes left pending by
  the update: 134 135 ... 142", the same nine ids, over and over for as long as
  the menu stays open. Confirmed on the pre-existing track right-click menu,
  untouched this session, at the same ids as a brand-new `PopupMenuButton` --
  so this is the dropdown-open fault's cousin, not a new one.
- **opening a `DropdownButtonFormField` menu** — real, but noisy and **does
  not scale with the number of items**: a single open of a 4-item dropdown
  (Groups) measured 3, 8 and 3 errors across separate runs; a single open of
  the 15-item Link Kind dropdown measured 2 and 3. If anything the shorter
  list was noisier. "One error per item in the list" was a reasonable guess
  from watching it happen, but the measured counts don't support it — whatever
  is happening looks like the same kind of noise as the scroll and startup
  cases, not a per-item cost.

Given a scroll tick, a stock dropdown nobody wrote custom code for, and app
startup itself all throw at a broadly similar, noisy, non-scaling rate, this
still reads as a fault in the engine's Windows accessibility bridge on this SDK
build rather than a pattern in this app's widgets. There is no known app-side
fix, and after two rounds of measurement this has reached diminishing returns
for the time it costs to keep chasing — `MARMELADE_NO_SEMANTICS=1` strips
semantics entirely (`lib/main.dart`) for a clean log while debugging something
else, which is the practical answer for now. If it becomes worth another look,
the next step is upstream: the Flutter engine issue tracker for this SDK
version, or the same repro on the stable channel instead of beta.

To measure, run the built exe with stderr redirected, drive **real** mouse
input (`mouse_event` down *and* up, not just moving the cursor) or keyboard
input over the window from PowerShell, and `grep -ci axtree`. Confirm the
click actually landed (a focused field shows its focus outline in a
screenshot) before trusting a count from it. Neither can be produced by the
screenshot hook, and none of this reproduces in a widget test.

### The crash itself, and how to read it

The silent death is a real engine bug, not something this app throws: Flutter
[#175041](https://github.com/flutter/flutter/issues/175041), still open.

**Confirmed from the minidumps of two crashes** (11 Nov on beta 3.45, 23 Nov on
beta 3.50 -- so moving SDKs did not change it). Both are an access violation
reading address `0x48`, from the same faulting instruction: a node's id loaded
through its null parent. In the 23 Nov dump, which could be symbolised, that is
`child->parent()->id()` at `accessibility_bridge.cc:229`, in
`AccessibilityBridge::CreateRemoveReparentedNodesUpdate`, called from
`CommitUpdates` while the framework flushes a semantics update. Release builds
compile out the `assert(child->parent())` just above it. That update held 31
nodes and came right after a click on a back button; the Dart log was clean, with
no error and no `session end`.

**How the bridge gets there**, from the upstream thread: one update moves nodes
under a newly inserted ancestor, the bridge's first removal step is rejected (the
`Failed to update ui::AXTree` line), and `CommitUpdates` returns without clearing
its pending list. The bridge's tree is then stale for the rest of the process, and
a later update walks into it. The fix PR
([#190903](https://github.com/flutter/flutter/pull/190903)) only guards the null
at line 229 and was still open on 23 Nov; the thread names other crash sites in
the same function (lines 249 and 317) that it would not cover.

**What switches the bridge on.** Nothing in this app does. The Windows embedder
builds it only when something sends the window a UI Automation or MSAA query.
Measured on the development machine with a bare Flutter app: left alone,
foregrounded, with a text field clicked and typed into, accessibility stayed
off; the moment a UI Automation client enumerated the window's tree it switched
on (merely attaching to the window did not). So a session has the bridge exactly
when some tool enumerated the window -- a screen reader, but also a capture tool
or anything else that reads other programs' windows. `AccessibilityWatch` writes
that moment to the log (`[a11y] accessibility switched on by the platform`); a
silent exit with no such line is not this bug.

**Why not gate it on "a screen reader is running".** The embedder's own source
says the system flag for that is not set by every screen reader, Narrator
included, which is why it listens for the queries instead. Gating on the flag
would risk locking out the people semantics are on for.

**What is available today.** `MARMELADE_NO_SEMANTICS=1` (above), which wraps
`home` only: a dialog, menu or tooltip lives in the Navigator's overlay, outside
it, and still reaches the bridge.

**Reading a dump.** On a machine set up for it Windows leaves one in
`%LOCALAPPDATA%\CrashDumps` (the pid in the file name is `pid=` on the first line
of the session log); otherwise the Application event log (id 1000) still gives
the faulting offset. Symbols ship with the SDK -- the *release* engine's, which is
what the release exe runs, not the `windows-x64` debug one:

    cdb -z <dump> -i <repo>\build\windows\x64\runner\Release -y <sdk>\bin\cache\artifacts\engine\windows-x64-release -c ".lines -e; .reload /f flutter_windows.dll; .ecxr; kn 40; q"

`cdb` is in the Windows SDK's `Debuggers\x64`. Do not use `.sympath` inside `-c`:
its argument swallows the `;`s after it. The engine source for a frame is at the
commit in `bin\cache\engine.stamp`. A minidump has no heap, so which widget a
node id belongs to cannot be recovered from it.
