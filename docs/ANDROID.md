# Android

An experiment: the same app, built for Android. Phones come first; a tablet, or
a phone held sideways, gets the same layout as Windows.

## Tools

- JDK 21
- Android SDK: platforms 35 and 36, build-tools 36.0.0, NDK 28.2.13676358,
  CMake 3.22.1, platform-tools, emulator, and an x86_64 system image

Android Studio is not needed. Point `JAVA_HOME` at the JDK and `ANDROID_HOME`
at the SDK.

## Running

    emulator -avd marmelade_phone
    flutter pub get --enforce-lockfile
    flutter run --no-pub -d emulator-5554

Resolve strictly from the lockfile, as above: a plain build has been seen to
upgrade most of `pubspec.lock` on the way. `android/gradle.properties` caps
Gradle at 3 GB so that a build and the emulator fit in 16 GB of memory.

## Updating

The app updates itself from the APK in a GitHub release; see
[RELEASING.md](RELEASING.md). A build made here is signed with this computer's
debug key, and Android will not put a published version over it: uninstall it
first, which takes its library along.

## The phone layout

Two questions decide what is drawn, and they are kept apart:

- `isCompact(context)` (`lib/app/screen_size.dart`): the window is narrower than
  600. Sections move to a scrolling row of tabs along the bottom, toolbars shrink
  to icons, page headers stack, and menus open as sheets. A Windows window this
  narrow gets the same, from 720 down to 400 by 400, with a mouse and the window's own
  buttons in the title bar.
- `isTouch` (`lib/core/os/platform_support.dart`): there is no pointer to hover
  or right-click with. Holding a finger opens an item's menu, and the buttons
  that appear on hover are always there, or left out where they would cover a
  picture.

Swiping sideways on a page goes to the next section or the previous one, except
in an editor. Anything on the page that scrolls sideways itself takes the swipe
first. Settings has pages of its own, and hands the swipe on at the last of them.

The tests under "on a phone" in `test/ui/app_render_test.dart` open the sections
at two phone sizes. Set `MARMELADE_UI_SHOTS` to a folder to get
pictures of them.

## What differs from Windows

- No window controls or drag area, and the system back button walks back
  through the shade, the open page and the section.
- Adding a folder asks for the "music and audio" permission. That covers audio
  files only, so lyrics and pictures lying beside them are not readable.
- Settings > Connections and "Open in Explorer" are hidden.
- What is playing is in the notifications and on the lock screen, and headset
  buttons work. `MediaControls.kt` holds Android's own media session and decides
  when to give way: a call pauses the music and gives it back, another player or
  unplugged headphones only pause it. It does nothing to the player itself, but
  asks `lib/services/audio/media_session.dart`, which also tells it what to show.
- `PlaybackService` is what lets the music go on with the app out of sight. Ten
  minutes into a pause it stops, and leaves its notification behind.
- Songs received from a nearby device go to a music folder of the library, or to
  `Music/Marmelade` when it has none that can be written to. Android only lets an app create real audio files there, so a
  song is put together in the app's own storage and moved over once complete.
- While the "Nearby devices" page is open the screen stays on, and a multicast
  lock lets the phone hear another one looking for it.
