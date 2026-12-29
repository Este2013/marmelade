import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/duplicates_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/services/art/art_store.dart';

void main() {
  late MarmeladeDatabase db;
  late DuplicatesRepository duplicates;
  late int folder;
  late int artist;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    final search = SearchIndexer(db);
    duplicates = DuplicatesRepository(
      db: db,
      edits: EditRepository(db: db, searchIndexer: search, artStore: ArtStore(Directory.systemTemp)),
      snapshots: SnapshotRepository(db: db, searchIndexer: search),
    );
    folder = await db.into(db.libraryFolders).insert(LibraryFoldersCompanion.insert(path: 'M:/music'));
    artist = await db.into(db.artists).insert(ArtistsCompanion.insert(name: 'Daft Punk', nameKey: 'daft punk'));
  });
  tearDown(() => db.close());

  Future<int> song(String title, {int? album, bool lossless = false, int plays = 0, bool heart = false}) async {
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
        title: title,
        nameKey: normalizeKey(title),
        albumId: Value(album),
        durationMs: const Value(320000),
        playCount: Value(plays),
        isFavorite: Value(heart)));
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: id, artistId: artist));
    await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
        folderId: folder,
        relativePath: '$id.mp3',
        fileName: '$id.mp3',
        extension: 'mp3',
        sizeBytes: 1,
        modifiedAt: DateTime.utc(2026),
        lossless: Value(lossless),
        bitrate: Value(lossless ? 128000 : 320000),
        status: const Value(FileStatus.present),
        trackId: Value(id)));
    return id;
  }

  Future<int> count(String from) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $from').getSingle()).read<int>('n');

  test('a merge keeps what was done with either, and can be undone', () async {
    final album = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Discovery', nameKey: 'discovery'));
    final rip = await song('Daft Punk - One More Time (Official Video)', plays: 9, heart: true);
    final release = await song('One More Time', album: album, plays: 2);
    final both = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'Both', nameKey: 'both'));
    final one = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'One', nameKey: 'one'));
    for (final (list, id) in [(both, rip), (both, release), (one, rip)]) {
      await db.into(db.playlistItems).insert(
          PlaylistItemsCompanion.insert(playlistId: list, position: id, trackId: Value(id)));
    }
    final tag = await db.into(db.tags).insert(TagsCompanion.insert(name: 'Party', nameKey: 'party'));
    await db.into(db.trackTags).insert(TrackTagsCompanion.insert(trackId: rip, tagId: tag));
    await db.into(db.playHistory).insert(PlayHistoryCompanion.insert(trackId: rip, startedAt: DateTime.utc(2026)));
    await db.into(db.lyrics).insert(LyricsCompanion.insert(trackId: rip, content: const Value('One more time')));
    await db.into(db.lyrics).insert(LyricsCompanion.insert(
        trackId: rip, language: const Value('fr'), content: const Value('Encore une fois')));
    await db.into(db.lyrics).insert(LyricsCompanion.insert(trackId: release, content: const Value('Mine')));

    final group = (await duplicates.find()).single;
    expect(group.ids, [release, rip]);

    final all = await duplicates.snapshots.capture(SnapshotKind.tracks, [rip, release]);
    final before = await duplicates.merge(keep: release, others: [rip]);
    expect(before, isNotNull);

    final kept = await db.select(db.tracks).getSingle();
    expect(kept.id, release);
    expect((kept.playCount, kept.isFavorite, kept.title), (11, true, 'One More Time'));
    expect(await count('playlist_items'), 2, reason: 'once in each list');
    expect(await count('track_tags WHERE track_id = $release'), 1);
    expect(await count('play_history WHERE track_id = $release'), 1);
    expect(await count("lyrics WHERE track_id = $release AND language IS NULL AND content = 'Mine'"), 1);
    expect(await count("lyrics WHERE track_id = $release AND language = 'fr'"), 1);
    expect(await count('media_files WHERE track_id = $release'), 2, reason: 'no file is lost');
    expect(
      await count('media_files WHERE id = ${kept.preferredFileId} AND relative_path = \'$release.mp3\''),
      1,
      reason: 'its own file is still the one that plays',
    );
    expect(await duplicates.find(), isEmpty);

    await duplicates.undo(before!);
    expect((await duplicates.snapshots.capture(SnapshotKind.tracks, [rip, release])).fingerprint, all.fingerprint);
    expect(await duplicates.find(), hasLength(1));
  });

  test('songs told apart, or filed as versions, are not found', () async {
    final a = await song('Aerodynamic');
    final b = await song('Aerodynamic');
    expect(await duplicates.find(), hasLength(1));
    await duplicates.tellApart([b, a]);
    expect(await duplicates.find(), isEmpty);

    final c = await song('Superheroes');
    final d = await song('Superheroes');
    final group = await db.into(db.versionGroups).insert(VersionGroupsCompanion.insert(name: 'Superheroes'));
    for (final id in [c, d]) {
      await db.into(db.versionGroupTracks).insert(VersionGroupTracksCompanion.insert(groupId: group, trackId: id));
    }
    expect(await duplicates.find(), isEmpty);
  });
}
