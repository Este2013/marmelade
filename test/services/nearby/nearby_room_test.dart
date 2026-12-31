import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/nearby/library_comparison.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/data/nearby/song_remover.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/lost_songs_repository.dart';
import 'package:marmelade/data/repositories/missing_files_repository.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/nearby_machine.dart';

/// Making room on a phone: the files go, the songs stay, and nothing goes that
/// the other device does not have.
void main() {
  late Directory root;
  late NearbyMachine pc;
  late NearbyMachine phone;
  late NearbyClient client;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_room_');
    pc = await NearbyMachine.create(root, 'pc');
    phone = await NearbyMachine.create(root, 'phone');
    await pc.server.start(port: 0);
    final secret = Pairing.newNonce();
    PairedDevice device(NearbyMachine m) => PairedDevice(
          id: m.name,
          name: m.name,
          platform: 'test',
          fingerprint: m.certificate.fingerprint,
          secret: secret,
          isMine: true,
        );
    pc.devices['phone'] = device(phone);
    phone.devices['pc'] = device(pc);
    client = NearbyClient.paired(device(pc), host: '127.0.0.1', port: pc.server.port, me: phone.intro);
  });
  tearDown(() async {
    client.close();
    await pc.close();
    await phone.close();
    root.deleteSync(recursive: true);
  });

  Future<void> delete(List<String> paths) async {
    for (final path in paths) {
      File(path).deleteSync();
    }
  }

  File fileOf(NearbyMachine on, String path) => File(p.join(on.folder.path, path));
  Future<String> statusOf(int track) async =>
      (await (phone.db.select(phone.db.mediaFiles)..where((f) => f.trackId.equals(track))).getSingle()).status.name;

  /// Every song on both, as the phone's page would have it.
  Future<Map<int, SongFile>> covered() async {
    final there = await client.library();
    final pairs = LibraryComparison.of(await phone.snapshot(), there).pairs;
    final sure = await client.have(pairs.keys);
    return {for (final id in sure) pairs[id]!: there.files[id]!};
  }

  test('a song goes, stays in the library, is no warning, and comes back as itself', () async {
    await pc.addSong('a.wav', seed: 1);
    final song = await phone.addSong('a.wav', seed: 1);
    final other = await phone.addSong('b.wav', seed: 2);
    await phone.describe(song, title: 'Gone for now', artist: 'A', album: 'B');
    await (phone.db.update(phone.db.tracks)..where((t) => t.id.equals(song)))
        .write(const TracksCompanion(isFavorite: Value(true), playCount: Value(5)));

    final gone = await SongRemover(db: phone.db, delete: delete).remove(await covered());
    expect((gone.songs, gone.kept), (1, 0));
    expect(gone.bytes, greaterThan(200000));
    expect(fileOf(phone, 'a.wav').existsSync(), isFalse);
    expect(fileOf(phone, 'b.wav').existsSync(), isTrue);

    Future<void> isAway() async {
      expect(await statusOf(song), 'away');
      final rows = await LibraryRepository(phone.db).watchTracks().first;
      final row = rows.firstWhere((t) => t.id == song);
      expect((row.isAway, row.isMissing, row.isFavorite), (true, false, true));
      expect(rows.firstWhere((t) => t.id == other).isAway, isFalse);
      final album = (await LibraryRepository(phone.db).watchAlbums().first).single;
      expect((album.isAway, album.isMissing), (true, false));
      expect((await MissingFilesRepository(phone.db).removeMissing()).tracks, 0);
      expect(await LostSongsRepository(
        db: phone.db,
        edits: EditRepository(db: phone.db, searchIndexer: SearchIndexer(phone.db), artStore: phone.art),
        snapshots: SnapshotRepository(db: phone.db, searchIndexer: SearchIndexer(phone.db)),
      ).find(), isEmpty);
    }

    await isAway();
    final scan = await phone.scan();
    expect(scan.filesMissing, 0);
    await isAway();
    expect((await LibraryRepository(phone.db).counts()).files, 1);
    expect((await phone.db.select(phone.db.libraryFolders).getSingle()).trackedFileCount, 1);

    final there = await client.library();
    final comparison = LibraryComparison.of(await phone.snapshot(), there);
    expect(comparison.onlyThere, hasLength(1));
    await client.fetch(await phone.receive(there, phone.devices['pc']!));
    expect(await statusOf(song), 'present');
    final back = await (phone.db.select(phone.db.tracks)..where((t) => t.id.equals(song))).getSingle();
    expect((back.isFavorite, back.playCount), (true, 5));
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(2));
  });

  test('a song put back by hand is here again', () async {
    await pc.addSong('a.wav', seed: 1);
    final song = await phone.addSong('a.wav', seed: 1);
    final bytes = fileOf(phone, 'a.wav').readAsBytesSync();
    await SongRemover(db: phone.db, delete: delete).remove(await covered());
    fileOf(phone, 'elsewhere.wav').writeAsBytesSync(bytes);
    await phone.scan();
    expect(await statusOf(song), 'present');
    expect(await phone.db.select(phone.db.tracks).get(), hasLength(1));
  });

  test('the other device looks at its files before it says it has them', () async {
    for (final (i, name) in ['gone', 'changed', 'cut', 'fine'].indexed) {
      await pc.addSong('$name.wav', seed: i);
      await phone.addSong('$name.wav', seed: i);
    }
    final there = await client.library();
    fileOf(pc, 'gone.wav').deleteSync();
    fileOf(pc, 'changed.wav').writeAsBytesSync(NearbyMachine.wave(99, 200000));
    fileOf(pc, 'cut.wav').writeAsBytesSync(NearbyMachine.wave(2, 1000));
    final sure = await client.have([...there.files.keys, 12345]);
    expect(sure.map((id) => there.files[id]!.fileName), ['fine.wav']);
  });

  test('a file that may not be deleted stays a song of this device', () async {
    await pc.addSong('a.wav', seed: 1);
    final song = await phone.addSong('a.wav', seed: 1);
    final gone = await SongRemover(db: phone.db, delete: (_) async => throw const FileSystemException('no'))
        .remove(await covered());
    expect((gone.songs, gone.kept, gone.bytes), (0, 1, 0));
    expect(await statusOf(song), 'present');
  });

  test('a better file is not given up for a lesser one', () {
    const mp3 = SongFile(relativePath: 'a.mp3', sizeBytes: 1, quickKey: 'x', bitrate: 192);
    const flac = SongFile(relativePath: 'a.flac', sizeBytes: 1, quickKey: 'y', lossless: true);
    bool covers(SongFile theirs, String key, {bool lossless = false, int? bitrate}) =>
        SongRemover.isCoveredBy(theirs, quickKey: key, lossless: lossless, bitrate: bitrate);
    expect(covers(mp3, 'z', lossless: true, bitrate: 900), isFalse);
    expect(covers(mp3, 'z', bitrate: 320), isFalse);
    expect(covers(mp3, 'z'), isFalse);
    expect(covers(mp3, 'z', bitrate: 128), isTrue);
    expect(covers(mp3, 'x', bitrate: 320), isTrue);
    expect(covers(flac, 'z', lossless: true), isTrue);
  });
}
