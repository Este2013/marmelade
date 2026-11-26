import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/queue_repository.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/audio/player_controller.dart';
import 'package:marmelade/services/control/control_service.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// The switch, the token and the policy: the app's side of the control API.
void main() {
  late MarmeladeDatabase db;
  late Directory folder;
  late ProviderContainer container;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    folder = await Directory.systemTemp.createTemp('marmelade-service-');
    final engine = SilentEngine();
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(ArtStore(folder)),
      playbackEngineProvider.overrideWithValue(engine),
      playerProvider.overrideWith(() => PlayerController(
            engine: engine,
            queueRepository: QueueRepository(db),
            libraryRepository: LibraryRepository(db),
            db: db,
          )),
      controlDirectoryProvider
          .overrideWithValue(Directory('${folder.path}/control')),
      appVersionProvider.overrideWith((ref) async => '0.0.0-test'),
    ]);
  });

  tearDown(() async {
    await container.read(controlServiceProvider.notifier).shutdown();
    container.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  ControlService service() => container.read(controlServiceProvider.notifier);
  ControlState state() => container.read(controlServiceProvider);
  SettingsRepository settings() => SettingsRepository(db);

  Future<Map<String, Object?>> discovery() async =>
      jsonDecode(await File(state().discoveryPath!).readAsString())
          as Map<String, Object?>;

  test('off by default; once on, playback and collections are allowed', () async {
    await service().ready;
    expect(state().loaded, isTrue);
    expect(state().enabled, isFalse);
    expect(state().phase, ControlPhase.off);
    expect(state().policyOf(PolicyTier.playback), TierPolicy.apply);
    expect(state().policyOf(PolicyTier.collections), TierPolicy.apply,
        reason: "playlists, tags and favourites are the person's own");
    for (final tier in PolicyTier.values.where((t) => t != PolicyTier.playback && t != PolicyTier.collections)) {
      expect(state().policyOf(tier), TierPolicy.off, reason: tier.name);
    }
    expect(Directory('${folder.path}/control').existsSync(), isFalse,
        reason: 'nothing is written while it is off');
  });

  test('switching on starts it, makes a token, and is remembered', () async {
    await service().setEnabled(true);
    expect(state().phase, ControlPhase.listening);
    expect(state().port, greaterThan(0));
    expect(state().token, hasLength(greaterThanOrEqualTo(40)));
    expect(await settings().get(ControlKeys.enabled, false), isTrue);
    expect(await settings().get(ControlKeys.token, ''), state().token);
    expect(await settings().get(ControlKeys.lastPort, 0), state().port);

    final file = await discovery();
    expect(file['port'], state().port);
    expect(file['token'], state().token);
    expect(p(state().discoveryPath!), endsWith('debug.json'),
        reason: 'tests run as a debug build');

    await service().setEnabled(false);
    expect(state().phase, ControlPhase.off);
    expect(File(state().discoveryPath!).existsSync(), isFalse);
    expect(await settings().get(ControlKeys.enabled, true), isFalse);
  });

  test('a new token reaches the discovery file and the next request', () async {
    await service().setEnabled(true);
    final old = state().token;
    await service().regenerateToken();
    expect(state().token, isNot(old));
    expect((await discovery())['token'], state().token);
  });

  test('merge, split and delete can never be set to apply', () async {
    await service().ready;
    expect(
      () => service().setPolicy(PolicyTier.mergeSplitDelete, TierPolicy.apply),
      throwsArgumentError,
    );
    await service().setPolicy(PolicyTier.playback, TierPolicy.off);
    expect(state().policyOf(PolicyTier.playback), TierPolicy.off);
    expect(await settings().get(ControlKeys.policy(PolicyTier.playback), ''), 'off');
  });

  test('shutting down stops it but leaves the switch on for next time',
      () async {
    await service().setEnabled(true);
    await service().shutdown();
    expect(state().phase, ControlPhase.off);
    expect(await settings().get(ControlKeys.enabled, false), isTrue);
  });
}

String p(String path) => path.replaceAll(r'\', '/');
