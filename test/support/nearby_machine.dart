import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/library_indexer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/nearby/bundle_subset.dart';
import 'package:marmelade/data/nearby/incoming_songs.dart';
import 'package:marmelade/data/nearby/library_comparison.dart';
import 'package:marmelade/data/nearby/snapshot_reader.dart';
import 'package:marmelade/data/nearby/song_editor.dart';
import 'package:marmelade/data/nearby/song_file.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/transfer/library_exporter.dart';
import 'package:marmelade/data/transfer/library_importer.dart';
import 'package:marmelade/data/transfer/transfer_bundle.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/nearby/device_certificate.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_protocol.dart';
import 'package:marmelade/services/nearby/nearby_server.dart';
import 'package:path/path.dart' as p;

/// A device of its own: a library, a music folder, and the server side of the
/// nearby connection.
class NearbyMachine implements NearbyHost {
  NearbyMachine._(this.name, this.root, this.db, this.certificate, this.folder);

  final String name;
  final Directory root;
  final MarmeladeDatabase db;
  final DeviceCertificate certificate;
  final LibraryFolder folder;

  static Future<NearbyMachine> create(Directory parent, String name) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final root = Directory(p.join(parent.path, name))..createSync();
    final db = MarmeladeDatabase.memory();
    final music = Directory(p.join(root.path, 'music'))..createSync();
    final id = await db.into(db.libraryFolders).insert(LibraryFoldersCompanion.insert(path: music.path));
    final folder = await (db.select(db.libraryFolders)..where((f) => f.id.equals(id))).getSingle();
    return NearbyMachine._(name, root, db, await DeviceCertificate.create(), folder);
  }

  late final art = ArtStore(Directory(p.join(root.path, 'art'))..createSync());
  late final indexer = LibraryIndexer(db: db, artStore: art);
  late final server = NearbyServer(host: this, certificate: certificate, abandonAfter: const Duration(seconds: 2));

  final devices = <String, PairedDevice>{};
  final requests = <PairingRequest>[];
  final results = <IncomingResult?>[];
  NearbyProblem? refuses;
  String? subfolder;

  Future<void> close() async {
    await server.stop();
    await db.close();
  }

  /// Puts a file of noise in the music folder and scans it. [seed] decides what
  /// is in it, so the same seed is the same song.
  Future<int> addSong(String path, {int seed = 1, int bytes = 200000}) async {
    File(p.joinAll([folder.path, ...path.split('/')]))
      ..createSync(recursive: true)
      ..writeAsBytesSync(wave(seed, bytes));
    await scan();
    final file = await (db.select(db.mediaFiles)..where((f) => f.relativePath.equals(path))).getSingle();
    return file.trackId!;
  }

  Future<IndexOutcome> scan() => indexer.indexFolder(folder.id);

  static Uint8List wave(int seed, int bytes) {
    final random = Random(seed);
    final data = Uint8List(44 + bytes);
    final view = ByteData.sublistView(data);
    data
      ..setAll(0, 'RIFF'.codeUnits)
      ..setAll(8, 'WAVEfmt '.codeUnits)
      ..setAll(36, 'data'.codeUnits);
    view
      ..setUint32(4, 36 + bytes, Endian.little)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 2, Endian.little)
      ..setUint32(24, 44100, Endian.little)
      ..setUint32(28, 176400, Endian.little)
      ..setUint16(32, 4, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(40, bytes, Endian.little);
    for (var i = 44; i < data.length; i++) {
      data[i] = random.nextInt(256);
    }
    return data;
  }

  /// Files [track] under an artist and an album, as somebody would.
  Future<({int artist, int album})> describe(int track, {required String title, required String artist, required String album}) async {
    final artistId = (await (db.select(db.artists)..where((a) => a.nameKey.equals(normalizeKey(artist)))).getSingleOrNull())?.id ??
        await db.into(db.artists).insert(ArtistsCompanion.insert(name: artist, nameKey: normalizeKey(artist)));
    final albumId = (await (db.select(db.albums)..where((a) => a.nameKey.equals(normalizeKey(album)))).getSingleOrNull())?.id ??
        await db.into(db.albums).insert(
              AlbumsCompanion.insert(title: album, nameKey: normalizeKey(album), albumArtistId: Value(artistId)),
            );
    await (db.update(db.tracks)..where((t) => t.id.equals(track))).write(
      TracksCompanion(title: Value(title), nameKey: Value(normalizeKey(title)), albumId: Value(albumId)),
    );
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: track, artistId: artistId));
    return (artist: artistId, album: albumId);
  }

  Future<LibrarySnapshot> snapshot() => SnapshotReader(db: db, exporter: LibraryExporter(db: db, artStore: art))
      .read(TransferOrigin(machineId: name, machineName: name));

  @override
  DeviceIntro get intro => DeviceIntro(id: name, name: name, platform: 'test', fingerprint: certificate.fingerprint, settles: settles, edits: edits, follows: follows);

  /// Off for a device with an older version.
  bool settles = true;
  bool edits = true;
  bool follows = true;

  late final editor = SongEditor(
    edit: EditRepository(db: db, searchIndexer: SearchIndexer(db), artStore: art),
    delete: (paths) async {
      for (final path in paths) {
        if (!keepsFiles) File(path).deleteSync();
      }
    },
  );

  /// The person there said no to Android's question.
  bool keepsFiles = false;

  @override
  Future<bool> changeSong(int id, SongChanges changes) => editor.change(id, changes);

  @override
  Future<bool> deleteSong(int id, SongFile file) => editor.deleteForGood(id, file);

  @override
  PairedDevice? pairedWith(String id) => devices[id];

  @override
  Future<void> remember(PairedDevice device) async => devices[device.id] = device;

  @override
  Future<LibrarySnapshot> libraryFor(PairedDevice device) async {
    final all = await snapshot();
    return LibrarySnapshot(
      bundle: bundleFor(all.bundle, {for (final t in all.bundle.tracks) t.id}, personal: device.isMine),
      files: all.files,
    );
  }

  @override
  Future<File?> artwork(String sha) async {
    final row = await (db.select(db.images)..where((i) => i.sha256.equals(sha))).getSingleOrNull();
    return row == null ? null : art.fileFor(row.storedPath);
  }

  @override
  Future<IncomingSongs> receive(LibrarySnapshot from, PairedDevice device, {Settles settles = Settles.nothing}) async {
    if (refuses case final problem?) throw NearbyException(problem);
    return IncomingSongs(
      db: db,
      importer: LibraryImporter(db: db, artStore: art),
      from: from,
      isMine: device.isMine,
      folder: folder,
      staging: Directory(p.join(root.path, 'staging')),
      pairs: LibraryComparison.of(await snapshot(), from).pairs,
      batch: 2,
      settles: settles,
      subfolder: subfolder,
    );
  }

  @override
  void received(IncomingSongs songs, PairedDevice device, IncomingResult? result) => results.add(result);

  final heardOf = <NearbyStatus?>[];
  final ended = <String>{};
  final farewells = <String>[];
  String? visit;

  @override
  void heard(PairedDevice device, String visit, {required bool isSlow, NearbyStatus? status}) {
    this.visit = visit;
    if (status != null) heardOf.add(status);
  }

  @override
  void left(PairedDevice device, String visit) => farewells.add(visit);

  @override
  bool isEnded(String visit) => ended.contains(visit);

  @override
  void asked(PairingRequest request) => requests.add(request);
}
