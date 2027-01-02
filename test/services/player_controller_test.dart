import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/queue_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/audio/playback_engine.dart';
import 'package:marmelade/services/audio/player_controller.dart';

/// A queue repository the tests can watch and hold up.
///
/// It counts how often the queue is read back, and it can hold one read *after*
/// that read has looked at the database -- which is how a test makes something
/// else happen while a read is still on its way, the way it can in the app on a
/// slow disk.
class _WatchedQueue extends QueueRepository {
  _WatchedQueue(super.db);

  /// How many times the queue has been read.
  var loads = 0;

  /// While set, the next read waits on it once it has looked, so what it hands
  /// back is the queue as it was when it looked and not as it is when it
  /// returns. Taken by that read, so only one is held.
  Completer<void>? hold;

  /// Whether a read is waiting on [hold] right now.
  var holding = false;

  /// Makes the next read fail, the way a database closing under it does.
  var failNext = false;

  @override
  Future<List<QueueEntry>> load() async {
    loads++;
    if (failNext) {
      failNext = false;
      throw StateError('the database is closed');
    }
    final entries = await super.load();
    final gate = hold;
    if (gate != null) {
      hold = null;
      holding = true;
      await gate.future;
      holding = false;
    }
    return entries;
  }
}

/// An engine that behaves the way SoLoud does around the end of a track.
///
/// The detail that matters: once a voice finishes, its handle is gone, and any
/// control aimed at it throws. Anything that calls pause on a finished voice is
/// a bug, and this fake is what makes that bug visible in a test.
class _EndingEngine implements PlaybackEngine, PreparesAhead {
  /// What was made ready before it was needed.
  var prepared = <String>[];

  @override
  Future<void> prepare(List<PlayableTrack> songs) async => prepared = [
        for (final song in songs) song.filePath.split('/').last,
      ];

  final _completed = StreamController<void>.broadcast();

  /// True once the voice has finished and its handle is no longer valid.
  var voiceFinished = false;

  var pauseCalls = 0;
  var playCalls = 0;

  @override
  PlaybackStatus status = PlaybackStatus.idle;

  /// Ends the current track, the way `allInstancesFinished` does.
  void finishTrack() {
    voiceFinished = true;
    status = PlaybackStatus.completed;
    _completed.add(null);
  }

  Future<void> dispose() => _completed.close();

  @override
  void pause() {
    pauseCalls += 1;
    if (voiceFinished) {
      // Exactly what flutter_soloud raises: the handle is not found.
      throw StateError('the sound handle is not found (on the C++ side)');
    }
    status = PlaybackStatus.paused;
  }

  @override
  Future<void> play() async {
    playCalls += 1;
    voiceFinished = false;
    status = PlaybackStatus.playing;
  }

  /// The file the engine is actually sounding, which is the thing the
  /// snapshot claims to be describing.
  String? lastLoadedPath;

  /// Set to make the next load hang, the way a wedged device does.
  var hangOnNextLoad = false;
  Completer<Duration>? _hung;

  void releaseHungLoad() {
    _hung?.complete(const Duration(minutes: 3));
    _hung = null;
  }

  @override
  Future<Duration> load(String filePath, {AudioLoadMode? mode}) async {
    voiceFinished = false;
    if (hangOnNextLoad) {
      // Consumed, so only the command it was set for hangs -- the queued one
      // behind it runs normally, which is the whole point of the test.
      hangOnNextLoad = false;
      _hung = Completer<Duration>();
      return _hung!.future;
    }
    // A real load is not instant, and the gap is where two overlapping
    // commands used to interleave.
    await Future<void>.delayed(Duration.zero);
    lastLoadedPath = filePath;
    return const Duration(minutes: 3);
  }

  @override
  Future<void> stop() async {
    voiceFinished = false;
    status = PlaybackStatus.idle;
  }

  @override
  Stream<void> get onCompleted => _completed.stream;

  @override
  bool get isInitialized => true;
  @override
  Object? get lastError => null;
  @override
  String? get loadedPath => null;
  Duration _position = Duration.zero;
  @override
  Duration get position => _position;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  double get volume => 0.7;
  @override
  double get speed => 1;
  @override
  EqualizerSettings get equalizer => EqualizerSettings.flat;
  @override
  bool get spectrumEnabled => false;
  @override
  AudioOutputDevice? get currentOutputDevice => null;

  @override
  Future<void> initialize() async {}
  @override
  Future<void> shutdown() async {}
  @override
  void seek(Duration position) => _position = position;
  @override
  void setVolume(double value) {}
  @override
  void fadeVolume(double value, Duration duration) {}
  @override
  void setSpeed(double value) {}
  @override
  void setGainOffset(double db) {}
  @override
  void setEqualizer(EqualizerSettings settings) {}
  @override
  SpectrumFrame? readSpectrum() => null;
  @override
  List<AudioOutputDevice> outputDevices() => const [];
  @override
  Future<void> setOutputDevice(AudioOutputDevice? device) async {}
  @override
  void setSpectrumEnabled(bool enabled) {}
}

void main() {
  late MarmeladeDatabase db;
  late _EndingEngine engine;
  late _WatchedQueue queue;
  late ProviderContainer container;

  /// A container around a player of its own, over the same database.
  ///
  /// [refreshDelay] is nothing by default, so a test about what the queue shows
  /// after an edit waits for the reads and not for a timer.
  ProviderContainer containerAround(
    QueueRepository queue, {
    Duration refreshDelay = Duration.zero,
  }) {
    return ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playbackEngineProvider.overrideWithValue(engine),
        playerProvider.overrideWith(
          () => PlayerController(
            engine: engine,
            queueRepository: queue,
            libraryRepository: LibraryRepository(db),
            db: db,
            // Short, so the test that proves a wedged command cannot hold the
            // queue does not cost the suite the ten seconds the app allows.
            commandTimeout: const Duration(milliseconds: 300),
            refreshDelay: refreshDelay,
          ),
        ),
      ],
    );
  }

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    engine = _EndingEngine();
    queue = _WatchedQueue(db);
    container = containerAround(queue);
  });

  tearDown(() async {
    container.dispose();
    await engine.dispose();
    await db.close();
  });

  /// A track with a media file, so it is playable.
  Future<int> playableTrack(String title) async {
    final folderId = await db.into(db.libraryFolders).insert(
          LibraryFoldersCompanion.insert(path: 'C:/music-$title'),
        );
    final trackId = await db.into(db.tracks).insert(
          TracksCompanion.insert(title: title, nameKey: title.toLowerCase()),
        );
    await db.into(db.mediaFiles).insert(
          MediaFilesCompanion.insert(
            folderId: folderId,
            relativePath: '$title.flac',
            fileName: '$title.flac',
            extension: 'flac',
            sizeBytes: 1000,
            modifiedAt: DateTime.now().toUtc(),
            quickKey: Value('quick-$title'),
            trackId: Value(trackId),
            // Files default to pendingScan, and only a present file is
            // playable.
            status: const Value(FileStatus.present),
          ),
        );
    return trackId;
  }

  /// Choosing a song while one is ending.
  ///
  /// Reported from real listening: clicking a song in an album that was
  /// already playing sometimes started a neighbouring one instead, while the
  /// title on screen was the song that had been clicked. Both halves come
  /// from the same place -- a track ending and a click landing together, each
  /// reading and writing the same index across several awaits.
  group('a click landing as a track ends', () {
    test('plays what was clicked, not where the advance was going', () async {
      final one = await playableTrack('One');
      final two = await playableTrack('Two');
      final three = await playableTrack('Three');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one, two, three]);

      // The track ends, and in the same beat a song further down is clicked.
      // The advance would go to Two; the person asked for Three.
      engine.finishTrack();
      await controller.playAll([one, two, three], startIndex: 2);
      await pumpEventQueue();

      expect(container.read(playerProvider).current?.trackId, three);
      expect(container.read(playerProvider).currentIndex, 2);
      expect(container.read(playerProvider).isPlaying, isTrue);
    });

    test('what is playing and what is named are the same song', () async {
      // The tell in the report: the right title over the wrong audio. Two
      // overlapping loads each set the snapshot after their own await, so the
      // last to finish named a track the engine was not playing.
      final one = await playableTrack('One');
      final two = await playableTrack('Two');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one, two]);

      engine.finishTrack();
      await controller.playAll([one, two], startIndex: 1);
      await pumpEventQueue();

      final snapshot = container.read(playerProvider);
      expect(snapshot.current?.trackId, snapshot.queue[snapshot.currentIndex].trackId);
      // The half that was audible: the file the engine holds has to be the
      // one the snapshot is naming.
      expect(engine.lastLoadedPath, snapshot.current?.filePath);
    });

    test('still advances on its own when nobody interrupts', () async {
      // The guard must not cost the ordinary case: an album left alone has to
      // keep playing through.
      final one = await playableTrack('One');
      final two = await playableTrack('Two');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one, two]);

      engine.finishTrack();
      await pumpEventQueue();

      expect(container.read(playerProvider).currentIndex, 1);
      expect(container.read(playerProvider).current?.trackId, two);
    });
  });

  /// One stuck command must not take the player with it.
  ///
  /// Track changes run one at a time, which fixed a real bug and introduced
  /// the risk of another: a load that never returns would hold every later
  /// command behind it, and the first thing anybody would notice is the media
  /// keys going dead.
  group('a command that never finishes', () {
    test('lets the next one through, and the player still answers', () async {
      final one = await playableTrack('One');
      final two = await playableTrack('Two');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one, two]);

      // A load that hangs, the way a wedged audio device would.
      engine.hangOnNextLoad = true;
      final stuck = controller.playAt(1);

      // The command behind it, which must not wait forever. The controller
      // under test is built with a 300ms budget, so this returns quickly
      // rather than after the ten seconds the app allows.
      await controller.playAt(0).timeout(const Duration(seconds: 5));

      expect(container.read(playerProvider).currentIndex, 0);
      expect(container.read(playerProvider).isPlaying, isTrue);
      engine.releaseHungLoad();
      await stuck;
    });
  });

  test('the song made ready is the one that comes next, also after a change', () async {
    final ids = [for (final title in ['One', 'Two', 'Three']) await playableTrack(title)];
    final controller = container.read(playerProvider.notifier);
    Future<List<String>> ready() async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return engine.prepared;
    }

    await controller.playAll(ids);
    // And the one after it, for whoever skips twice.
    expect(await ready(), ['Two.flac', 'Three.flac']);

    final second = container.read(playerProvider).queue[1];
    await controller.removeFromQueue(second.itemId);
    expect(await ready(), ['Three.flac']);

    // The last one is followed by nothing, until the queue goes round.
    await controller.next();
    expect(await ready(), isEmpty);
    controller.setRepeat(QueueRepeat.all);
    expect(await ready(), ['One.flac']);

    await controller.playAll(ids);
    await controller.shuffleQueue();
    final order = container.read(playerProvider).queue;
    expect(await ready(), ['${order[1].title}.flac', '${order[2].title}.flac']);
  });

  test('skipping does not wait for the database', () async {
    final ids = [for (final title in ['One', 'Two', 'Three']) await playableTrack(title)];
    final controller = container.read(playerProvider.notifier);
    await controller.playAll(ids);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Something long has the database to itself, like a scan of the library.
    final busy = Completer<void>();
    final working = db.transaction(() => busy.future);
    await controller.next();
    expect(container.read(playerProvider).current?.trackId, ids[1]);
    expect(engine.lastLoadedPath, endsWith('Two.flac'));

    busy.complete();
    await working;
    await pumpEventQueue();
    expect(await db.select(db.playHistory).get(), hasLength(1));
  });

  test('a song made ready is looked up again once it was edited', () async {
    final ids = [for (final title in ['One', 'Two']) await playableTrack(title)];
    final controller = container.read(playerProvider.notifier);
    await controller.playAll(ids);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    await (db.update(db.tracks)..where((t) => t.id.equals(ids[1])))
        .write(const TracksCompanion(title: Value('Deux')));
    await controller.next();
    expect(container.read(playerProvider).current?.title, 'Deux');
  });

  group('shuffle', () {
    late List<int> ids;
    late PlayerController controller;
    PlayerSnapshot now() => container.read(playerProvider);
    List<int> order() => [for (final e in now().queue) e.trackId];
    Future<List<int>> saved() async =>
        [for (final e in await QueueRepository(db).load()) e.trackId];

    setUp(() async {
      ids = [for (var i = 0; i < 12; i++) await playableTrack('Song $i')];
      controller = container.read(playerProvider.notifier);
    });

    test('a shuffled list starts with any of its songs', () async {
      final firsts = <int?>{};
      for (var i = 0; i < 12; i++) {
        final played = engine.playCalls;
        await controller.playAll(ids, shuffled: true);
        expect(engine.playCalls, played + 1);
        expect(now().current?.trackId, order().first);
        expect(now().isShuffled, isTrue);
        expect(order().toSet(), ids.toSet());
        expect(await saved(), order());
        firsts.add(now().current?.trackId);
      }
      expect(firsts.length, greaterThan(1));

      await controller.unshuffleQueue();
      expect(order(), ids);
      expect(now().currentEntry?.trackId, now().current?.trackId);
    });

    test('shows at once, and leaves the playing song alone', () async {
      await controller.playAll(ids, startIndex: 3);
      final loads = queue.loads;

      final saving = controller.shuffleQueue();
      expect(now().isShuffled, isTrue);
      expect(order(), isNot(ids));
      expect(now().currentIndex, 3);
      expect(now().currentEntry?.trackId, ids[3]);

      await saving;
      expect(engine.playCalls, 1);
      expect(await saved(), order());
      // Nothing was read back for it.
      expect(queue.loads, loads);
    });

    test('quick taps end the way the last one says', () async {
      await controller.playAll(ids, startIndex: 3);
      for (final taps in [2, 3, 4, 5]) {
        final before = now().isShuffled;
        await Future.wait([for (var i = 0; i < taps; i++) controller.toggleShuffle()]);
        expect(now().isShuffled, taps.isOdd ? !before : before);
        expect(await saved(), order());
        expect(await queue.isShuffled(), now().isShuffled);
        if (!now().isShuffled) expect(order(), ids);
        expect(now().currentEntry?.trackId, ids[3]);
      }
    });

    test('pressed while songs are being added, keeps them and the order', () async {
      await controller.playAll(ids.sublist(0, 8), startIndex: 3);
      final gate = queue.hold = Completer<void>();
      final adding = controller.addToQueue(ids.sublist(8));
      while (!queue.holding) {
        await Future<void>.delayed(Duration.zero);
      }
      final saving = controller.toggleShuffle();
      gate.complete();
      await Future.wait([adding, saving]);

      expect(now().isShuffled, isTrue);
      expect(order().toSet(), ids.toSet());
      expect(order(), isNot(ids));
      expect(await saved(), order());
      expect(now().currentEntry?.trackId, ids[3]);
      await controller.toggleShuffle();
      expect(order(), ids);
    });

    test('pressed while a song opens, keeps the playhead on that song', () async {
      await controller.playAll(ids, startIndex: 3);
      engine.hangOnNextLoad = true;
      final opening = controller.playAt(6);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await controller.toggleShuffle();
      engine.releaseHungLoad();
      await opening;

      expect(now().current?.trackId, ids[6]);
      expect(now().currentEntry?.trackId, ids[6]);
      expect(now().currentIndex, 6);
    });

    test('a song played next is next, also right after a shuffle', () async {
      await controller.playAll(ids.sublist(0, 11));
      unawaited(controller.toggleShuffle());
      await controller.playNext([ids[11]]);
      expect(now().next?.trackId, ids[11]);
      expect(await saved(), order());
    });
  });

  test('a song that takes a while to open is named while it does', () async {
    final one = await playableTrack('One');
    final two = await playableTrack('Two');
    final controller = container.read(playerProvider.notifier);
    await controller.playAll([one, two]);
    final played = engine.playCalls;

    engine.hangOnNextLoad = true;
    final opening = controller.playAt(1);
    await Future<void>.delayed(PlayerController.slowLoad * 1.1);
    final player = container.read(playerProvider);
    expect(player.status, PlaybackStatus.loading);
    expect(player.current?.trackId, two);

    // There is nothing to play or pause yet.
    await controller.togglePlayPause();
    expect(engine.playCalls, played);

    engine.releaseHungLoad();
    await opening;
    expect(container.read(playerProvider).isPlaying, isTrue);
  });

  group('the end of the queue', () {
    test('finishing the last track leaves the player not playing', () async {
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([await playableTrack('Only')]);
      expect(container.read(playerProvider).isPlaying, isTrue);

      engine.finishTrack();
      // Let the completion event travel and the handler finish.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      // The bug this covers: an engine call throwing here stranded the snapshot
      // at "playing", so the bar kept showing a pause button.
      expect(container.read(playerProvider).isPlaying, isFalse);
      expect(
        container.read(playerProvider).status,
        PlaybackStatus.completed,
      );
    });

    test('pressing play after the queue ends starts again, not pauses',
        () async {
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([await playableTrack('Only')]);
      engine.finishTrack();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final pausesBefore = engine.pauseCalls;
      // This is the tap that threw SoLoudSoundHandleNotFoundCppException.
      await controller.togglePlayPause();

      expect(engine.pauseCalls, pausesBefore,
          reason: 'a finished voice must not be paused');
      expect(engine.playCalls, greaterThan(1));
      expect(container.read(playerProvider).isPlaying, isTrue);
    });

    test('a queue of two advances rather than stopping', () async {
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([
        await playableTrack('First'),
        await playableTrack('Second'),
      ]);
      expect(container.read(playerProvider).currentIndex, 0);

      engine.finishTrack();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(playerProvider).currentIndex, 1);
      expect(container.read(playerProvider).isPlaying, isTrue);
    });

    test('repeating the queue wraps to the start', () async {
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([await playableTrack('Only')]);
      controller.setRepeat(QueueRepeat.all);

      engine.finishTrack();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(playerProvider).currentIndex, 0);
      expect(container.read(playerProvider).isPlaying, isTrue);
    });
  });

  group('a track with no file to play', () {
    /// A track with no `media_files` row at all -- the reader's own report
    /// this covers: the button did nothing and nothing said why.
    Future<int> unplayableTrack(String title) async {
      return db.into(db.tracks).insert(
            TracksCompanion.insert(title: title, nameKey: title.toLowerCase()),
          );
    }

    test('sets an error rather than leaving the snapshot unchanged',
        () async {
      final missing = await unplayableTrack('Ghost');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([missing]);

      final snapshot = container.read(playerProvider);
      expect(snapshot.status, PlaybackStatus.error);
      expect(snapshot.errorMessage, contains('Ghost'));
      expect(engine.playCalls, 0);
    });

    test('next lands on the error, and previous plays the track behind it',
        () async {
      final one = await playableTrack('One');
      final missing = await unplayableTrack('Ghost');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one, missing]);
      expect(container.read(playerProvider).status, PlaybackStatus.playing);

      await controller.next();
      expect(container.read(playerProvider).status, PlaybackStatus.error);
      expect(container.read(playerProvider).currentIndex, 1);

      // Stepping back from the error must not silently stay put: it should
      // reach the track behind it, which does play.
      await controller.previous();
      expect(container.read(playerProvider).status, PlaybackStatus.playing);
      expect(container.read(playerProvider).current?.trackId, one);
    });
  });

  group('the seek bar', () {
    test('a seek made while paused updates the position right away',
        () async {
      // The report this covers: dragging the seek bar to set up where to
      // resume, releasing, and the bar snapping right back -- because the
      // position stream only polls while playing, so a seek made while
      // paused had nothing to make an already-open bar notice it.
      final one = await playableTrack('One');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one]);
      await controller.pause();

      // A live subscription established before the seek, the same as the
      // seek bar's own ref.watch -- and, paused, with nothing polling it.
      final seen = <Duration>[];
      container.listen(
        playbackPositionProvider,
        (_, next) {
          final value = next.value;
          if (value != null) seen.add(value);
        },
        fireImmediately: true,
      );
      await pumpEventQueue();

      controller.seek(const Duration(seconds: 42));
      await pumpEventQueue();

      expect(seen.last, const Duration(seconds: 42));
    });

    test('a restart-to-zero (repeat one, previous) also updates it',
        () async {
      final one = await playableTrack('One');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one]);
      engine.seek(const Duration(seconds: 90));
      await controller.pause();

      final seen = <Duration>[];
      container.listen(
        playbackPositionProvider,
        (_, next) {
          final value = next.value;
          if (value != null) seen.add(value);
        },
        fireImmediately: true,
      );
      await pumpEventQueue();

      // Within the restart threshold check inside _previous: past three
      // seconds in restarts the current track rather than moving back a
      // queue slot -- either way it is a seek to zero the bar has to show.
      await controller.previous();
      await pumpEventQueue();

      expect(seen.last, Duration.zero);
    });
  });

  group('resuming after a restart', () {
    test(
        'pressing play after a restart resumes at the item that was '
        'actually playing, not the top of the queue', () async {
      final one = await playableTrack('One');
      final two = await playableTrack('Two');
      final three = await playableTrack('Three');
      final controller = container.read(playerProvider.notifier);
      await controller.playAll([one, two, three]);
      await controller.playAt(2);
      expect(controller.state.current?.title, 'Three');

      // A fresh container reading the same (persisted) database, the way a
      // relaunched app would: the queue survives, but nothing has been
      // loaded into the engine yet.
      final restartEngine = _EndingEngine();
      final restartContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(restartEngine),
          playerProvider.overrideWith(
            () => PlayerController(
              engine: restartEngine,
              queueRepository: QueueRepository(db),
              libraryRepository: LibraryRepository(db),
              db: db,
            ),
          ),
        ],
      );
      addTearDown(() async {
        restartContainer.dispose();
        await restartEngine.dispose();
      });

      final restarted = restartContainer.read(playerProvider.notifier);
      await restarted.togglePlayPause();

      expect(restarted.state.current?.title, 'Three');
    });
  });

  /// What the queue and the player say about a track follows the library.
  ///
  /// Reported from real listening: correcting a track's title did not reach the
  /// play queue at all, and reached the Now Playing page only once the track
  /// next started. The queue and the playing track are read from the database
  /// once and kept, and nothing told them that the track had changed under
  /// them.
  group('a track edited while it is queued or playing', () {
    late EditRepository edit;

    setUp(() {
      edit = EditRepository(
        db: db,
        searchIndexer: SearchIndexer(db),
        artStore: ArtStore(Directory.systemTemp),
      );
    });

    PlayerSnapshot shown() => container.read(playerProvider);

    /// Waits for [done] while the player's timer and its reads take their turns.
    Future<void> until(bool Function() done) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!done()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('the player never noticed the edit');
        }
        await pumpEventQueue(times: 10);
      }
    }

    Future<int> artist(String name) => db.into(db.artists).insert(
          ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase()),
        );

    Future<void> credit(int trackId, int artistId) =>
        db.into(db.trackCredits).insert(
              TrackCreditsCompanion.insert(trackId: trackId, artistId: artistId),
            );

    Future<int> albumNamed(String title) => db.into(db.albums).insert(
          AlbumsCompanion.insert(title: title, nameKey: title.toLowerCase()),
        );

    Future<void> onAlbum(int trackId, int albumId) =>
        (db.update(db.tracks)..where((t) => t.id.equals(trackId)))
            .write(TracksCompanion(albumId: Value(albumId)));

    Future<int> image(String path) => db.into(db.images).insert(
          ImagesCompanion.insert(
            sha256: path,
            storedPath: path,
            mimeType: 'image/jpeg',
            byteSize: 10,
            kind: ImageKind.userProvided,
          ),
        );

    group('shows the change', () {
      test('a corrected title shows in the queue', () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        await container.read(playerProvider.notifier).playAll([one, two]);

        await edit.saveTrack(two, title: 'Deux');
        await until(() => shown().queue[1].title == 'Deux');

        expect(shown().queue.map((e) => e.title), ['One', 'Deux']);
      });

      test('and on the track that is playing, without touching the audio',
          () async {
        final one = await playableTrack('One');
        await container.read(playerProvider.notifier).playAll([one]);
        final before = shown().current!;
        final loaded = engine.lastLoadedPath;
        final plays = engine.playCalls;

        // A better copy turns up while the first is playing, so a fresh look
        // at the track would now pick a different file. A title is no reason
        // to start playing it: what is described is what is loaded.
        final folder = await db.into(db.libraryFolders).insert(
              LibraryFoldersCompanion.insert(path: 'C:/better'),
            );
        await db.into(db.mediaFiles).insert(
              MediaFilesCompanion.insert(
                folderId: folder,
                relativePath: 'One.flac',
                fileName: 'One.flac',
                extension: 'flac',
                sizeBytes: 5000,
                modifiedAt: DateTime.now().toUtc(),
                quickKey: const Value('quick-better'),
                trackId: Value(one),
                status: const Value(FileStatus.present),
                lossless: const Value(true),
                codec: const Value('flac'),
                bitrate: const Value(900000),
                sampleRate: const Value(96000),
                replayGainDb: const Value(-3.0),
                durationMs: const Value(240000),
              ),
            );

        await edit.saveTrack(one, title: 'Uno');
        await until(() => shown().current?.title == 'Uno');

        expect(shown().queue.single.title, 'Uno');
        // The engine is playing a file, not a title: nothing about it changed.
        final after = shown().current!;
        expect(after.filePath, before.filePath);
        expect(after.durationMs, before.durationMs);
        expect(after.codec, before.codec);
        expect(after.bitrate, before.bitrate);
        expect(after.sampleRate, before.sampleRate);
        expect(after.replayGainDb, before.replayGainDb);
        expect(after.lossless, before.lossless);
        expect(engine.lastLoadedPath, loaded);
        expect(engine.playCalls, plays);
        expect(shown().isPlaying, isTrue);
      });

      test('and the artists, when one of them is renamed', () async {
        final one = await playableTrack('One');
        final ann = await artist('Ann');
        await credit(one, ann);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.artistLine, 'Ann');

        await edit.saveArtist(ann, name: 'Anne');
        await until(() => shown().current?.artistLine == 'Anne');

        expect(shown().queue.single.artistLine, 'Anne');
      });

      test('and the artists, when the credits are replaced', () async {
        final one = await playableTrack('One');
        final ann = await artist('Ann');
        final bob = await artist('Bob');
        await credit(one, ann);
        await container.read(playerProvider.notifier).playAll([one]);

        await edit.setTrackCredits(one, [
          (artistId: bob, role: CreditRole.mainArtist, creditedAs: null),
        ]);
        await until(() => shown().current?.artistLine == 'Bob');

        expect(shown().queue.single.artistLine, 'Bob');
      });

      test('and the artists, when a credit is written and nothing else is',
          () async {
        // What a scan does: the credits change and the track row is not
        // touched, so the credits are the only thing there is to notice.
        final one = await playableTrack('One');
        final ann = await artist('Ann');
        final bob = await artist('Bob');
        await credit(one, ann);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.artistLine, 'Ann');

        await credit(one, bob);
        await until(() => shown().current?.artistLine == 'Ann, Bob');

        expect(shown().queue.single.artistLine, 'Ann, Bob');
      });

      test('and the album, when it is renamed', () async {
        final one = await playableTrack('One');
        final album = await albumNamed('Before');
        await onAlbum(one, album);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.albumTitle, 'Before');

        await edit.saveAlbum(album, title: 'After');
        await until(() => shown().current?.albumTitle == 'After');

        expect(shown().queue.single.albumTitle, 'After');
      });

      test('and which album it is on, when it is moved to another', () async {
        final one = await playableTrack('One');
        final first = await albumNamed('First');
        final second = await albumNamed('Second');
        await onAlbum(one, first);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.albumId, first);

        await onAlbum(one, second);
        await until(() => shown().current?.albumId == second);

        // The page links to the album by this id, so the title alone is not
        // enough: it would read "Second" and open "First".
        expect(shown().current?.albumTitle, 'Second');
        expect(shown().queue.single.albumTitle, 'Second');
      });

      test('and which album it is on, even when both are called the same',
          () async {
        final one = await playableTrack('One');
        final first = await albumNamed('Greatest Hits');
        final second = await albumNamed('Greatest Hits');
        await onAlbum(one, first);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.albumId, first);

        // Nothing the person reads changes -- only where the link goes.
        await onAlbum(one, second);
        await until(() => shown().current?.albumId == second);

        expect(shown().current?.albumTitle, 'Greatest Hits');
      });

      test('and its length, when a scan learns it', () async {
        final one = await playableTrack('One');
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().queue.single.durationMs, 0);

        await (db.update(db.tracks)..where((t) => t.id.equals(one)))
            .write(const TracksCompanion(durationMs: Value(215000)));
        await until(() => shown().queue.single.durationMs == 215000);
      });

      test('and the picture, when one is set', () async {
        final one = await playableTrack('One');
        final album = await albumNamed('Covered');
        await onAlbum(one, album);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.imagePath, isNull);

        final cover = await image('cover.jpg');
        // Let the new image row be noticed on its own, so that pointing the
        // album at it is a change the player has to notice in its own right and
        // not one that happened to ride along with the first.
        await pumpEventQueue(times: 30);
        expect(shown().current?.imagePath, isNull);

        await (db.update(db.albums)..where((a) => a.id.equals(album)))
            .write(AlbumsCompanion(imageId: Value(cover)));
        await until(() => shown().current?.imagePath == 'cover.jpg');

        expect(shown().queue.single.imagePath, 'cover.jpg');
      });

      test('and the picture, when the file behind it is replaced', () async {
        final one = await playableTrack('One');
        final album = await albumNamed('Covered');
        final cover = await image('old.jpg');
        await (db.update(db.albums)..where((a) => a.id.equals(album)))
            .write(AlbumsCompanion(imageId: Value(cover)));
        await onAlbum(one, album);
        await container.read(playerProvider.notifier).playAll([one]);
        expect(shown().current?.imagePath, 'old.jpg');

        // Only the image row changes: the album still points at the same one.
        await (db.update(db.images)..where((i) => i.id.equals(cover)))
            .write(const ImagesCompanion(storedPath: Value('new.jpg')));
        await until(() => shown().current?.imagePath == 'new.jpg');

        expect(shown().queue.single.imagePath, 'new.jpg');
      });

      test('and a file that goes missing, which greys its entry', () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        await container.read(playerProvider.notifier).playAll([one, two]);
        expect(shown().queue.any((e) => e.isMissing), isFalse);

        await (db.update(db.mediaFiles)..where((m) => m.trackId.equals(two)))
            .write(const MediaFilesCompanion(status: Value(FileStatus.missing)));
        await until(() => shown().queue[1].isMissing);

        expect(shown().queue[0].isMissing, isFalse);
      });
    });

    test('a song that is on another device is passed over', () async {
      final ids = [for (final name in ['One', 'Two', 'Three', 'Four']) await playableTrack(name)];
      for (final id in [ids[0], ids[2]]) {
        await (db.update(db.mediaFiles)..where((m) => m.trackId.equals(id)))
            .write(const MediaFilesCompanion(status: Value(FileStatus.away)));
      }
      final controller = container.read(playerProvider.notifier);
      await controller.playAll(ids);
      expect(shown().current?.trackId, ids[1]);
      expect(shown().next?.trackId, ids[3]);
      await controller.next();
      expect(shown().current?.trackId, ids[3]);
      expect(shown().next, isNull);
      await controller.previous();
      expect(shown().current?.trackId, ids[1]);
    });

    group('and leaves alone', () {
      test('the order, the playhead and what is playing', () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        final three = await playableTrack('Three');
        final controller = container.read(playerProvider.notifier);
        await controller.playAll([one, two, three], startIndex: 1);
        final before = shown();

        await edit.saveTrack(three, title: 'Trois');
        await until(() => shown().queue[2].title == 'Trois');

        final after = shown();
        expect(after.queue.map((e) => e.itemId),
            before.queue.map((e) => e.itemId));
        expect(after.queue.map((e) => e.position),
            before.queue.map((e) => e.position));
        expect(after.currentIndex, 1);
        expect(after.current?.trackId, two);
        expect(after.isPlaying, isTrue);
      });

      test('a reorder that lands while it is reading, rather than undoing it',
          () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        final three = await playableTrack('Three');
        final controller = container.read(playerProvider.notifier);
        await controller.playAll([one, two, three]);
        final ids = [for (final e in shown().queue) e.itemId];

        // A read that has looked at the queue as it is now -- One, Two, Three,
        // each called what it is called now -- and then stalls.
        final stall = Completer<void>();
        queue.hold = stall;
        await edit.saveTrack(one, title: 'One');
        await until(() => queue.holding);

        // Meanwhile a title is corrected and the last song is dragged to the
        // front. The drag reloads the queue the way every change to it does,
        // and that reload already carries the new title.
        await edit.saveTrack(two, title: 'Deux');
        await controller.moveInQueue(ids[2], beforeItemId: ids[0]);
        expect(shown().queue.map((e) => e.itemId), [ids[2], ids[0], ids[1]]);
        await pumpEventQueue(times: 30);

        // The stalled read comes back with the old order and the old title. Its
        // title is worth having only until the read that the correction started
        // has had its turn; its order is worth nothing at all.
        stall.complete();
        await until(() => shown().queue.any((e) => e.title == 'Deux'));
        await pumpEventQueue(times: 50);

        expect(shown().queue.map((e) => e.itemId), [ids[2], ids[0], ids[1]]);
        expect(shown().queue.map((e) => e.title), ['Three', 'One', 'Deux']);
      });

      test('and the places its entries hold, which a reorder just gave them',
          () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        final three = await playableTrack('Three');
        final controller = container.read(playerProvider.notifier);
        await controller.playAll([one, two, three]);
        final ids = [for (final e in shown().queue) e.itemId];

        final stall = Completer<void>();
        queue.hold = stall;
        await edit.saveTrack(one, title: 'One');
        await until(() => queue.holding);

        // A change the database does not announce, so that nothing reads again
        // once the stalled read is done and whatever it leaves behind stays. It
        // is to the song that is about to move: that is the entry whose place
        // the stalled read has wrong.
        await db.customStatement(
          "UPDATE tracks SET title = 'Trois' WHERE id = $three",
        );
        await controller.moveInQueue(ids[2], beforeItemId: ids[0]);
        final moved = [for (final e in shown().queue) (e.itemId, e.position)];

        stall.complete();
        await pumpEventQueue(times: 50);

        // The stalled read disagreed about that title, so it did put something
        // on screen -- and it left the order and the positions as the drag made
        // them. A later "play next" inserts relative to these.
        expect([for (final e in shown().queue) (e.itemId, e.position)], moved);
      });

      test('an entry whose row now points at another track', () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        await container.read(playerProvider.notifier).playAll([one, two]);
        final second = shown().queue[1];
        final base = queue.loads;

        // What a merge of two tracks does to the queue's own rows. Whatever
        // does it reloads the queue; a title refresh is not the one to decide
        // that the entry is now somebody else.
        await (db.update(db.queueItems)
              ..where((q) => q.id.equals(second.itemId)))
            .write(QueueItemsCompanion(trackId: Value(one)));
        await edit.saveTrack(two, title: 'Deux');
        await until(() => queue.loads > base);
        await pumpEventQueue(times: 30);

        expect(shown().queue[1].trackId, two);
        expect(shown().queue[1].title, 'Two');
      });
    });

    group('reads the queue', () {
      test('again when a change lands while it is reading', () async {
        final one = await playableTrack('One');
        await container.read(playerProvider.notifier).playAll([one]);

        final stall = Completer<void>();
        queue.hold = stall;
        await edit.saveTrack(one, title: 'First');
        await until(() => queue.holding);

        // Written after that read looked, so what it is about to hand back is
        // already out of date. The timer fires, finds a read under way, and has
        // to remember it.
        await edit.saveTrack(one, title: 'Second');
        await pumpEventQueue(times: 30);
        stall.complete();

        await until(() => shown().queue.single.title == 'Second');
        // And stays that way once everything the stalled read set going has
        // finished: it must not be the old title coming back in behind it.
        await pumpEventQueue(times: 50);

        expect(shown().queue.single.title, 'Second');
        expect(shown().current?.title, 'Second');
      });

      test('once for a burst of edits, after the burst', () async {
        final one = await playableTrack('One');
        final watched = _WatchedQueue(db);
        final slow = containerAround(
          watched,
          refreshDelay: const Duration(milliseconds: 300),
        );
        try {
          await slow.read(playerProvider.notifier).playAll([one]);
          final base = watched.loads;

          // Saving a track is several writes in a row; a scan is thousands.
          for (var i = 0; i < 5; i++) {
            await edit.saveTrack(one, title: 'Take $i');
          }
          // Nothing is read while the burst could still be going on.
          await pumpEventQueue(times: 20);
          expect(watched.loads, base);

          await until(() => slow.read(playerProvider).current?.title == 'Take 4');
          // Long enough for a second read to show itself if there were one.
          await Future<void>.delayed(const Duration(milliseconds: 450));

          expect(watched.loads - base, 1);
        } finally {
          slow.dispose();
        }
      });

      test('not at all for a change to something no row is drawn from',
          () async {
        final one = await playableTrack('One');
        await container.read(playerProvider.notifier).playAll([one]);
        final base = queue.loads;

        await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(
              trackId: one,
              startedAt: DateTime.now().toUtc(),
            ));
        await pumpEventQueue(times: 50);

        expect(queue.loads, base);
      });

      test("and not a second time for the queue's own changes", () async {
        final one = await playableTrack('One');
        final two = await playableTrack('Two');
        final controller = container.read(playerProvider.notifier);
        await controller.playAll([one]);
        final base = queue.loads;

        // Reloads the queue itself, and that is the only read there should be.
        await controller.addToQueue([two]);
        await pumpEventQueue(times: 50);

        expect(queue.loads, base + 1);
        expect(shown().queue.length, 2);
      });

      test('not at all with nothing queued and nothing playing', () async {
        final one = await playableTrack('One');
        container.read(playerProvider);
        // The queue read back once as the player starts.
        await pumpEventQueue(times: 30);
        final base = queue.loads;

        await edit.saveTrack(one, title: 'Eins');
        await pumpEventQueue(times: 50);

        expect(queue.loads, base);
      });
    });

    group('and what is shown', () {
      test('is not replaced when nothing it shows has changed', () async {
        final one = await playableTrack('One');
        final other = await playableTrack('Other');
        await container.read(playerProvider.notifier).playAll([one]);
        final before = shown();
        final base = queue.loads;

        // A track that is not queued: the player reads, finds nothing to say,
        // and must not tell every widget watching it that something changed.
        await edit.saveTrack(other, title: 'Elsewhere');
        await until(() => queue.loads > base);
        await pumpEventQueue(times: 30);

        expect(identical(shown(), before), isTrue);
      });

      test('is left as it was when a read fails, and the next one works',
          () async {
        final one = await playableTrack('One');
        await container.read(playerProvider.notifier).playAll([one]);
        final base = queue.loads;

        queue.failNext = true;
        await edit.saveTrack(one, title: 'Lost');
        await until(() => queue.loads > base);
        await pumpEventQueue(times: 30);
        expect(shown().queue.single.title, 'One');

        await edit.saveTrack(one, title: 'Found');
        await until(() => shown().queue.single.title == 'Found');
        expect(shown().current?.title, 'Found');
      });
    });

    test('stops listening once the player is gone', () async {
      final one = await playableTrack('One');
      final watched = _WatchedQueue(db);
      final gone = containerAround(watched);
      await gone.read(playerProvider.notifier).playAll([one]);
      final base = watched.loads;

      gone.dispose();
      await edit.saveTrack(one, title: 'Too late');
      await pumpEventQueue(times: 50);

      expect(watched.loads, base);
    });
  });
}
