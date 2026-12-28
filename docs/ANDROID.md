# Android

An experiment: the same app, built for Android. It is laid out for tablets.
On a phone it runs, but the player bar overflows and nothing has been
redesigned for a narrow screen yet.

## Tools

- JDK 21
- Android SDK: platforms 35 and 36, build-tools 36.0.0, NDK 28.2.13676358,
  CMake 3.22.1, platform-tools, emulator, and an x86_64 system image

Android Studio is not needed. Point `JAVA_HOME` at the JDK and `ANDROID_HOME`
at the SDK.

## Running

    emulator -avd marmelade_tablet
    flutter pub get --enforce-lockfile
    flutter run --no-pub -d emulator-5554

Resolve strictly from the lockfile, as above: a plain build has been seen to
upgrade most of `pubspec.lock` on the way. `android/gradle.properties` caps
Gradle at 3 GB so that a build and the emulator fit in 16 GB of memory.

## What differs from Windows

- No window controls or drag area, and the system back button walks back
  through the shade, the open page and the section.
- Adding a folder asks for the "music and audio" permission. That covers audio
  files only, so lyrics and pictures lying beside them are not readable.
- Settings > Connections and "Open in Explorer" are hidden.
- Playback has no media notification and no lock-screen controls.
