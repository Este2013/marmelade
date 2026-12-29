import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/library_indexer.dart';
import 'package:marmelade/services/art/art_store.dart';

void main() {
  test('only a card that is not there counts as away', () {
    expect(removableStorageAway('/storage/0000-0000/Music'), isTrue);
    expect(removableStorageAway('/storage/emulated/0/Music'), isFalse);
    expect(removableStorageAway(r'D:\Music'), isFalse);
    expect(removableStorageAway('/home/sam/storage/0000-0000'), isFalse);
  });

  test('songs on a card that is out are not marked missing', () async {
    final db = MarmeladeDatabase.memory();
    addTearDown(db.close);
    final art = Directory.systemTemp.createTempSync('marmelade_away_');
    addTearDown(() => art.deleteSync(recursive: true));
    final indexer = LibraryIndexer(db: db, artStore: ArtStore(art));

    final folderId = await indexer.addFolder('/storage/0000-0000/Music');
    await (db.update(db.libraryFolders)..where((t) => t.id.equals(folderId)))
        .write(const LibraryFoldersCompanion(path: Value('/storage/0000-0000/Music')));
    await db.into(db.mediaFiles).insert(
          MediaFilesCompanion.insert(
            folderId: folderId,
            relativePath: 'a.mp3',
            fileName: 'a.mp3',
            extension: 'mp3',
            sizeBytes: 1,
            modifiedAt: DateTime.utc(2026),
            quickKey: const Value('k'),
            status: const Value(FileStatus.present),
          ),
        );

    final outcome = await indexer.indexFolder(folderId);
    expect(outcome.storageAway, isTrue);
    expect(outcome.filesMissing, 0);
    expect((await db.select(db.mediaFiles).getSingle()).status, FileStatus.present);
  });
}
