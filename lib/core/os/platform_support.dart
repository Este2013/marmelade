import 'dart:io';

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
