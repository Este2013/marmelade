import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart' show seekTickProvider;
import '../../core/logging/app_log.dart';
import '../../data/db/database.dart';
import '../../data/db/sqlite_diagnostics.dart';
import '../../data/repositories/library_repository.dart';
import '../../data/repositories/queue_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/models/library_views.dart';
import 'playback_engine.dart';
import '../../core/os/platform_support.dart';
import '../../l10n/tr.dart';

/// What happens when the queue runs out.
enum QueueRepeat {
  /// Stop.
  off,

  /// Start the queue again.
  all,

  /// Repeat the current track.
  one;

  QueueRepeat get next => switch (this) {
        QueueRepeat.off => QueueRepeat.all,
        QueueRepeat.all => QueueRepeat.one,
        QueueRepeat.one => QueueRepeat.off,
      };
}

/// Everything the player UI needs, except the constantly-moving position.
///
/// Position is deliberately excluded and served by its own provider, so a
/// ticking playhead does not rebuild the whole player chrome ten times a
/// second.
class PlayerSnapshot {
  const PlayerSnapshot({
    this.status = PlaybackStatus.idle,
    this.queue = const [],
    this.currentIndex = -1,
    this.current,
    this.duration = Duration.zero,
    this.volume = 0.7,
    this.speed = 1,
    this.repeat = QueueRepeat.off,
    this.isShuffled = false,
    this.equalizer = EqualizerSettings.flat,
    this.errorMessage,
  });

  final PlaybackStatus status;
  final List<QueueEntry> queue;

  /// Index into [queue], or -1 when nothing is loaded.
  final int currentIndex;

  final PlayableTrack? current;
  final Duration duration;
  final double volume;
  final double speed;
  final QueueRepeat repeat;
  final bool isShuffled;
  final EqualizerSettings equalizer;
  final String? errorMessage;

  bool get isPlaying => status == PlaybackStatus.playing;
  bool get hasTrack => current != null;
  bool get hasQueue => queue.isNotEmpty;

  bool get canGoNext =>
      repeat != QueueRepeat.off || currentIndex < queue.length - 1;
  bool get canGoPrevious => currentIndex > 0;

  QueueEntry? get currentEntry =>
      currentIndex >= 0 && currentIndex < queue.length
          ? queue[currentIndex]
          : null;

  /// What pressing next would play.
  QueueEntry? get next {
    if (currentIndex < 0 || queue.isEmpty) return null;
    final index = nextIndex;
    return index == null ? null : queue[index];
  }

  /// The place of [next]. Songs that are on another device are passed over.
  int? get nextIndex {
    final after = queue.indexWhere((e) => !e.isAway, currentIndex + 1);
    if (after >= 0) return after;
    if (repeat != QueueRepeat.all) return null;
    final first = queue.indexWhere((e) => !e.isAway);
    return first >= 0 ? first : null;
  }

  PlayerSnapshot copyWith({
    PlaybackStatus? status,
    List<QueueEntry>? queue,
    int? currentIndex,
    PlayableTrack? current,
    bool clearCurrent = false,
    Duration? duration,
    double? volume,
    double? speed,
    QueueRepeat? repeat,
    bool? isShuffled,
    EqualizerSettings? equalizer,
    String? errorMessage,
    bool clearError = false,
  }) =>
      PlayerSnapshot(
        status: status ?? this.status,
        queue: queue ?? this.queue,
        currentIndex: currentIndex ?? this.currentIndex,
        current: clearCurrent ? null : (current ?? this.current),
        duration: duration ?? this.duration,
        volume: volume ?? this.volume,
        speed: speed ?? this.speed,
        repeat: repeat ?? this.repeat,
        isShuffled: isShuffled ?? this.isShuffled,
        equalizer: equalizer ?? this.equalizer,
        errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      );
}

/// Drives playback and owns the queue.
///
/// The queue lives in the database rather than in memory, so it survives a
/// restart and can be inspected and reordered like any other list. This class
/// keeps a cached copy for rendering and writes through for every change.
class PlayerController extends Notifier<PlayerSnapshot> {
  PlayerController({
    required this.engine,
    required this.queueRepository,
    required this.libraryRepository,
    required this.db,
    this.commandTimeout = const Duration(seconds: 10),
    this.refreshDelay = const Duration(milliseconds: 250),
  }) : _settings = SettingsRepository(db);

  final PlaybackEngine engine;
  final QueueRepository queueRepository;
  final LibraryRepository libraryRepository;
  final MarmeladeDatabase db;
  final SettingsRepository _settings;

  /// How long one command may hold the queue before the next one goes anyway.
  ///
  /// Serialising these fixed a real bug and introduced the risk of another: a
  /// load that never returns would hold every later command behind it
  /// forever, and the first thing anybody would notice is that the media keys
  /// had stopped working. Generous enough that a slow file on a slow drive
  /// still finishes in its turn, short enough that a wedged one costs a pause
  /// rather than the player. Injectable so a test can prove that without
  /// waiting ten seconds for it.
  final Duration commandTimeout;

  /// How long the queue waits for edits to go quiet before it reads what its
  /// tracks look like again.
  ///
  /// Saving a track is several writes in a row, and a library scan is
  /// thousands; waiting turns either into one read, and a scan into one read
  /// after it rather than one per commit. Injectable so a test does not have
  /// to wait a quarter of a second for it.
  final Duration refreshDelay;

  StreamSubscription<void>? _completionSubscription;

  /// Listens for changes to what the queue's tracks look like.
  StreamSubscription<void>? _descriptionSubscription;
  Timer? _refreshTimer;

  /// Whether a refresh is in the middle of its reads, and whether something
  /// changed while it was, so it has to go round again.
  var _refreshing = false;
  var _refreshAgain = false;

  /// When the current track started, for the history row.
  DateTime? _startedAt;

  /// Track changes run one at a time, in the order they were asked for.
  ///
  /// Each of them is several awaits long -- a queue write, a database read, a
  /// file load, a play -- and two overlapping runs interleave those steps
  /// against one engine and one index. That is how clicking a song in an
  /// album that was already playing could start a different one: the track
  /// ending and the click landed together, each read `currentIndex`, and the
  /// second one moved on from a number the first had already changed.
  Future<void> _pending = Future<void>.value();

  /// Counts the tracks actually loaded into the engine.
  ///
  /// A track finishing is a statement about the track that just ended. If
  /// anything else gets played between that ending and the advance actually
  /// running, the advance is answering a question nobody is asking any more,
  /// and following it would override the choice just made.
  ///
  /// Counted at the load rather than at the command, because the completion
  /// event arrives a microtask late: by the time it is delivered the click
  /// that should beat it may already be queued, and a counter bumped on entry
  /// would have been read *after* it and looked untouched.
  var _playToken = 0;

  /// Runs [action] after whatever is already in flight.
  Future<void> _queued(Future<void> Function() action) {
    final next = _pending.then((_) => action().timeout(
          commandTimeout,
          onTimeout: () => AppLog.instance.error(
            'a playback command did not finish in '
            '${commandTimeout.inMilliseconds}ms, letting the next one through',
            tag: 'player',
          ),
        ));
    // Swallowed here so one failed load cannot strand every later command
    // behind a broken future; the caller still sees its own error.
    _pending = next.catchError((Object _) {});
    return next;
  }

  /// Completes once the persisted queue has been read back.
  Future<void>? _restored;

  /// Where a bare "play" after restart should start.
  ///
  /// The queue survives a restart, but nothing was actually loaded into the
  /// engine yet, so there is no [PlayerSnapshot.currentIndex] to resume from --
  /// it defaults to -1. This remembers the queue entry that was actually
  /// playing when the app last closed, so pressing play picks up there
  /// instead of restarting the whole queue from the top.
  int _resumeIndex = 0;

  @override
  PlayerSnapshot build() {
    _completionSubscription = engine.onCompleted.listen((_) => _onCompleted());
    // The queue and the playing track are read once and kept, so without this
    // a title corrected in the editor stayed what it was in the queue, and on
    // the Now Playing page until the track next started.
    _descriptionSubscription =
        queueRepository.watchDescriptions().listen((_) => _scheduleRefresh());
    ref.onDispose(() {
      _completionSubscription?.cancel();
      _descriptionSubscription?.cancel();
      _refreshTimer?.cancel();
    });
    // The song that comes next changes with the queue, shuffle and repeat, and
    // the one made ready has to be the one that will play.
    listenSelf((before, now) {
      if (now.isPlaying && now.next?.trackId != before?.next?.trackId) {
        unawaited(_prepareNext());
      }
    });
    // Restore the persisted queue without starting playback. The future is
    // kept so a play pressed before the restore lands can wait for it rather
    // than quietly doing nothing.
    _restored = Future.microtask(_restoreQueue);
    // A phone has volume keys, and no slider in the app to turn it back up.
    return isTouch ? const PlayerSnapshot(volume: 1) : const PlayerSnapshot();
  }

  Future<void> _restoreQueue() async {
    final queue = await queueRepository.load();
    final shuffled = await queueRepository.isShuffled();
    final lastItemId = await _settings.get<int>(SettingKeys.lastQueueItemId, -1);
    // Three awaits deep, this provider can outlive its own container -- a
    // test tearing down right after, or the app closing before the read-back
    // finishes. Writing to a disposed ref throws.
    if (!ref.mounted) return;
    final index = queue.indexWhere((entry) => entry.itemId == lastItemId);
    _resumeIndex = index >= 0 ? index : 0;
    state = state.copyWith(queue: queue, isShuffled: shuffled);
  }

  // --------------------------------------------------------------- playback

  /// Replaces the queue with [trackIds] and starts at [startIndex].
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) =>
      _queued(() {
        return _playAll(
          trackIds,
          startIndex: startIndex,
          source: source,
          sourceRefId: sourceRefId,
        );
      });

  Future<void> _playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) async {
    AppLog.instance.info(
      'play requested',
      tag: 'player',
      fields: {
        'trackCount': trackIds.length,
        'startIndex': startIndex,
        'source': source.name,
        'sourceRefId': sourceRefId,
      },
    );
    if (trackIds.isEmpty) return;
    await queueRepository.replaceWith(
      trackIds,
      source: source,
      sourceRefId: sourceRefId,
    );
    final queue = await queueRepository.load();
    state = state.copyWith(queue: queue, isShuffled: false, clearError: true);
    final start = startIndex.clamp(0, queue.length - 1);
    // An album whose first song is on another device starts at the second.
    final here = queue.indexWhere((e) => !e.isAway, start);
    await _playAt(here >= 0 ? here : start);
  }

  /// How long a song may take to open before the player says so.
  static const slowLoad = Duration(milliseconds: 250);

  /// Plays the queue entry at [index].
  Future<void> playAt(int index) => _queued(() => _playAt(index));

  Future<void> _playAt(int index) async {
    _playToken++;
    final queue = state.queue;
    if (index < 0 || index >= queue.length) return;

    final entry = queue[index];
    AppLog.instance.debug(
      'resolving track to play',
      tag: 'player',
      fields: {'trackId': entry.trackId, 'title': entry.title, 'index': index},
    );
    final playable = await libraryRepository.playable(entry.trackId);
    if (playable == null) {
      // Every file for this track is missing. Say so and move on rather than
      // failing silently or stalling the queue.
      AppLog.instance.warn(
        'no playable file for track',
        tag: 'player',
        fields: {'trackId': entry.trackId, 'title': entry.title},
      );
      state = state.copyWith(
        currentIndex: index,
        status: PlaybackStatus.error,
        errorMessage: entry.isAway
            ? tr('"{0}" is not on this device. Get it back from Nearby devices.', [entry.title])
            : tr('No playable file for "{0}"', [entry.title]),
      );
      return;
    }

    await _recordFinishedPlay();

    // The song before is silent by now. A file that takes a while to open says
    // which one is coming; one that does not would only flicker.
    final token = _playToken;
    final slow = Timer(slowLoad, () {
      if (!ref.mounted || token != _playToken) return;
      state = state.copyWith(
        status: PlaybackStatus.loading,
        currentIndex: index,
        current: playable,
        duration: playable.duration,
        clearError: true,
      );
    });
    try {
      AppLog.instance.debug(
        'loading track file',
        tag: 'player',
        fields: {
          'trackId': entry.trackId,
          'path': playable.filePath,
          'codec': playable.codec,
          'bitrate': playable.bitrate,
          'lossless': playable.lossless,
        },
      );
      final duration = await engine.load(playable.filePath);
      slow.cancel();
      // ReplayGain is applied as a separate offset, so the user's volume
      // setting is not rewritten by per-track normalisation.
      engine.setGainOffset(playable.replayGainDb ?? 0);
      engine.setVolume(state.volume);
      engine.setSpeed(state.speed);
      await engine.play();

      _startedAt = DateTime.now().toUtc();
      state = state.copyWith(
        status: PlaybackStatus.playing,
        currentIndex: index,
        current: playable,
        duration: duration == Duration.zero ? playable.duration : duration,
        clearError: true,
      );
      await _settings.set(SettingKeys.lastQueueItemId, entry.itemId);
      unawaited(_prepareNext());
      AppLog.instance.info(
        'playing',
        tag: 'player',
        fields: {
          'trackId': entry.trackId,
          'title': entry.title,
          'durationMs': duration.inMilliseconds,
        },
      );
    } catch (e, stack) {
      AppLog.instance.error(
        'could not play track',
        tag: 'player',
        error: e,
        stack: stack,
        fields: {'trackId': entry.trackId, 'title': entry.title, 'path': playable.filePath},
      );
      state = state.copyWith(
        status: PlaybackStatus.error,
        currentIndex: index,
        errorMessage: tr('Could not play "{0}": {1}', [entry.title, e]),
      );
    } finally {
      slow.cancel();
    }
  }

  /// Has the engine get the next song ready, so that there is no wait between
  /// the two.
  Future<void> _prepareNext() async {
    final engine = this.engine;
    if (engine is! PreparesAhead || !ref.mounted) return;
    final entry = state.next;
    // One song on its own, going round: it is already open.
    if (entry == null || entry.trackId == state.currentEntry?.trackId) return;
    final next = await libraryRepository.playable(entry.trackId);
    // Another one may have come up while this was looked for.
    if (next == null || !ref.mounted || state.next?.trackId != entry.trackId) return;
    await (engine as PreparesAhead).prepare(next.filePath);
  }

  /// Plays one track, replacing the queue.
  Future<void> playTrack(int trackId, {QueueSource? source, int? refId}) =>
      playAll([trackId], source: source ?? QueueSource.user, sourceRefId: refId);

  Future<void> togglePlayPause() async {
    if (state.status == PlaybackStatus.loading) return;
    if (!state.hasTrack) {
      // Pressing play in the first moments after launch would otherwise be a
      // silent no-op: the queue is still being read out of the database, so
      // there is nothing yet to start.
      if (!state.hasQueue) await _restored;
      if (state.hasQueue) await playAt(_resumeIndex.clamp(0, state.queue.length - 1));
      return;
    }
    if (state.isPlaying) {
      // A short fade avoids the click of cutting a waveform mid-cycle.
      engine.fadeVolume(state.volume, const Duration(milliseconds: 60));
      engine.pause();
      state = state.copyWith(status: PlaybackStatus.paused);
    } else {
      await engine.play();
      state = state.copyWith(status: PlaybackStatus.playing);
    }
  }

  Future<void> pause() async {
    if (!state.isPlaying) return;
    engine.pause();
    state = state.copyWith(status: PlaybackStatus.paused);
  }

  Future<void> resume() async {
    if (state.isPlaying || !state.hasTrack) return;
    if (state.status == PlaybackStatus.loading) return;
    await engine.play();
    state = state.copyWith(status: PlaybackStatus.playing);
  }

  Future<void> stop() async {
    await _recordFinishedPlay();
    await engine.stop();
    state = state.copyWith(
      status: PlaybackStatus.idle,
      clearCurrent: true,
      currentIndex: -1,
      duration: Duration.zero,
    );
  }

  Future<void> next({bool userInitiated = true}) =>
      _queued(() => _next(userInitiated: userInitiated));

  Future<void> _next({bool userInitiated = true}) async {
    final index = state.currentIndex;
    if (userInitiated) {
      AppLog.instance.info(
        'next requested',
        tag: 'player',
        fields: {'fromIndex': index, 'queueLength': state.queue.length},
      );
    }
    if (state.repeat == QueueRepeat.one && !userInitiated) {
      _seek(Duration.zero);
      await engine.play();
      return;
    }
    if (state.nextIndex case final next?) {
      await _playAt(next);
      return;
    }
    // End of the queue.
    await _recordFinishedPlay();
    state = state.copyWith(status: PlaybackStatus.completed);
    // Pausing is only meaningful when the person pressed next at the end of the
    // queue, where the voice really is still sounding. Arriving here from a
    // completion event means the voice has already finished and SoLoud has
    // freed its handle, so the call would be aimed at nothing -- and used to
    // throw SoLoudSoundHandleNotFoundCppException out of the completion
    // handler, stranding the snapshot at "playing" so the bar kept offering a
    // pause button that threw again when pressed.
    if (userInitiated) engine.pause();
  }

  /// Goes back a track, or restarts the current one.
  ///
  /// Restarting first matches every other player: pressing back a few seconds
  /// in means "start this again", not "skip backwards".
  Future<void> previous({
    Duration restartThreshold = const Duration(seconds: 3),
  }) =>
      _queued(() => _previous(restartThreshold: restartThreshold));

  Future<void> _previous({
    Duration restartThreshold = const Duration(seconds: 3),
  }) async {
    AppLog.instance.info(
      'previous requested',
      tag: 'player',
      fields: {'fromIndex': state.currentIndex, 'position': engine.position.inMilliseconds},
    );
    if (engine.position > restartThreshold) {
      _seek(Duration.zero);
      return;
    }
    final before = state.currentIndex > 0
        ? state.queue.lastIndexWhere((e) => !e.isAway, state.currentIndex - 1)
        : -1;
    if (before >= 0) {
      await _playAt(before);
    } else {
      _seek(Duration.zero);
    }
  }

  void seek(Duration position) => _seek(position);

  /// Seeks by a relative amount, clamped to the track.
  void seekBy(Duration delta) {
    final target = engine.position + delta;
    _seek(target < Duration.zero ? Duration.zero : target);
  }

  /// Every seek goes through here, restarts included -- not just the public
  /// [seek]. A seek made while paused otherwise has nothing to make the seek
  /// bar notice it: the position stream only polls while playing, so it
  /// keeps showing wherever the last poll caught it, often snapping right
  /// back to where a drag started once released.
  void _seek(Duration position) {
    engine.seek(position);
    ref.read(seekTickProvider.notifier).bump();
  }

  void setVolume(double value) {
    final clamped = value.clamp(0.0, 1.0);
    engine.setVolume(clamped);
    state = state.copyWith(volume: clamped);
  }

  void setSpeed(double value) {
    final clamped = value.clamp(0.25, 4.0);
    engine.setSpeed(clamped);
    state = state.copyWith(speed: clamped);
  }

  void cycleRepeat() => state = state.copyWith(repeat: state.repeat.next);

  void setRepeat(QueueRepeat mode) => state = state.copyWith(repeat: mode);

  void setEqualizer(EqualizerSettings settings) {
    engine.setEqualizer(settings);
    state = state.copyWith(equalizer: settings);
  }

  // ------------------------------------------------------------------ queue

  /// Appends to the end of the queue.
  Future<void> addToQueue(
    List<int> trackIds, {
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) async {
    await queueRepository.append(
      trackIds,
      source: source,
      sourceRefId: sourceRefId,
    );
    await _reloadQueue();
  }

  /// Inserts straight after the current track.
  Future<void> playNext(
    List<int> trackIds, {
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) async {
    final entry = state.currentEntry;
    if (entry == null) {
      await addToQueue(trackIds, source: source, sourceRefId: sourceRefId);
      return;
    }
    await queueRepository.insertNext(
      trackIds,
      afterPosition: entry.position,
      source: source,
      sourceRefId: sourceRefId,
    );
    await _reloadQueue();
  }

  Future<void> removeFromQueue(int itemId) async {
    final removedIndex =
        state.queue.indexWhere((entry) => entry.itemId == itemId);
    await queueRepository.remove(itemId);
    await _reloadQueue(
      // Keep the playhead on the same track when something above it is removed.
      indexShift: removedIndex >= 0 && removedIndex < state.currentIndex ? -1 : 0,
    );
  }

  Future<void> clearQueue() async {
    await queueRepository.clear();
    await stop();
    state = state.copyWith(queue: const [], currentIndex: -1);
  }

  /// Shuffles the queue once, leaving the current track in place.
  Future<void> shuffleQueue() async {
    await queueRepository.shuffleOnce(keepItemId: state.currentEntry?.itemId);
    await _reloadQueue(findCurrentByItemId: true);
    state = state.copyWith(isShuffled: true);
  }

  /// Restores the order from before the last shuffle.
  Future<void> unshuffleQueue() async {
    await queueRepository.unshuffle();
    await _reloadQueue(findCurrentByItemId: true);
    state = state.copyWith(isShuffled: false);
  }

  Future<void> moveInQueue(int itemId, {int? beforeItemId}) async {
    await queueRepository.move(itemId, beforeItemId: beforeItemId);
    await _reloadQueue(findCurrentByItemId: true);
  }

  /// Reloads the cached queue, keeping the playhead pointing at the same track.
  Future<void> _reloadQueue({
    int indexShift = 0,
    bool findCurrentByItemId = false,
  }) async {
    final previousItemId = state.currentEntry?.itemId;
    final queue = await queueRepository.load();

    var index = state.currentIndex + indexShift;
    if (findCurrentByItemId && previousItemId != null) {
      final found = queue.indexWhere((e) => e.itemId == previousItemId);
      if (found >= 0) index = found;
    }
    state = state.copyWith(
      queue: queue,
      currentIndex: index.clamp(-1, queue.length - 1),
    );
  }

  // ------------------------------------------------ what the tracks look like

  /// Starts, or restarts, the wait before the queue is read again.
  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer(refreshDelay, _refreshDescriptions);
  }

  /// Reads the descriptions again, one read at a time.
  ///
  /// A change that lands during a read is not lost, and does not start a second
  /// read beside the first: it sends this one round again when it is done.
  Future<void> _refreshDescriptions() async {
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshAgain = false;
        await _refreshOnce();
      } while (_refreshAgain && ref.mounted);
    } finally {
      _refreshing = false;
    }
  }

  /// Brings the title, artists, album and picture of what is queued, and of
  /// what is playing, up to date with the database.
  ///
  /// Patches rather than replaces. The queue's order and the playhead belong to
  /// the commands that change them, each of which reloads on its own, and a
  /// background read that put its own copy of the list over theirs could undo
  /// a reorder that finished while it was being fetched. So this changes only
  /// what the entries look like, on the list as it is when the read comes
  /// back -- which is not necessarily the list it went to read for.
  Future<void> _refreshOnce() async {
    final playing = state.current?.trackId;
    if (state.queue.isEmpty && playing == null) return;

    try {
      final fresh = {
        for (final entry in await queueRepository.load()) entry.itemId: entry,
      };
      final playable =
          playing == null ? null : await libraryRepository.playable(playing);
      // The container can be gone by now -- the app closing, a test tearing
      // down -- and writing to a disposed ref throws.
      if (!ref.mounted) return;

      var changed = false;
      final queue = <QueueEntry>[];
      for (final entry in state.queue) {
        final now = fresh[entry.itemId];
        // A row that points at another track now is a different entry, not a
        // corrected one; whatever did that reloads the queue itself.
        if (now != null &&
            now.trackId == entry.trackId &&
            !entry.isDescribedLike(now)) {
          queue.add(entry.describedBy(now));
          changed = true;
        } else {
          queue.add(entry);
        }
      }

      final current = state.current;
      final described = current != null &&
              playable != null &&
              playable.trackId == current.trackId &&
              !current.isDescribedLike(playable)
          ? current.describedBy(playable)
          : current;

      // Nothing the person can see changed, so nothing is told: an edit to a
      // track that is not queued, or a scan that rewrote a file's size, would
      // otherwise rebuild the player on every commit.
      if (!changed && identical(described, current)) return;
      state = state.copyWith(queue: changed ? queue : null, current: described);
    } catch (error, stack) {
      // A missed refresh costs a stale title until the next one, and the usual
      // cause is the database closing underneath it. A line is enough.
      AppLog.instance.warn(
        'could not refresh what the queue shows',
        tag: 'player',
        error: error,
        stack: stack,
        fields: describeDatabaseError(error),
      );
    }
  }

  // ---------------------------------------------------------------- internal

  Future<void> _onCompleted() {
    // Read now, not inside the queued body: this is the moment the track
    // actually ended, and anything played after it should win.
    final token = _playToken;
    return _queued(() async {
      if (token != _playToken) return;
      await _recordFinishedPlay(completed: true);
      await _next(userInitiated: false);
    });
  }

  /// Writes a history row and bumps the track's counters.
  ///
  /// A play only counts once enough of the track was heard; anything shorter is
  /// a skip. Otherwise flicking through a library would inflate every count.
  ///
  /// Every caller here awaits this inline as part of skipping to the next
  /// track, going back, or stopping -- so an exception thrown out of it does
  /// not just fail to record a play, it stops that transport action from
  /// finishing too. Play history is not worth breaking playback over, corrupt
  /// database or not, so failures are logged and swallowed rather than left
  /// to propagate.
  Future<void> _recordFinishedPlay({bool completed = false}) async {
    final track = state.current;
    final startedAt = _startedAt;
    _startedAt = null;
    if (track == null || startedAt == null) return;

    final heard = engine.position;
    final total = state.duration;
    final threshold = total > Duration.zero
        ? Duration(milliseconds: (total.inMilliseconds * 0.5).round())
        : const Duration(seconds: 30);
    final counts = completed || heard >= threshold;

    try {
      await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
            trackId: track.trackId,
            startedAt: startedAt,
            endedAt: Value(DateTime.now().toUtc()),
            msPlayed: Value(heard.inMilliseconds),
            completed: Value(counts),
          ));

      await db.customStatement(
        counts
            ? 'UPDATE tracks SET play_count = play_count + 1, last_played_at = ? '
                'WHERE id = ?'
            : 'UPDATE tracks SET skip_count = skip_count + 1, last_played_at = ? '
                'WHERE id = ?',
        [DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000, track.trackId],
      );
    } catch (error, stack) {
      AppLog.instance.error(
        'could not record play history',
        tag: 'player',
        error: error,
        stack: stack,
        fields: describeDatabaseError(error),
      );
    }
  }
}
