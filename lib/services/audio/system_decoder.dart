import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';

/// Plays what the audio engine cannot read, by having the system turn it into
/// a WAV file first.
///
/// The engine knows MP3, FLAC and WAV. AAC, which is what an `.m4a` nearly
/// always holds, is a decoder Windows and Android both come with.
///
/// On Android the file is given while its end is still being written, at its full
/// length. It is for playing from, not for reading whole.
class SystemDecoder {
  SystemDecoder({
    Future<void> Function(String from, String to)? decode,
    Directory? directory,
  })  : _decode = decode ?? _decodeWithSystem,
        _directory =
            directory ?? Directory(p.join(Directory.systemTemp.path, 'marmelade_decoded'));

  static const _channel = MethodChannel('marmelade/decoder');

  /// How many songs are kept: the one playing and the one after it. Each is
  /// some forty megabytes.
  static const _kept = 2;

  final Future<void> Function(String from, String to) _decode;
  final Directory _directory;

  /// By the path of the music file, the latest asked for last.
  final _files = <String, Future<File>>{};
  var _count = 0;
  var _cleaned = false;

  static bool needs(String path) => p.extension(path).toLowerCase() == '.m4a';

  /// The WAV file of [path], made now unless it was made ahead.
  Future<File> decoded(String path) async {
    final ready = _files.remove(path);
    final file = ready ?? _make(path);
    _files[path] = file;
    try {
      final made = await file;
      // Android empties the cache folder when it runs short of space.
      if (await made.exists()) {
        _tidy();
        return made;
      }
    } catch (_) {
      if (identical(_files[path], file)) _files.remove(path);
      if (ready == null) rethrow;
    }
    final again = _files[path] = _make(path);
    try {
      return await again;
    } catch (_) {
      if (identical(_files[path], again)) _files.remove(path);
      rethrow;
    }
  }

  /// How much of [path] can be played so far, or null once all of it can.
  Future<Duration?> madeUntil(String path) async {
    if (!Platform.isAndroid) return null;
    final file = await _files[path];
    if (file == null) return null;
    final ms = await _channel.invokeMethod<int>('progress', {'to': file.path});
    return ms == null ? null : Duration(milliseconds: ms);
  }

  /// Whether playing at [position] should wait for more of the song.
  ///
  /// Starting again takes more than going on does, so that a slow phone waits
  /// once rather than every second.
  static bool shouldWait(
    Duration position, {
    required Duration? madeUntil,
    required bool waiting,
  }) =>
      madeUntil != null &&
      madeUntil - position < Duration(seconds: waiting ? 5 : 1);

  /// Makes the WAV file of [path] before it is needed, so that one song goes on
  /// into the next.
  Future<void> prepare(String path) async {
    if (!needs(path) || _files.containsKey(path)) return;
    final file = _make(path);
    _files[path] = file;
    try {
      await file;
    } catch (error) {
      if (identical(_files[path], file)) _files.remove(path);
      AppLog.instance.debug('could not decode ahead',
          tag: 'audio', fields: {'path': path, 'error': '$error'});
    }
  }

  Future<File> _make(String path) async {
    if (!_cleaned) {
      _cleaned = true;
      await _forgetEarlier();
    }
    await _directory.create(recursive: true);
    final target = File(p.join(_directory.path, '$pid-${_count++}.wav'));
    final started = DateTime.now();
    await _decode(path, target.path);
    AppLog.instance.debug('decoded by the system', tag: 'audio', fields: {
      'path': path,
      'ms': DateTime.now().difference(started).inMilliseconds,
    });
    return target;
  }

  /// Removes the files of all songs but [paths].
  ///
  /// For when another song comes next than the one made ready: the playing one
  /// is then the oldest, and would be the one to go.
  void keepOnly(Set<String> paths) {
    for (final path in [..._files.keys]) {
      if (!paths.contains(path)) _forget(path);
    }
  }

  /// Removes all but the latest files. The one playing is always among them.
  void _tidy() {
    while (_files.length > _kept) {
      _forget(_files.keys.first);
    }
  }

  void _forget(String path) {
    final file = _files.remove(path)!;
    // Not waited for: it can still be in the making. One that is open or was
    // never made is left to the next start of the app.
    unawaited(file.then((made) => made.delete()).then((_) {}, onError: (_) {}));
  }

  /// Removes what an earlier run of the app left behind.
  Future<void> _forgetEarlier() async {
    try {
      await for (final entity in _directory.list()) {
        if (entity is! File || p.basename(entity.path).startsWith('$pid-')) continue;
        try {
          await entity.delete();
        } on FileSystemException {
          // Another window of the app is playing it.
        }
      }
    } on FileSystemException {
      // There is no such folder yet.
    }
  }

  /// Android answers after the first seconds of sound; removing the file stops
  /// the rest.
  static Future<void> _decodeWithSystem(String from, String to) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('decode', {'from': from, 'to': to});
      return;
    }
    if (!Platform.isWindows) {
      throw UnsupportedError('m4a files cannot be played on this system');
    }
    final result = await Isolate.run(() => _decodeOnWindows(from, to));
    if (result != 0) {
      throw FileSystemException(
        'Windows could not decode this file '
        '(0x${result.toUnsigned(32).toRadixString(16)})',
        from,
      );
    }
  }

  static int _decodeOnWindows(String from, String to) {
    final decode = DynamicLibrary.executable().lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)>('MarmeladeDecodeAudio');
    return using((arena) => decode(
          _longPath(from).toNativeUtf16(allocator: arena),
          to.toNativeUtf16(allocator: arena),
        ));
  }

  /// Windows takes more than 260 characters only in this spelling.
  static String _longPath(String path) {
    final full = p.windows.normalize(p.windows.absolute(path));
    if (full.length < 248 || full.startsWith(r'\\?\')) return full;
    return full.startsWith(r'\\')
        ? r'\\?\UNC\' + full.substring(2)
        : r'\\?\' + full;
  }
}
