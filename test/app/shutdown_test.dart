import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:path/path.dart' as p;

/// Closing the app down.
///
/// This has teeth because of what the alternative cost: `dispose()` was two
/// plain awaits, an audio device that never finished deinitialising meant the
/// database was never closed, the window then never closed either -- the app
/// "would not close" -- and killing it left the write-ahead log unfolded,
/// which is how this library ended up with a page claimed by two b-trees at
/// once. A hang on the way out is not a slow shutdown; it is data loss with a
/// delay on it.
void main() {
  group('closeQuietly', () {
    test('gives up on a step that never finishes', () async {
      // The actual bug: no timeout, so `await` meant forever.
      final started = DateTime.now();
      await closeQuietly(
        'something stuck',
        () => Completer<void>().future,
        within: const Duration(milliseconds: 100),
      );

      expect(
        DateTime.now().difference(started),
        lessThan(const Duration(seconds: 2)),
        reason: 'it returned instead of waiting forever',
      );
    });

    test('swallows a step that throws', () async {
      // On the way out there is nothing left to show an error to.
      await expectLater(
        closeQuietly('something broken', () async => throw StateError('nope')),
        completes,
      );
    });

    test('lets a step that works simply finish', () async {
      var ran = false;
      await closeQuietly('something fine', () async => ran = true);
      expect(ran, isTrue);
    });

    test('a slow step that does finish is not abandoned', () async {
      // The database is slow before it is stuck, and giving up on a close
      // that was going to work is the one outcome with a real cost.
      var finished = false;
      await closeQuietly(
        'something slow',
        () async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          finished = true;
        },
        within: const Duration(seconds: 2),
      );

      expect(finished, isTrue);
    });

    test('the database gets longer than the rest', () async {
      // One session in four has taken over four seconds to close, and that
      // one had 1.98 GB of memory behind it -- a machine being slow, not a
      // deadlock.
      expect(databaseCloseTimeout, greaterThan(shutdownStepTimeout));
    });

    test('a step that hangs does not strand the one after it', () async {
      // The whole point. The database close is last, and it is the step that
      // protects the file -- it has to run even when the audio engine is
      // wedged.
      var reachedTheNextStep = false;

      await closeQuietly(
        'the wedged one',
        () => Completer<void>().future,
        within: const Duration(milliseconds: 50),
      );
      await closeQuietly('the important one', () async {
        reachedTheNextStep = true;
      });

      expect(reachedTheNextStep, isTrue);
    });
  });

  group('closing the database', () {
    late Directory directory;
    late String path;
    late MarmeladeDatabase db;

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('marmelade_close_');
      path = p.join(directory.path, 'library.db');
      db = await MarmeladeDatabase.open(path);
      await db.customSelect('SELECT 1').get();
    });
    tearDown(() {
      try {
        directory.deleteSync(recursive: true);
      } on FileSystemException {
        // See below.
      }
    });

    Future<void> closesSoon() async {
      await db.close().timeout(const Duration(seconds: 5));
      // SQLite takes the log away when the last connection closes.
      expect(File('$path-wal').existsSync(), isFalse, reason: 'the file was really closed');
    }

    test('does not wait for a live query that is paused', () async {
      // The bug: closing the app took twenty seconds, out of sight, whenever a
      // page that was open behind another one had a live query.
      final paused = db.select(db.artists).watch().listen((_) {});
      addTearDown(() => unawaited(paused.cancel()));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      paused.pause();

      await closesSoon();
    });

    test('nor for a provider nobody looks at', () async {
      final artists = StreamProvider((ref) => db.select(db.artists).watch());
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final watching = container.listen(artists, (_, _) {});
      await container.read(artists.future);
      watching.pause();

      await closesSoon();
    });

    test('and a live query that is running hears that it is over', () async {
      final over = Completer<void>();
      db.select(db.artists).watch().listen((_) {}, onDone: over.complete);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await closesSoon();
      expect(over.isCompleted, isTrue);
    });
  });

  group('checkpoint', () {
    late Directory directory;

    setUp(() => directory = Directory.systemTemp.createTempSync('marmelade_wal_'));
    tearDown(() {
      try {
        directory.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows can still hold the file briefly; the temp directory
        // outlives the run either way.
      }
    });

    test('folds the write-ahead log back into the database file', () async {
      final path = p.join(directory.path, 'library.db');
      final db = await MarmeladeDatabase.open(path);
      addTearDown(db.close);

      // Enough writes to put something in the log rather than the file.
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (var i = 0; i < 200; i++) {
        await db.customStatement(
          'INSERT INTO settings (key, value, value_type, updated_at) '
          'VALUES (?, ?, ?, ?)',
          ['k$i', 'v$i', 'string', now],
        );
      }
      final wal = File('$path-wal');
      expect(wal.existsSync(), isTrue, reason: 'WAL mode is on');
      expect(wal.lengthSync(), greaterThan(0));

      final result = await db.checkpoint();

      // The log the app was leaving behind had grown to 8.8 MB across a
      // session that was killed rather than closed; emptied here, the writes
      // are in the database file itself and nothing depends on a sidecar.
      expect(wal.lengthSync(), 0, reason: 'the log was folded back and emptied');
      // And it says so, which is what makes a slow close readable later.
      // TRUNCATE reports the state afterwards, so a success is "not busy,
      // nothing left in the log" rather than a count of pages moved.
      expect(result.busy, isFalse);
      expect(result.pages, 0);
      expect('$result', 'the log was emptied');
    });
  });
}
