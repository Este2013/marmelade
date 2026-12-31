import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

/// Whether the app runs in a window of its own that it can move, resize and
/// close. False on a phone or tablet, where the system owns all of that.
bool get isDesktop =>
    !(debugTouch ?? false) &&
    (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// Whether the app is used with fingers: nothing hovers, and nothing has a
/// right button.
bool get isTouch => !isDesktop;

/// Has a test behave as on a phone. Tests run on a computer, which is never
/// one.
@visibleForTesting
bool? debugTouch;

const _storageChannel = MethodChannel('marmelade/storage');

/// Asks for whatever the platform wants before the app may read music files.
///
/// Only Android has such a permission. Its folder picker hands back a path,
/// but picking a folder does not by itself let `dart:io` read what is in it.
/// True when the files can be read.
Future<bool> ensureMusicAccess() async {
  if (!Platform.isAndroid) return true;
  return await _storageChannel.invokeMethod<bool>('requestAudioAccess') ??
      false;
}

/// Whether the music files can be read, without asking for anything.
///
/// Adding a folder asks, but what was allowed then can be gone later: the
/// person can take it back in the system settings, and Android itself takes it
/// away when an update changes how the app says it uses storage, as 0.5.6 did.
Future<bool> hasMusicAccess() async =>
    !Platform.isAndroid ||
    (await _storageChannel.invokeMethod<bool>('hasAudioAccess') ?? false);

/// Opens this app's page in the system settings, the only place left to allow
/// something once Android has stopped asking. Android only.
Future<void> openAppSettings() =>
    _storageChannel.invokeMethod<void>('openAppSettings');

/// Keeps the screen from switching off, which would pause what is under way.
Future<void> keepScreenOn(bool on) async {
  if (Platform.isAndroid) {
    await _storageChannel.invokeMethod<void>('keepScreenOn', on);
  }
}

/// Lets the app hear what is sent to every device on the network, which Android
/// otherwise keeps from it to save power. Only while looking for one.
Future<void> hearNearbyDevices(bool on) async {
  if (Platform.isAndroid) {
    await _storageChannel.invokeMethod<void>('hearNearbyDevices', on);
  }
}

/// Has Android list a new music file, so other apps see it without waiting for
/// the system to look.
Future<void> announceMusicFile(String path) async {
  if (Platform.isAndroid) {
    await _storageChannel.invokeMethod<void>('announceFile', path);
  }
}

/// Deletes music files. A file the app did not put there itself takes the
/// person's yes on Android, which the system asks for. What is still there
/// afterwards was not allowed.
Future<void> deleteMusicFiles(List<String> paths) async {
  final refused = <String>[];
  for (final path in paths) {
    try {
      await File(path).delete();
    } on FileSystemException {
      refused.add(path);
    }
  }
  if (!Platform.isAndroid) return;
  // The system takes at most two thousand in one question.
  for (var i = 0; i < refused.length; i += 1000) {
    final some = refused.skip(i).take(1000).toList();
    if (await _storageChannel.invokeMethod<bool>('deleteFiles', some) != true) return;
  }
}

/// Asks for a folder, and returns its path. Null when nothing was picked.
///
/// On Android this is the app's own code rather than file_selector, which
/// throws for any folder on a memory card. Throws a [PlatformException] for a
/// folder that has no path there, such as one in a cloud drive.
Future<String?> pickFolder({String? confirmButtonText}) => Platform.isAndroid
    ? _storageChannel.invokeMethod<String>('pickFolder')
    : getDirectoryPath(confirmButtonText: confirmButtonText);

const _sharingChannel = MethodChannel('marmelade/sharing');

/// Offers [file] to the other apps on the phone. Android only: another app
/// cannot open the folder it is in, which is private to this one.
Future<void> shareFile(File file) =>
    _sharingChannel.invokeMethod<void>('shareFile', {'path': file.path});

/// Offers [text] to the other apps on the phone. Android only.
Future<void> shareText(String text, {String? subject}) => _sharingChannel
    .invokeMethod<void>('shareText', {'text': text, 'subject': subject});

/// The system the app runs on, and on a phone which phone, for a bug report.
Future<String> describeDevice() async {
  if (Platform.isAndroid) {
    try {
      final device = await _sharingChannel.invokeMethod<String>('describeDevice');
      if (device != null) return device;
    } on PlatformException {
      // The plain version below will do.
    }
  }
  return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
}
