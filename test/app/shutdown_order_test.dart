import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/control_service.dart';

import '../support/silent_player.dart';

/// A database that writes down when it is closed.
class _RecordingDb extends MarmeladeDatabase {
  _RecordingDb(this.log) : super(NativeDatabase.memory());

  final List<String> log;

  @override
  Future<void> close() async {
    log.add('database closed');
    await super.close();
  }
}

/// The control API on the way out.
///
/// A client's request still running when the database closes fails on a
/// closed connection at best; the WAL incident is what "at worst" looks like.
/// So the server goes first, and the database must still be usable when it
/// has gone.
void main() {
  test('the control server is stopped before the database closes', () async {
    final log = <String>[];
    final db = _RecordingDb(log);
    await db.customSelect('SELECT 1').get();
    final folder = await Directory.systemTemp.createTemp('marmelade-shutdown-');
    final engine = SilentEngine();
    final services =
        AppServices(db: db, artStore: ArtStore(folder), engine: engine);
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(services.artStore),
      playbackEngineProvider.overrideWithValue(engine),
      playerProvider.overrideWith(services.createPlayer),
      controlDirectoryProvider
          .overrideWithValue(Directory('${folder.path}/control')),
      appVersionProvider.overrideWith((ref) async => '0.0.0-test'),
    ]);
    addTearDown(() async {
      container.dispose();
      await folder.delete(recursive: true);
    });

    // Switched on, as it would be from a previous session.
    await SettingsRepository(db).set(ControlKeys.enabled, true);
    final control = container.read(controlServiceProvider.notifier);
    await control.ready;
    final running = container.read(controlServiceProvider);
    expect(running.phase, ControlPhase.listening);
    final discovery = File(running.discoveryPath!);
    expect(await discovery.exists(), isTrue);

    // The same call main() makes when the window closes.
    await services.dispose(first: [
      (
        'the control server',
        () async {
          await control.shutdown();
          // Still open here: the server and its database watches are gone
          // while there is a database for them to have been reading.
          await db.customSelect('SELECT 1').get();
          log.add('control server stopped');
        },
      ),
    ]);

    expect(log, ['control server stopped', 'database closed']);
    expect(await discovery.exists(), isFalse,
        reason: 'no client is told to call a server that is gone');
    await expectLater(
      Socket.connect('127.0.0.1', running.port!),
      throwsA(isA<SocketException>()),
      reason: 'nothing listens any more',
    );
  });
}
