import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/library_indexer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/metadata/tag_reader.dart';
import 'package:marmelade/data/metadata/track_metadata.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/lost_songs_repository.dart';
import 'package:marmelade/data/repositories/missing_files_repository.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:path/path.dart' as p;

/// A music folder taken out of the library and added again.
void main() {
  late MarmeladeDatabase db;
  late LostSongsRepository lost;
  late Map<String, int> artists;
  late int folder;
  var files = 0;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    final search = SearchIndexer(db);
    lost = LostSongsRepository(
      db: db,
      edits: EditRepository(db: db, searchIndexer: search, artStore: ArtStore(Directory.systemTemp)),
      snapshots: SnapshotRepository(db: db, searchIndexer: search),
    );
    folder = await db.into(db.libraryFolders).insert(LibraryFoldersCompanion.insert(path: 'M:/music'));
    artists = {};
  });
  tearDown(() => db.close());

  Future<int> song(
    String title, {
    String artist = 'Daft Punk',
    int? album,
    int? trackNo,
    int duration = 320000,
    bool file = true,
    FileStatus status = FileStatus.present,
    String? fileName,
    int size = 1,
    bool heart = false,
    int plays = 0,
    bool verified = false,
  }) async {
    final by = artists[artist] ??= await db
        .into(db.artists)
        .insert(ArtistsCompanion.insert(name: artist, nameKey: normalizeKey(artist)));
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
        title: title,
        nameKey: normalizeKey(title),
        albumId: Value(album),
        trackNo: Value(trackNo),
        durationMs: Value(duration),
        playCount: Value(plays),
        isVerified: Value(verified),
        isFavorite: Value(heart)));
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: id, artistId: by));
    if (file) {
      final name = fileName ?? '${files++}.mp3';
      await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
          folderId: folder,
          relativePath: '$id/$name',
          fileName: name,
          extension: 'mp3',
          sizeBytes: size,
          modifiedAt: DateTime.utc(2026),
          status: Value(status),
          trackId: Value(id)));
    }
    return id;
  }

  Future<Track?> read(int id) => (db.select(db.tracks)..where((t) => t.id.equals(id))).getSingleOrNull();
  Future<List<(int, int)>> pairs() async => [for (final one in await lost.find()) (one.id, one.foundId)];

  test('the old song gets the file, keeps what was done with it, and it can be undone', () async {
    final old = await song('One More Time', file: false, heart: true, plays: 7);
    final list = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'Mine', nameKey: 'mine'));
    await db.into(db.playlistItems).insert(
        PlaylistItemsCompanion.insert(playlistId: list, trackId: Value(old), position: 0));
    final again = await song('One More Time', plays: 2);

    final found = await lost.find();
    final progress = <int>[];
    final result = await lost.fix(found, onProgress: (done, total) => progress.add(done));

    expect(result.fixed, 1);
    expect(progress, [1]);
    expect(await read(again), isNull);
    final kept = (await read(old))!;
    expect((kept.isFavorite, kept.playCount), (true, 9));
    expect(kept.isVerified, isFalse, reason: 'it goes on following its file');
    expect((await db.select(db.mediaFiles).getSingle()).trackId, old);
    expect((await db.select(db.playlistItems).getSingle()).trackId, old);
    expect(await lost.find(), isEmpty);

    await lost.undo(result.before);
    expect(await pairs(), [(old, again)]);
  });

  test('songs that only look alike are left alone', () async {
    final one = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'One', nameKey: 'one'));
    final two = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Two', nameKey: 'two'));
    await song('Intro', artist: 'A', file: false);
    await song('Intro', artist: 'B');
    await song('Aerodynamic', file: false, duration: 200000);
    await song('Aerodynamic', duration: 260000);
    await song('Voyager', album: one, file: false);
    await song('Voyager', album: two);
    await song('Skit', album: one, trackNo: 2, file: false);
    await song('Skit', album: one, trackNo: 9);
    await song('Superheroes', file: false);

    expect(await lost.find(), isEmpty);
  });

  test('a file at another address is the same file, whatever the song is called now', () async {
    final old = await song('My own name for it',
        status: FileStatus.missing, fileName: 'x.mp3', size: 4321, verified: true);
    final again = await song('Track 01', fileName: 'x.mp3', size: 4321);
    expect(await pairs(), [(old, again)]);

    await lost.fix(await lost.find());
    expect((await read(old))!.title, 'My own name for it');
    expect((await MissingFilesRepository(db).summary()).tracks, 0);
  });

  test('a title put right by hand is found under the one its file has', () async {
    final old = await song('Harder Better', file: false, duration: 224123, verified: true);
    final again = await song('Daft Punk - Harder Better (Official Video)', duration: 224123);
    // Close, but another recording.
    await song('Digital Love', file: false, duration: 300000);
    await song('Daft Punk - Digital Love (Official Video)', duration: 301000);
    expect(await pairs(), [(old, again)]);
    await lost.fix(await lost.find());
    expect((await read(old))!.title, 'Harder Better');
  });

  test('a song whose album was renamed is found on the album its file names', () async {
    final mine = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Discovery', nameKey: 'discovery'));
    final file = await db
        .into(db.albums)
        .insert(AlbumsCompanion.insert(title: 'Discovery (Deluxe)', nameKey: 'discovery deluxe'));
    final old = await song('Crescendolls', album: mine, trackNo: 5, file: false);
    final again = await song('Crescendolls', album: file, trackNo: 5);
    expect(await pairs(), [(old, again)]);
    await lost.fix(await lost.find());
    expect((await read(old))!.albumId, mine);
  });

  test('a folder added three times ends as one song', () async {
    final first = await song('Veridis Quo', file: false, heart: true);
    await song('Veridis Quo', file: false, plays: 3);
    await song('Veridis Quo');
    expect((await lost.fix(await lost.find())).fixed, 2);
    final left = await db.select(db.tracks).getSingle();
    expect((left.id, left.isFavorite, left.playCount), (first, true, 3));
  });

  test('the one corrected by hand is the one that stays', () async {
    await song('Face to Face', file: false, plays: 4);
    final again = await song('Face to Face', verified: true);
    await lost.fix(await lost.find());
    final left = await db.select(db.tracks).getSingle();
    expect((left.id, left.playCount), (again, 4));
  });

  test('adding the folder again gives the songs their files back by itself', () async {
    final music = Directory.systemTemp.createTempSync('lost_songs_');
    addTearDown(() => music.deleteSync(recursive: true));
    for (final name in ['Loose.mp3', 'Other.mp3']) {
      File(p.join(music.path, name)).writeAsBytesSync(List.filled(2048, name.length));
    }
    Future<void> scan() async {
      final id = await db.into(db.libraryFolders).insert(LibraryFoldersCompanion.insert(path: music.path));
      await LibraryIndexer(db: db, artStore: ArtStore(music), tagReader: const _Tags()).indexFolder(id);
    }

    await scan();
    final before = {for (final track in await db.select(db.tracks).get()) track.title: track.id};
    await (db.update(db.tracks)).write(const TracksCompanion(isFavorite: Value(true)));
    await (db.delete(db.libraryFolders)..where((t) => t.path.equals(music.path))).go();
    expect(await db.select(db.mediaFiles).get(), isEmpty);

    await scan();
    final after = await db.select(db.tracks).get();
    expect({for (final track in after) track.title: track.id}, before);
    expect(after.every((track) => track.isFavorite), isTrue);
    expect(await db.select(db.mediaFiles).get(), hasLength(2));
  });
}

class _Tags extends TagReader {
  const _Tags();

  @override
  TrackFileMetadata read(File file, {bool includePictures = false}) => TrackFileMetadata(
        title: p.basenameWithoutExtension(file.path),
        duration: const Duration(minutes: 3),
        codec: 'mp3',
      );
}
