# Releasing marmelade

Everything that happens between "the code is good" and "someone else is running
it". Read the [Setup](#one-time-setup) section once; after that, [Cutting a
release](#cutting-a-release) is the whole job.

## The short version

```bash
# 1. Write down what changed, in lib/core/changelog/changelog.dart.
#    Set the version's `date:` to today.
# 2. Set the same version in pubspec.yaml (keep or bump the +build number).
# 3. Commit both.
git commit -am "chore: release 0.2.0"

# 4. Tag and push. The tag is what triggers everything.
git tag v0.2.0
git push origin main
git push origin v0.2.0
```

CI then builds Windows and Android, publishes a GitHub Release with the Windows
installer and zip, the Android app and the MCP adapter attached and the changelog as its notes, and republishes the changelog site.
Installed copies find it within a day. Nothing else is needed.

## One-time setup

These cannot be done from a workflow:

1. **Enable Pages.** Repository → Settings → Pages → *Build and deployment* →
   Source: **GitHub Actions**. Without this the `Changelog site` workflow fails
   at the deploy step, and the app's changelog fetch gets a 404 (which it
   handles quietly — it falls back to the changelog compiled into the build).
2. **Make the Android signing key.** Without it the release workflow fails
   and publishes nothing. Android only installs an update signed with
   the same key as the installed app, so there is one key, for good: lose it
   and everybody has to uninstall Marmelade, and their library with it, to get
   the next version.

   ```powershell
   keytool -genkeypair -v -keystore marmelade-release.jks -storetype PKCS12 -alias marmelade -keyalg RSA -keysize 4096 -validity 20000
   ```

   Keep that file and its password somewhere safe and backed up, outside the
   repository. Then, under Settings → Secrets and variables → Actions, add:

   | Secret | Value |
   | --- | --- |
   | `ANDROID_KEYSTORE_BASE64` | the file, as text: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("marmelade-release.jks"))` |
   | `ANDROID_KEYSTORE_PASSWORD` | its password |

   To sign on your own computer, write `android/key.properties` (ignored by
   git) with `storeFile`, `storePassword`, `keyAlias=marmelade` and
   `keyPassword`.

Everything else uses the automatic `GITHUB_TOKEN`.

Once Pages is on, the published files are:

| URL | What it is |
| --- | --- |
| `https://este2013.github.io/marmelade/changelog.json` | What the app reads |
| `https://este2013.github.io/marmelade/` | The same thing, for people |

## Where a change gets written down

**`lib/core/changelog/changelog.dart`, and nowhere else.** It is a Dart file
rather than a markdown one on purpose:

- The compiler checks it, so a broken entry fails the build rather than the
  website.
- It is **compiled into the app**, so the running build can answer "what changed
  in the version I am running" instantly, offline, with no fetch. That is the
  question asked most often.
- `tool/changelog_json.dart` imports it and prints JSON, so the website, the
  release notes and the in-app dialog are all generated from the one file and
  cannot disagree. No regex parsing of source code anywhere.

An entry looks like this:

```dart
ReleaseNotes(
  version: '0.2.0',
  date: '2026-09-14',           // null while the version is still open
  headline: 'One sentence, if there is one worth saying.',
  changes: [
    Change.added('What is new, as a sentence, from the reader’s side.'),
    Change.fixed('What stopped being broken.'),
    Change.changed('What behaves differently now.'),
    Change.removed('What is gone.'),
  ],
),
```

Leave `date` null while you accumulate entries between releases; the app shows
such a version as *not released yet*, and the release workflow **refuses to
build a tag whose entry has no date**. That check is the point: it catches
"tagged before writing the notes" at the one moment it is cheap to fix.

## Cutting a release

1. **Changelog.** Add or finish the entry, set `date` to the release date.
2. **Version.** Set `version:` in `pubspec.yaml` to the same version. The build
   number after `+` is yours to use as you like; it never affects ordering.
   Android needs one that always grows, and the workflow works that out from
   the version.
3. **Check locally** if you want to be sure before pushing a tag:
   ```bash
   dart run tool/changelog_json.dart --check 0.2.0
   flutter analyze && flutter test
   ```
4. **Commit, tag, push** as in the short version. Push the branch *and* the tag;
   pushing only the tag builds a release whose commit is not on `main`.

The tag and `pubspec.yaml` must agree. The workflow fails loudly if they do not,
because a build that reports the wrong version can never see itself as out of
date, and nothing inside the app can detect that.

## Cutting a beta

Exactly the same, with a pre-release suffix on both the version and the tag:

```dart
ReleaseNotes(version: '0.2.0-beta.1', date: '2026-09-10', changes: [...]),
```

```yaml
version: 0.2.0-beta.1+7
```

```bash
git tag v0.2.0-beta.1 && git push origin v0.2.0-beta.1
```

What that changes:

- The GitHub Release is marked **pre-release**, because the version contains a
  `-`.
- The in-app check **ignores it** unless *Settings → About → Include
  pre-releases* is on. Someone on the stable channel is never offered a beta,
  and someone who opted in does not have to watch for them by hand.
- Ordering follows semver: `0.2.0-beta.1` < `0.2.0-beta.2` < `0.2.0`. So a beta
  tester is offered the final release when it lands, and is never offered the
  beta they are already running.

A Windows build with a pre-release version compiles and carries the full string
in the exe's version fields — verified, not assumed.

Betas are ordinary releases in every other way: same zip, same changelog entry,
same site. Nothing needs cleaning up afterwards; when `0.2.0` ships, the beta
entries stay in the history where they belong.

## What each workflow does

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `ci.yml` | push to `main`, any PR | analyze, test, debug build |
| `release.yml` | pushed tag `v*` | version/changelog checks, test, Windows and Android release builds, install and uninstall the Windows one, publish the Release |
| `installer.yml` | a PR that touches `windows/` or the updater | installs a release build, has it update itself, uninstalls it |
| `pages.yml` | changelog changes, published release | generate `changelog.json` + `index.html`, deploy to Pages |

`release.yml` re-runs the tests rather than trusting `ci.yml`: a tag can point at
a commit CI never saw, and a broken release is worse than a late one. When every
test has just passed on that very commit, `[tests passed]` in its message leaves
them out.

## How the app uses all this

Three separate questions, answered from three places, because they need
different things:

| Question | Source | Needs network? |
| --- | --- | --- |
| What changed in the version I am running? | the changelog compiled into the build | no |
| Is there a newer version? | GitHub Releases API | yes |
| What would that newer version bring? | `changelog.json` on Pages | yes |

- **On the first launch after an update**, the app shows *What is new in X* once,
  from its own compiled-in changelog. It is marked as seen immediately, so a
  failure downstream cannot make it reappear every launch. A fresh install shows
  nothing — there is no previous version whose changes would be news.
- **The published changelog is fetched once per launch** and cached in the
  settings table. A failed fetch leaves the cache alone, so a launch with no
  network still knows about everything the last successful fetch saw.
- **Settings → About** has *Check for updates*, *Release notes* (the running
  version, with **All versions** for the full history), and the pre-release
  switch. When an update is found, the banner lists what it brings from the
  published changelog, falling back to GitHub's generated notes when the site
  has nothing.
- **It looks by itself once a day, and as it starts**, unless that is switched off, and says when
  there is something. Nothing is downloaded until the person asks for it. See
  [How an update is installed](#how-an-update-is-installed).

## How an update is installed

The file for the platform is found by the end of its name, so
`-windows-x64.zip` and `-android.apk` have to stay. Its size and SHA-256 are
compared with what GitHub says about it, and a file that differs is deleted.

`marmelade_mcp-<version>-windows-x64.exe` is the MCP adapter that is also in the
zip. Settings → Connections downloads it, by exactly that name and from the running
version's own release, when the one beside the app is missing or does not fit.

**Windows** (`windows_update_installer.dart`, `windows_update_script.dart`):

1. Checks that this copy can be replaced: not a build from the source folder, a
   folder that can be written to, one copy open, enough space. Otherwise it says
   why, and offers the release page.
2. Unpacks the download beside the library, and starts it with `--self-test`.
3. Copies the library to `backups\before-<version>.db`. The last two are kept.
4. Starts a PowerShell script and closes. The script puts the new files in place
   by renaming, touching only names that are in the new version, and starts it.
5. A new version that ends before it has shown its first screen is undone: the
   old files go back, and so does the library, since the new version may have
   changed its format. The next start says what happened.

What happened is in `updates\update.log`, next to the library. Files that a new
version no longer has are left behind.

A copy that came from the installer updates itself the same way, from the zip.
The script then also changes the version Windows shows under installed apps.

**Android**: the APK goes to the system installer, which asks, checks the key and
keeps the app's data. The first time, Android also wants the person to allow
Marmelade to install apps.

The Windows build is not signed, so what an update is trusted on is that it came
from this repository's releases, over HTTPS. Whoever can publish a release here
can update every installed copy.

To try all of it without publishing, build two versions with
`--build-name` and `--dart-define=MARMELADE_UPDATE_API=http://localhost:8099`,
serve a releases list there, and start the older one with `MARMELADE_DATA` set to
an empty folder, so your own library stays out of it. `MARMELADE_UPDATE=1` presses
the buttons.

## The Windows installer

`marmelade-<version>-windows-setup.exe` is made from the same files as the zip,
by Inno Setup, from `windows/installer/marmelade.iss`. The zip stays: the app
updates itself from it, and it is there for people who would rather unpack.

- **Where it goes:** `%LOCALAPPDATA%\Programs\Marmelade`, for one person, with no
  administrator prompt. The app has to be able to replace its own files, so the
  installer refuses Program Files.
- **The library** stays in `%APPDATA%\dev.este2013\marmelade`, where every copy of
  the app finds it. Uninstalling asks before deleting it, and a silent uninstall
  keeps it.
- **An unpacked copy** is found when it is running, or when it has updated itself
  before (`update.log` names its folder). The installer then offers to remove it,
  taking away only names that are Marmelade's. `marmelade_mcp.exe` stays behind if
  the control API was ever switched on, because AI apps may be pointed at it.
  Connecting them again in Settings → Connections moves them to the new one.
- **An older version over a newer one** gets a warning first, since it may not be
  able to read the library.
- Everything waits for Marmelade to be closed. An adapter in use is moved aside.
- **The Visual C++ runtime** the app needs is beside it, in the zip as well
  (`windows/CMakeLists.txt`).

Silent: `/VERYSILENT /SUPPRESSMSGBOXES`, with `/REMOVEOLDCOPY=1` to remove an
unpacked copy too.

To make one yourself, after `flutter build windows --release`:

```powershell
windows/installer/build.ps1 -Version 1.2.3
```

`windows/installer/test.ps1` is what the workflows check it with. It uses the
real folders, so it only runs on GitHub's computers.

## Trying it without publishing anything

```bash
# The JSON and the page the workflow would publish
dart run tool/changelog_json.dart site/changelog.json
dart run tool/changelog_html.dart site/changelog.json site/index.html

# The markdown a release would carry
dart run tool/changelog_notes.dart 0.1.0

# The gate the release workflow runs
dart run tool/changelog_json.dart --check 0.1.0
```

The in-app dialog can be opened without bumping the version:

```bash
MARMELADE_CHANGELOG=1 build/windows/x64/runner/Debug/marmelade.exe
```

## Not done yet

- **The Android half of the release workflow has never run.** Expect to fix
  something the first time.
- **The Windows build is not signed**, and neither is the installer. Windows warns
  about an unknown publisher when one that came from a browser is opened: *More
  info*, then *Run anyway*.
