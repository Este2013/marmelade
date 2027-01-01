import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';
import '../../data/transfer/transfer_bundle.dart';
import '../../l10n/tr.dart';
import '../../services/audio/playback_engine.dart';
import '../../services/audio/soloud_engine.dart';
import '../../services/nearby/nearby_protocol.dart';
import '../../services/nearby/nearby_service.dart';
import '../../widgets/time_text.dart';
import 'nearby_dialog.dart';

/// Plays a song to recognise it by, beside the player and its queue. It shares
/// the output of the player, which is never shut down from here.
final previewEngineProvider = Provider<PlaybackEngine>((ref) => SoLoudEngine());

/// Listens to one song of either device at a time. One of the other device is
/// brought here first, and forgotten again with the page.
class SongPreview extends ChangeNotifier {
  SongPreview({required this.session, required this.engine, required this.onStart, required this.onEnd}) {
    _ended = engine.onCompleted.listen((_) => notifyListeners());
  }

  final NearbySession session;
  final PlaybackEngine engine;

  /// Before something is heard, for the player to be quiet. Returns its volume.
  final double Function() onStart;

  /// When nothing is any more.
  final void Function() onEnd;

  late final StreamSubscription<void> _ended;

  /// How many songs of the other device are kept, for going back to one.
  static const _kept = 8;
  final _files = <int, File>{};
  Directory? _folder;

  TransferTrack? song;

  /// Whether [song] is one of the other device.
  var isThere = false;
  var isLoading = false;

  /// How much of it is here, from 0 to 1, while it is on its way.
  double? arrived;
  String? problem;

  /// Whether a song of the other device can be heard without asking it.
  bool has(TransferTrack track) => _files.containsKey(track.id) || _sameHere(track) != null;

  /// The very same file on this device.
  File? _sameHere(TransferTrack track) {
    final theirs = session.there.files[track.id];
    final ours = session.here.files[session.shared[track.id]];
    return theirs?.quickKey != null && theirs!.quickKey == ours?.quickKey && ours?.localPath != null
        ? File(ours!.localPath!)
        : null;
  }

  void Function()? _stop;
  var _turn = 0;
  var _isClosed = false;

  /// One after the other: the engine holds a single song.
  Future<void> _engineWork = Future.value();

  bool isAt(TransferTrack track, {required bool there}) => song?.id == track.id && isThere == there;
  bool get isPlaying => !isLoading && engine.status == PlaybackStatus.playing;

  Future<void> toggle(TransferTrack track, {required bool there}) async {
    if (!isAt(track, there: there) || problem != null) return _start(track, there);
    if (isLoading) return stop();
    isPlaying ? engine.pause() : await engine.play();
    notifyListeners();
  }

  Future<void> _start(TransferTrack track, bool there) async {
    _stop?.call();
    _stop = null;
    final turn = ++_turn;
    song = track;
    isThere = there;
    isLoading = true;
    arrived = null;
    problem = null;
    final volume = onStart();
    notifyListeners();
    bool isOver() => _isClosed || turn != _turn;
    // The one before is not heard any longer.
    await (_engineWork = _engineWork.then((_) => engine.stop()).catchError((Object _) {}));
    if (isOver()) return;
    try {
      final file = there ? await _bring(track, isOver) : File(session.here.files[track.id]!.localPath!);
      if (isOver()) return;
      final gain = (there ? session.there : session.here).files[track.id]?.replayGainDb ?? 0;
      final work = _engineWork.then((_) async {
        if (isOver()) return;
        await engine.load(file.path);
        engine
          ..setGainOffset(gain)
          ..setVolume(volume);
        if (!isOver()) await engine.play();
      });
      _engineWork = work.catchError((Object _) {});
      await work;
    } catch (error, stack) {
      if (isOver()) return;
      AppLog.instance.warn('a song could not be listened to', tag: 'nearby', error: error, stack: stack);
      problem = error is NearbyException && error.problem != NearbyProblem.other
          ? describeProblem(error)
          : tr('This song cannot be played.');
    }
    if (isOver()) return;
    isLoading = false;
    notifyListeners();
  }

  Future<File> _bring(TransferTrack track, bool Function() isOver) async {
    final theirs = session.there.files[track.id]!;
    if (_sameHere(track) case final same?) return same;
    if (_files[track.id] case final file?) return file;
    final folder = _folder ??= await Directory.systemTemp.createTemp('marmelade_listen_');
    // Only the ending is theirs, which says how to read it.
    final ending = RegExp(r'^\.[A-Za-z0-9]{1,5}$').stringMatch(p.extension(theirs.fileName)) ?? '';
    final file = File(p.join(folder.path, '${track.id}-$_turn$ending'));
    if (isOver()) return file;
    final under = session.listen(track.id, file, onBytes: (bytes) {
      if (isOver()) return;
      final now = (bytes / theirs.sizeBytes).clamp(0.0, 1.0);
      if (now < 1 && now - (arrived ?? 0) < 0.02) return;
      arrived = now;
      notifyListeners();
    });
    _stop = under.stop;
    try {
      await under.done;
    } catch (_) {
      await _forget(file);
      rethrow;
    }
    if (isOver()) {
      await _forget(file);
      return file;
    }
    _stop = null;
    _files[track.id] = file;
    if (_files.length > _kept) await _forget(_files.remove(_files.keys.first)!);
    return file;
  }

  static Future<void> _forget(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // It was never made, or is still held. The system clears this folder.
    }
  }

  Future<void> stop() async {
    _turn++;
    _stop?.call();
    _stop = null;
    if (song == null) return;
    song = null;
    isLoading = false;
    problem = null;
    await (_engineWork = _engineWork.then((_) => engine.stop()).catchError((Object _) {}));
    onEnd();
    if (!_isClosed) notifyListeners();
  }

  @override
  void dispose() {
    _isClosed = true;
    unawaited(() async {
      await stop();
      await _ended.cancel();
      try {
        await _folder?.delete(recursive: true);
      } on FileSystemException {
        // As above.
      }
    }());
    super.dispose();
  }
}

/// The song that is listened to, with its place in it.
class SongPreviewBar extends StatefulWidget {
  const SongPreviewBar({super.key, required this.preview, required this.artist});

  final SongPreview preview;
  final String artist;

  @override
  State<SongPreviewBar> createState() => _SongPreviewBarState();
}

class _SongPreviewBarState extends State<SongPreviewBar> {
  late final _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
    if (widget.preview.isPlaying) setState(() {});
  });
  double? _dragged;

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = widget.preview;
    final song = preview.song!;
    final engine = preview.engine;
    final length = preview.isLoading ? Duration.zero : engine.duration;
    final place = preview.isLoading ? Duration.zero : engine.position;
    final part = length == Duration.zero ? 0.0 : (place.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            SongPreviewButton(preview: preview, song: song, there: preview.isThere),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: Text.rich(
                TextSpan(text: song.title, children: [
                  if (widget.artist.isNotEmpty) TextSpan(text: '  ${widget.artist}', style: theme.textTheme.bodySmall),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: preview.problem != null
                  ? Text(preview.problem!, maxLines: 2, overflow: TextOverflow.ellipsis)
                  : preview.isLoading
                      ? Text(
                          preview.isThere ? tr('Coming from {0}…', [preview.session.device.name]) : tr('Loading…'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : Slider(
                          value: _dragged ?? part,
                          onChanged: length == Duration.zero ? null : (to) => setState(() => _dragged = to),
                          onChangeEnd: (to) {
                            engine.seek(length * to);
                            setState(() => _dragged = null);
                          },
                        ),
            ),
            if (!preview.isLoading && preview.problem == null)
              Text('${formatDuration(_dragged == null ? place : length * _dragged!)} / ${formatDuration(length)}',
                  style: theme.textTheme.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            IconButton(tooltip: tr('Stop'), onPressed: preview.stop, icon: const Icon(Icons.close)),
          ],
        ),
      ),
    );
  }
}

/// Plays one song of the list, or stops it.
class SongPreviewButton extends StatelessWidget {
  const SongPreviewButton({super.key, required this.preview, required this.song, required this.there, this.isOut = false});

  final SongPreview preview;
  final TransferTrack song;
  final bool there;

  /// Whether it cannot be started now.
  final bool isOut;

  @override
  Widget build(BuildContext context) {
    final isIt = preview.isAt(song, there: there);
    final isLoading = isIt && preview.isLoading;
    final isPlaying = isIt && preview.isPlaying;
    return SizedBox.square(
      dimension: 32,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (isLoading) SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2, value: preview.arrived)),
          IconButton(
            tooltip: isLoading ? tr('Stop') : (isPlaying ? tr('Pause') : tr('Listen')),
            iconSize: isLoading ? 14 : 20,
            padding: EdgeInsets.zero,
            color: isIt ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant,
            onPressed: isOut && !isIt ? null : () => unawaited(preview.toggle(song, there: there)),
            icon: Icon(isLoading ? Icons.stop : (isPlaying ? Icons.pause : Icons.play_arrow)),
          ),
        ],
      ),
    );
  }
}
