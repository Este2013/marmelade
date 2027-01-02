import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

/// Keeps two running copies of the app from opening one library.
///
/// The one that has a library open holds a lock on a file next to it. The
/// system lets go of that lock when the process ends, however it ends, so a
/// crash leaves nothing behind that would keep the app from starting. And it is
/// the library that is locked, not the app: a copy with a library of its own,
/// through `MARMELADE_DATA`, starts as always.
abstract final class OneAtATime {
  static const fileName = 'marmelade.lock';

  /// How long a start waits for a copy that is closing, or is starting itself.
  ///
  /// Longer than any close takes, because every step of it is bounded.
  static const _patience = Duration(seconds: 60);

  /// Where the lock is, far past the process id, which others have to read.
  /// Windows does not let them read what is locked.
  static const _lockAt = 1 << 20;

  /// Kept for as long as the app runs: closing the file ends the lock, and so
  /// would losing the last reference to it.
  ///
  /// Nothing reads it, and a release build leaves out what nothing reads: the
  /// lock then ended by itself a moment later. The pragma is what keeps it.
  @pragma('vm:entry-point')
  // ignore: unused_field
  static RandomAccessFile? _held;

  /// Claims the library in [data]. False when it is open already, and its
  /// window was brought up instead; this start is then to end.
  ///
  /// A copy without a window is closing, or not there yet. That is waited for,
  /// so opening the app again right after closing it works.
  static Future<bool> claim(
    Directory data, {
    bool Function(int pid) bringUp = _bringUpWindow,
    Duration patience = _patience,
    Duration pause = const Duration(milliseconds: 150),
    void Function(String note)? note,
  }) async {
    final file = File(p.join(data.path, fileName));
    final waited = Stopwatch()..start();
    while (true) {
      try {
        if (await _lock(file)) {
          if (waited.elapsed > pause) {
            note?.call('waited ${waited.elapsedMilliseconds}ms for another copy to close');
          }
          return true;
        }
      } on FileSystemException catch (error) {
        // Not every kind of drive can lock. Starting matters more.
        note?.call('could not tell whether the library is open already: $error');
        return true;
      }
      final other = await _holder(file);
      // A hot restart runs the app again in a process that has the lock.
      if (other == pid) return true;
      if (other != null && bringUp(other)) return false;
      if (waited.elapsed >= patience) {
        // As before there was a lock. Refusing would leave the person with an
        // app that does not open, and no window to close.
        note?.call('another copy (process $other) did not close, starting anyway');
        return true;
      }
      await Future<void>.delayed(pause);
    }
  }

  static Future<bool> _lock(File file) async {
    await file.parent.create(recursive: true);
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive, _lockAt, _lockAt + 1);
    } on FileSystemException catch (error) {
      await handle.close();
      if (_isTaken(error)) return false;
      rethrow;
    }
    await handle.truncate(0);
    await handle.setPosition(0);
    await handle.writeString('$pid');
    await handle.flush();
    _held = handle;
    return true;
  }

  static bool _isTaken(FileSystemException error) {
    final code = error.osError?.errorCode;
    // ERROR_LOCK_VIOLATION, or EACCES and EAGAIN.
    return Platform.isWindows ? code == 33 : code == 13 || code == 11 || code == 35;
  }

  /// The process that has the library open, if it has said so yet.
  static Future<int?> _holder(File file) async {
    try {
      return int.tryParse(await file.readAsString());
    } on FileSystemException {
      return null;
    }
  }
}

/// Brings up the window of process [pid], from the taskbar too. False when it
/// shows none.
bool _bringUpWindow(int pid) => using((arena) {
      final windowClass = 'FLUTTER_RUNNER_WIN32_WINDOW'.toPcwstr(allocator: arena);
      final owner = arena<Uint32>();
      HWND? window;
      while (true) {
        final found = FindWindowEx(null, window, windowClass, null).value;
        if (found.address == 0) return false;
        window = found;
        GetWindowThreadProcessId(found, owner);
        // Hidden is how a window is from the moment it closes.
        if (owner.value != pid || !IsWindowVisible(found)) continue;
        // Not waited for: its app may be busy.
        if (IsIconic(found)) ShowWindowAsync(found, SW_RESTORE);
        SetForegroundWindow(found);
        return true;
      }
    });
