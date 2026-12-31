# marmelade

A music player for Windows, for people who be jamming to the tunes. 🍊

Built with Flutter. Local-only: no streaming services, no accounts, no telemetry.
Your files and your database stay on your machine.

## What it is

marmelade indexes folders of music you already own and gives them a library that
actually understands credits. Its main opinion is that **"Name1 x Name2" is two
artists, not one** — so searching `Name1` finds every track they touched, whether
they were credited alone, in a group, behind a separator, or under a Japanese
name you can't type.

- **Formats**: MP3, FLAC, WAV, M4A (AAC, and Apple Lossless where the system can)
- **Library**: watched folders, incremental indexing, resilient to files being
  moved, renamed, or retagged behind the app's back
- **Credits model**: artists and groups (with members), per-track roles
  (main / featured / composer / lyricist / remixer / …), and the raw
  "credited as" string preserved alongside the canonical artist
- **Franchises and characters**: an anime, a game or a series is a *copyright*,
  with a page and a picture of its own. An artist can be defined as a fictional
  *character*, played by one or more real artists, so "Madoka Kaname" and the
  voice actor behind her are linked instead of being two unrelated names. A
  franchise gathers its characters, albums and songs; a voice actor's page lists
  the roles they play and the songs and releases of those roles with their own,
  while a character's page is its own songs and releases only; and a song
  belongs to a franchise through its own filing, its album's, or a character
  credited on it. A franchise can be pinned to the
  home page like an album or an artist
- **Aliases**: any artist, album, or track can carry extra searchable names —
  romanizations, native scripts, abbreviations, common misspellings. Choosing
  *Romanisation* for a title in kana fills the reading in for you; kanji are
  left for you to type
- **Tags**: free-form tags grouped into categories. Genres and language from
  file metadata become tag categories automatically
- **Playlists**: hand-built, or *smart* — defined by search terms so they
  re-evaluate as the library changes. Playlists nest
- **Art**: prominent everywhere. A track falls back to its album's art, then its
  artist's, and the now-playing view uses a heavily blurred copy of the art to
  set the colour ambiance
- **Player**: queue, shuffle, per-track and global gain, 10-band parametric EQ,
  playback speed, synced lyrics, a spectrum visualizer, mini-player and
  fullscreen modes
- **Appearance**: light, dark, or whatever Windows is doing, with the accent
  taken from the Windows accent colour or picked from a set of colours that
  build a readable palette in both
- **Lyrics**: markdown, with a timestamp where a paragraph starts, so the words
  follow the music a verse at a time. Translations sit beside the original and
  can be read together. A file can be linked instead of pasted, and then the
  file stays the source of truth
- **Search**: one field over artists, songs, albums, tags, copyrights and
  playlists at once. Prefixes match as you type, diacritics fold (`Bjork` finds `Björk`),
  substrings and Japanese work, and a song is found under every artist credited
  on it
- **Stream Deck**: a local control socket, ready for an Elgato Stream Deck
  plugin (the plugin itself is out of scope for now) and handy for debugging

## Installing

From [the releases](https://github.com/Este2013/marmelade/releases), take:

- **Windows**: `marmelade-…-windows-setup.exe`. It needs no administrator. Windows
  may say it does not know the publisher: *More info*, then *Run anyway*. The
  `…-windows-x64.zip` is the same app, to unpack where you like.
- **Android**: `marmelade-…-android.apk`.

Either way the app offers its own updates from then on.

## Releases

Write the changes in `lib/core/changelog/changelog.dart`, match the version in
`pubspec.yaml`, then tag:

```bash
git tag v0.2.0 && git push origin v0.2.0
```

CI builds Windows, publishes the release with the changelog as its notes, and
republishes [the changelog site](https://este2013.github.io/marmelade/). That
one Dart file is the only place a change is written down: the website, the
release notes and the app's own "what's new" dialog are all generated from it.

The full process, including betas and what the app does with all of it, is in
[docs/RELEASING.md](docs/RELEASING.md).

## Status

Early construction. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the
design and [docs/DATABASE.md](docs/DATABASE.md) for the schema.

## Building

Requires the Flutter SDK (beta channel or newer) and the Visual Studio
"Desktop development with C++" workload.

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter run -d windows
```

### Toolchain diagnostics

If audio or the database misbehave, run the standalone probe. It checks sqlite3
(native assets, FTS5, WAL), SoLoud device enumeration, decode coverage across
your fixtures, the FFT taps, and the DSP chain — without any app code involved:

```bash
flutter run -d windows -t tool/diagnostics.dart
```

## Licence

Not yet chosen.
