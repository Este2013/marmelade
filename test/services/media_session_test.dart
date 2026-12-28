import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/queue_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/audio/media_session.dart';
import 'package:marmelade/services/audio/playback_engine.dart';
import 'package:marmelade/services/audio/player_controller.dart';

import '../support/silent_player.dart';

class _Engine extends SilentEngine {
  @override
  Duration position = Duration.zero;

  @override
  void seek(Duration target) => position = target;
}

/// A player whose state the test sets, and which notes what it is asked.
class _Player extends PlayerController {
  _Player(MarmeladeDatabase db, PlaybackEngine engine)
      : super(engine: engine, queueRepository: QueueRepository(db), libraryRepository: LibraryRepository(db), db: db);

  final asked = <String>[];

  @override
  PlayerSnapshot build() => const PlayerSnapshot();

  void become(PlayerSnapshot next) => state = next;

  @override
  Future<void> resume() async => asked.add('resume');
  @override
  Future<void> pause() async => asked.add('pause');
  @override
  Future<void> next({bool userInitiated = true}) async => asked.add('next');
  @override
  Future<void> previous({Duration restartThreshold = const Duration(seconds: 3)}) async => asked.add('previous');
}

const _song = PlayableTrack(
  trackId: 1,
  filePath: '/music/a.flac',
  title: 'Tokyo Mannequin',
  artistLine: 'PinocchioP',
  durationMs: 180000,
  albumTitle: 'Antenna',
  imagePath: 'ab/cover.jpg',
);

const _playing = PlayerSnapshot(status: PlaybackStatus.playing, current: _song, currentIndex: 0, duration: Duration(minutes: 3));

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;

  late MarmeladeDatabase db;
  late _Engine engine;
  late _Player player;
  late ProviderContainer container;
  final sent = <MethodCall>[];

  setUp(() {
    sent.clear();
    db = MarmeladeDatabase.memory();
    engine = _Engine();
    player = _Player(db, engine);
    container = ProviderContainer(
      overrides: [
        playbackEngineProvider.overrideWithValue(engine),
        playerProvider.overrideWith(() => player),
        artStoreProvider.overrideWithValue(ArtStore(Directory('art'))),
      ],
    );
    messenger.setMockMethodCallHandler(MediaSessionBridge.channel, (call) async {
      sent.add(call);
      return null;
    });
    MediaSessionBridge(container).start();
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(MediaSessionBridge.channel, null);
    container.dispose();
    await db.close();
  });

  Future<void> ask(String command, [Object? argument]) => messenger.handlePlatformMessage(
        MediaSessionBridge.channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(command, argument)),
        (_) {},
      );

  Map<Object?, Object?> last() => sent.last.arguments as Map<Object?, Object?>;

  test('says what is playing, and where in it', () async {
    engine.position = const Duration(seconds: 12);
    player.become(_playing);
    await container.pump();

    expect(sent.single.method, 'update');
    expect(last(), containsPair('title', 'Tokyo Mannequin'));
    expect(last(), containsPair('artist', 'PinocchioP'));
    expect(last(), containsPair('album', 'Antenna'));
    expect(last(), containsPair('durationMs', 180000));
    expect(last(), containsPair('positionMs', 12000));
    expect(last(), containsPair('playing', true));
    expect(last(), containsPair('canGoNext', false));
    expect(last()['artPath'], endsWith('cover.jpg'));
    expect(last()['artPath'], startsWith('art'));
  });

  test('says so when it pauses, but not when only the volume moves', () async {
    player.become(_playing);
    await container.pump();
    player.become(_playing.copyWith(volume: 0.2));
    await container.pump();
    expect(sent, hasLength(1));

    player.become(_playing.copyWith(status: PlaybackStatus.paused));
    await container.pump();
    expect(sent, hasLength(2));
    expect(last(), containsPair('playing', false));
  });

  test('a jump in the song is passed on', () async {
    player.become(_playing);
    await container.pump();
    player.seek(const Duration(seconds: 90));
    await container.pump();
    expect(sent, hasLength(2));
    expect(last(), containsPair('positionMs', 90000));
  });

  test('clears once nothing is loaded, and only then', () async {
    player.become(const PlayerSnapshot(volume: 0.3));
    await container.pump();
    expect(sent, isEmpty);

    player.become(_playing);
    await container.pump();
    player.become(const PlayerSnapshot());
    await container.pump();
    expect(sent.last.method, 'clear');
  });

  test('does what the system asks', () async {
    player.become(_playing);
    for (final command in ['play', 'pause', 'next', 'previous']) {
      await ask(command);
    }
    await ask('seek', 45000);
    expect(player.asked, ['resume', 'pause', 'next', 'previous']);
    expect(engine.position, const Duration(seconds: 45));
  });
}
