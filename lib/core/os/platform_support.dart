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
