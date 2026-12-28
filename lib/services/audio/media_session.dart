import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import 'player_controller.dart';

/// Shows what is playing in the system's own media controls -- the notification
/// and the lock screen, on Android -- and does what is asked for there.
///
/// The other side is `MediaControls.kt`, which also says when to give way: a
/// call or another player pauses through here like any button would.
///
/// Listens to the container rather than to a widget. Out of sight is exactly
/// when these controls matter, and widgets are paused then.
class MediaSessionBridge {
  MediaSessionBridge(this._container);

  final ProviderContainer _container;

  static const channel = MethodChannel('marmelade/media_session');

  Map<String, Object?>? _shown;

  void start() {
    channel.setMethodCallHandler(_onCommand);
    _container.listen(playerProvider, (_, player) => _show(player));
    // A seek is not in the player's state, and the system runs the playhead by
    // itself between updates, so it has to be told of the jump.
    _container.listen(seekTickProvider, (_, _) => _show(_container.read(playerProvider), moved: true));
  }

  void _show(PlayerSnapshot player, {bool moved = false}) {
    final track = player.current;
    if (track == null) {
      if (_shown == null) return;
      _shown = null;
      _send('clear');
      return;
    }

    final art = track.imagePath;
    final next = <String, Object?>{
      'title': track.title,
      'artist': track.artistLine,
      'album': track.albumTitle,
      'artPath': art == null ? null : _container.read(artStoreProvider).fileFor(art).path,
      'durationMs': player.duration.inMilliseconds,
      'speed': player.speed,
      'playing': player.isPlaying,
      'canGoNext': player.canGoNext,
      // Not shown, but the same song played twice in a row starts over.
      'entry': player.currentEntry?.itemId,
    };
    // The player's state also changes for the volume, the equalizer and every
    // edit to the queue, none of which show here.
    if (!moved && _same(next, _shown)) return;
    _shown = next;
    _send('update', {...next, 'positionMs': _container.read(playbackEngineProvider).position.inMilliseconds});
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?>? b) =>
      b != null && a.entries.every((entry) => b[entry.key] == entry.value);

  Future<void> _send(String method, [Map<String, Object?>? arguments]) async {
    try {
      await channel.invokeMethod<void>(method, arguments);
    } catch (error, stack) {
      // Music without its notification beats no music.
      AppLog.instance.warn('the system media controls did not take an update', tag: 'player', error: error, stack: stack);
    }
  }

  Future<void> _onCommand(MethodCall call) async {
    AppLog.instance.info('asked by the system', tag: 'player', fields: {'command': call.method});
    final controller = _container.read(playerProvider.notifier);
    switch (call.method) {
      case 'play':
        await controller.resume();
      case 'pause':
        await controller.pause();
      case 'next':
        await controller.next();
      case 'previous':
        await controller.previous();
      case 'seek':
        controller.seek(Duration(milliseconds: call.arguments as int));
    }
  }
}

/// Starts [MediaSessionBridge] where there is something on the other side.
void startMediaSession(ProviderContainer container) {
  if (Platform.isAndroid) MediaSessionBridge(container).start();
}
