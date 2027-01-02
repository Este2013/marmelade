import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show listEquals;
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

  /// What follows the current song, at most [count] of them.
  List<QueueEntry> upcoming(int count) {
    if (currentIndex < 0 || queue.isEmpty) return const [];
    final found = <QueueEntry>[];
    final steps = repeat == QueueRepeat.all ? queue.length : queue.length - currentIndex;
    for (var step = 1; step < steps && found.length < count; step++) {
      final entry = queue[(currentIndex + step) % queue.length];
      if (!entry.isAway) found.add(entry);
    }
    return found;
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
  Timer? _prepareTimer;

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

  /// Changes to the queue, one at a time and in the order they were asked for.
  Future<void> _editing = Future<void>.value();

  /// Whether the order on screen is newer than the one in the database, which
  /// is how it is for a moment after a shuffle.
  var _orderUnsaved = false;

  /// Runs [action], which changes the queue in the database, after the changes
  /// before it and after the order it is to change is there.
  Future<void> _edit(Future<void> Function() action) {
    final next = _editing.then((_) async {
      await _saveOrder();
      await action();
    });
    _editing = next.catchError((Object _) {});
    return next;
  }

  Future<void> _saveOrder() async {
    if (!_orderUnsaved || !ref.mounted) return;
    _orderUnsaved = false;
    try {
      await queueRepository.saveOrder(state.queue);
    } catch (error, stack) {
      // The order still holds until the app closes.
      AppLog.instance.error(
        'could not save the order of the queue',
        tag: 'player',
        error: error,
        stack: stack,
        fields: describeDatabaseError(error),
      );
    }
  }

  /// The queue entry that is being opened, which is not the current one yet.
  int? _openingItemId;

  /// What is known about the songs that come next, so that going on to one does
  /// not wait for the database. Forgotten when anything a song is drawn from or
  /// played from changes.
  final _ahead = <int, PlayableTrack>{};
  var _descriptionsSeen = 0;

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
        queueRepository.watchDescriptions().listen((_) {
      _ahead.clear();
      _descriptionsSeen++;
      _scheduleRefresh();
    });
    ref.onDispose(() {
      _completionSubscription?.cancel();
      _descriptionSubscription?.cancel();
      _refreshTimer?.cancel();
      _prepareTimer?.cancel();
    });
    // The song that comes next changes with the queue, shuffle and repeat, and
    // the one made ready has to be the one that will play.
    // Not for every one of a few quick taps on shuffle, though.
    listenSelf((before, now) {
      if (now.isPlaying && !_sameAhead(before, now)) {
        _prepareTimer?.cancel();
        _prepareTimer = Timer(refreshDelay, _prepareNext);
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
    // Something may have been played by now, and then the queue is that.
    if (!ref.mounted || state.hasQueue) return;
    final index = queue.indexWhere((entry) => entry.itemId == lastItemId);
    _resumeIndex = index >= 0 ? index : 0;
    state = state.copyWith(queue: queue, isShuffled: shuffled);
  }

  // --------------------------------------------------------------- playback

  /// Replaces the queue with [trackIds] and starts at [startIndex], or with any
  /// one of them when [shuffled].
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) =>
      _queued(() {
        return _playAll(
          trackIds,
          startIndex: startIndex,
          source: source,
          sourceRefId: sourceRefId,
          shuffled: shuffled,
        );
      });

  Future<void> _playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) async {
    AppLog.instance.info(
      'play requested',
      tag: 'player',
      fields: {
        'trackCount': trackIds.length,
        'startIndex': startIndex,
        'shuffled': shuffled,
        'source': source.name,
        'sourceRefId': sourceRefId,
      },
    );
    if (trackIds.isEmpty) return;
    var start = -1;
    await _edit(() async {
      await queueRepository.replaceWith(
        trackIds,
        source: source,
        sourceRefId: sourceRefId,
        shuffled: shuffled,
      );
      final loaded = await queueRepository.load();
      if (loaded.isEmpty || !ref.mounted) return;
      final first = loaded[shuffled ? 0 : startIndex.clamp(0, loaded.length - 1)];
      // Shuffle pressed while this was on its way is about these songs.
      final queue = _orderUnsaved ? _ordered(loaded, first.itemId) : loaded;
      start = queue.indexWhere((e) => e.itemId == first.itemId);
      state = state.copyWith(
        queue: queue,
        isShuffled: _orderUnsaved ? null : shuffled,
        clearError: true,
      );
    });
    if (start < 0) return;
    final queue = state.queue;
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
    _openingItemId = entry.itemId;
    try {
      await _open(entry, index);
    } finally {
      if (_openingItemId == entry.itemId) _openingItemId = null;
    }
  }

  /// Where [entry] is now: the queue can be shuffled while it opens.
  int _indexOf(QueueEntry entry, int index) {
    final queue = state.queue;
    if (index < queue.length && queue[index].itemId == entry.itemId) return index;
    final now = queue.indexWhere((e) => e.itemId == entry.itemId);
    return now >= 0 ? now : index.clamp(-1, queue.length - 1);
  }

  Future<void> _open(QueueEntry entry, int index) async {
    final playable = _ahead[entry.trackId] ??
        await libraryRepository.playable(entry.trackId);
    if (playable == null) {
      // Every file for this track is missing. Say so and move on rather than
      // failing silently or stalling the queue.
      AppLog.instance.warn(
        'no playable file for track',
        tag: 'player',
        fields: {'trackId': entry.trackId, 'title': entry.title},
      );
      state = state.copyWith(
        currentIndex: _indexOf(entry, index),
        status: PlaybackStatus.error,
        errorMessage: entry.isAway
            ? tr('"{0}" is not on this device. Get it back from Nearby devices.', [entry.title])
            : tr('No playable file for "{0}"', [entry.title]),
      );
      return;
    }

    // Not waited for: the song is what was asked for.
    unawaited(_recordFinishedPlay());

    // The song before is silent by now. A file that takes a while to open says
    // which one is coming; one that does not would only flicker.
    final token = _playToken;
    final slow = Timer(slowLoad, () {
      if (!ref.mounted || token != _playToken) return;
      state = state.copyWith(
        status: PlaybackStatus.loading,
        currentIndex: _indexOf(entry, index),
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
        currentIndex: _indexOf(entry, index),
        current: playable,
        duration: duration == Duration.zero ? playable.duration : duration,
        clearError: true,
      );
      unawaited(_prepareNext());
      unawaited(_rememberEntry(entry.itemId));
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
        currentIndex: _indexOf(entry, index),
        errorMessage: tr('Could not play "{0}": {1}', [entry.title, e]),
      );
    } finally {
      slow.cancel();
    }
  }

  Future<void> _rememberEntry(int itemId) async {
    try {
      await _settings.set(SettingKeys.lastQueueItemId, itemId);
    } catch (error, stack) {
      AppLog.instance.warn(
        'could not save which song is playing',
        tag: 'player',
        error: error,
        stack: stack,
        fields: describeDatabaseError(error),
      );
    }
  }

  /// How many songs are made ready: the next one, and the one after it for
  /// whoever skips twice.
  static const _songsAhead = 2;

  static bool _sameAhead(PlayerSnapshot? before, PlayerSnapshot now) =>
      before != null &&
      (identical(before, now) ||
          listEquals(
            [for (final e in before.upcoming(_songsAhead)) e.trackId],
            [for (final e in now.upcoming(_songsAhead)) e.trackId],
          ));

  /// Has the engine get the next songs ready, so that there is no wait between
  /// one and the next.
  Future<void> _prepareNext() async {
    final engine = this.engine;
    if (engine is! PreparesAhead || !ref.mounted) return;
    final seen = _descriptionsSeen;
    final wanted = state;
    final ids = {
      for (final entry in wanted.upcoming(_songsAhead)) entry.trackId,
      // One song on its own, going round: it is already open.
    }..remove(wanted.currentEntry?.trackId);
    final songs = <PlayableTrack>[];
    try {
      for (final id in ids) {
        final song = _ahead[id] ?? await libraryRepository.playable(id);
        if (song != null) songs.add(song);
      }
    } catch (error) {
      // They are looked up again when it is their turn.
      AppLog.instance.debug('could not look up the next songs',
          tag: 'player', fields: {'error': '$error'});
      return;
    }
    // Others may have come up while these were looked for.
    if (!ref.mounted || !_sameAhead(wanted, state)) return;
    if (seen == _descriptionsSeen) {
      _ahead
        ..clear()
        ..addAll({for (final song in songs) song.trackId: song});
    }
    await (engine as PreparesAhead).prepare(songs);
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
  }) =>
      _edit(() => _addToQueue(trackIds, source, sourceRefId));

  Future<void> _addToQueue(
    List<int> trackIds,
    QueueSource source,
    int? sourceRefId,
  ) async {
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
  }) =>
      _edit(() async {
        final entry = state.currentEntry;
        if (entry == null) return _addToQueue(trackIds, source, sourceRefId);
        await queueRepository.insertNext(
          trackIds,
          afterPosition: entry.position,
          source: source,
          sourceRefId: sourceRefId,
        );
        await _reloadQueue();
      });

  Future<void> removeFromQueue(int itemId) => _edit(() async {
        await queueRepository.remove(itemId);
        await _reloadQueue();
      });

  Future<void> clearQueue() => _edit(() async {
        await queueRepository.clear();
        await stop();
        state = state.copyWith(queue: const [], currentIndex: -1);
      });

  /// Shuffles the queue, or puts it back in order.
  ///
  /// Asks what is so now rather than being told, for two taps on a button that
  /// was not drawn again in between.
  Future<void> toggleShuffle() =>
      state.isShuffled ? unshuffleQueue() : shuffleQueue();

  /// Shuffles the queue once, leaving the current track in place.
  Future<void> shuffleQueue() => _reorder(shuffled: true);

  /// Restores the order from before the last shuffle.
  Future<void> unshuffleQueue() => _reorder(shuffled: false);

  /// Changes the order on screen at once, and in the database after it.
  Future<void> _reorder({required bool shuffled}) {
    final playing = state.currentEntry?.itemId;
    _orderUnsaved = true;
    _show(
      _ordered(state.queue, _openingItemId ?? playing, shuffled: shuffled),
      playing,
      isShuffled: shuffled,
    );
    return _edit(() async {});
  }

  /// [queue] shuffled, with [keepItemId] in its place, or put back in order.
  /// Which of the two is up to the button, unless [shuffled] says.
  List<QueueEntry> _ordered(
    List<QueueEntry> queue,
    int? keepItemId, {
    bool? shuffled,
  }) =>
      shuffled ?? state.isShuffled
          ? QueueRepository.shuffled(queue, keepItemId: keepItemId)
          : QueueRepository.unshuffled(queue);

  Future<void> moveInQueue(int itemId, {int? beforeItemId}) => _edit(() async {
        await queueRepository.move(itemId, beforeItemId: beforeItemId);
        await _reloadQueue();
      });

  /// Reloads the cached queue, keeping the playhead pointing at the same track.
  Future<void> _reloadQueue() async {
    final loaded = await queueRepository.load();
    if (!ref.mounted) return;
    final playing = state.currentEntry?.itemId;
    _show(
      // Shuffled while this was being read, which the database does not know.
      _orderUnsaved ? _ordered(loaded, _openingItemId ?? playing) : loaded,
      playing,
    );
  }

  /// Puts [queue] on screen, with the playhead on [playing].
  ///
  /// An entry that was just removed leaves the playhead where it was.
  void _show(List<QueueEntry> queue, int? playing, {bool? isShuffled}) {
    final found =
        playing == null ? -1 : queue.indexWhere((e) => e.itemId == playing);
    final index = found >= 0 ? found : state.currentIndex;
    state = state.copyWith(
      queue: queue,
      currentIndex: index.clamp(-1, queue.length - 1),
      isShuffled: isShuffled,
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
      if (changed || !identical(described, current)) {
        state = state.copyWith(queue: changed ? queue : null, current: described);
      }
      // What was known about the next songs went with the change.
      if (state.isPlaying && _ahead.isEmpty) unawaited(_prepareNext());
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
      unawaited(_recordFinishedPlay(completed: true));
      await _next(userInitiated: false);
    });
  }

  /// Writes a history row and bumps the track's counters.
  ///
  /// A play only counts once enough of the track was heard; anything shorter is
  /// a skip. Otherwise flicking through a library would inflate every count.
  ///
  /// What was heard is taken down before the first wait, so a caller that goes
  /// on to the next song need not wait for the writing. Nor may it fail: play history is not worth breaking playback over, corrupt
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
