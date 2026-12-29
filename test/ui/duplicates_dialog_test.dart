import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/features/settings/duplicates_dialog.dart';
import 'package:marmelade/services/art/art_store.dart';

void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    final folder = await db.into(db.libraryFolders).insert(LibraryFoldersCompanion.insert(path: 'M:/music'));
    final artist = await db.into(db.artists).insert(ArtistsCompanion.insert(name: 'Daft Punk', nameKey: 'daft punk'));
    final albums = [
      for (final title in ['Discovery', 'Musique Vol. 1'])
        await db.into(db.albums).insert(AlbumsCompanion.insert(title: title, nameKey: title.toLowerCase())),
    ];
    for (final (title, album) in [
      ('One More Time', albums[0]),
      ('Daft Punk - One More Time (Official Music Video)', null),
      ('Aerodynamic', albums[0]),
      ('Aerodynamic', albums[1]),
    ]) {
      final id = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: title, nameKey: title.toLowerCase(), albumId: Value(album), durationMs: const Value(320000)));
      await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: id, artistId: artist));
      await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
          folderId: folder,
          relativePath: '$id.mp3',
          fileName: '$id.mp3',
          extension: 'mp3',
          sizeBytes: 1,
          modifiedAt: DateTime.utc(2026),
          codec: const Value('mp3'),
          bitrate: const Value(320000),
          status: const Value(FileStatus.present),
          trackId: Value(id)));
    }
  });
  tearDown(() => db.close());

  Future<int> songs() async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM tracks').getSingle()).read<int>('n');

  for (final size in const [Size(360, 640), Size(1200, 900)]) {
    testWidgets('merges, takes it back, and tells apart at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          artStoreProvider.overrideWithValue(ArtStore(Directory.systemTemp)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => showDuplicatesDialog(context), child: const Text('open')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('One More Time'), findsOne);
      expect(find.text('Aerodynamic'), findsNothing, reason: 'on two albums, so not offered outright');
      await tester.tap(find.text('Merge into this one'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(songs), 3);
      expect(find.text('Merged'), findsOne);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(songs), 4);

      await tester.tap(find.text('Not the same'));
      await tester.pumpAndSettle();
      expect(find.text('One More Time'), findsNothing);

      await tester.tap(find.text('1 song on two albums'));
      await tester.pumpAndSettle();
      expect(find.text('Aerodynamic'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
