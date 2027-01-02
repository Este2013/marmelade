import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';
import '../db/database.dart';
import '../fs/file_identity.dart';
import '../metadata/tag_reader.dart' show supportedAudioExtensions;
import '../transfer/library_importer.dart';
import '../transfer/transfer_bundle.dart';
import '../transfer/transfer_report.dart';
import 'bundle_subset.dart';
import 'library_comparison.dart';
import 'safe_path.dart';
import 'shared_catalog.dart' show SharedCatalog;
import 'song_file.dart';
import 'song_remover.dart' show countFiles;

/// What a transfer may replace, beside bringing songs.
enum Settles {
  /// Nothing: blanks are filled, and what is here stays.
  nothing,

  /// Picked facts about artists and albums. See [SharedCatalog.taking].
  catalog,

  /// Picked facts about songs, which carry the ids they have on the device that
  /// receives them. See [SharedCatalog.takingSongs].
  songs,
}

/// What a transfer brought.
class IncomingResult {
  const IncomingResult({this.songs = 0, this.updated = 0, this.albums = 0, this.artists = 0, this.failed = 0, this.isCut = false});

  /// Files that arrived.
  final int songs;

  /// Songs that were here already and learned something.
  final int updated;

  /// Albums and artists that did, a cover above all.
  final int albums;
  final int artists;

  /// Songs that did not make it.
  final int failed;

  /// It ended before everything was there, because somebody stopped it or the
  /// other device stayed away. Then [failed] is what had not come yet.
  final bool isCut;

  factory IncomingResult.fromJson(Map<String, Object?> json) {
    int read(String key) => json[key] is int ? json[key] as int : 0;
    return IncomingResult(
      songs: read('songs'),
      updated: read('updated'),
      albums: read('albums'),
      artists: read('artists'),
      failed: read('failed'),
    );
  }

  Map<String, Object?> toJson() =>
      {'songs': songs, 'updated': updated, 'albums': albums, 'artists': artists, 'failed': failed};
}

/// Songs on their way here from another device.
///
/// A file is put together in [staging], which is the app's own, checked, and
/// only then placed in the library folder: a phone's shared music folder takes
/// nothing but finished music files, and a scan must not find half a song. What
/// has arrived is added to the library every [batch] files and in [finish], so
/// a transfer that breaks off keeps what it brought.
class IncomingSongs {
  IncomingSongs({
    required this.db,
    required this.importer,
    required this.from,
    required this.isMine,
    required this.folder,
    required this.staging,
    this.onPlaced,
    required this.pairs,
    this.settles = Settles.nothing,
    this.subfolder,
    this.batch = 50,
  });

  final MarmeladeDatabase db;
  final LibraryImporter importer;

  /// The songs that are coming, and the ones that are here already and whose
  /// details come along: those have no file in it.
  final LibrarySnapshot from;

  /// Whether the other device is the same person's.
  final bool isMine;

  /// Where the music goes. May be null when no files are coming.
  final LibraryFolder? folder;
  final Directory staging;

  /// Told the path of each song once it is in the library folder.
  final void Function(String path)? onPlaced;

  /// Their song to ours, see [LibraryComparison.pairs].
  final Map<int, int> pairs;

  /// Whether [from] holds no songs but picked facts, which replace what is here.
  final Settles settles;

  /// Where in [folder] new songs go. A song that was here before goes back to
  /// where it was.
  final String? subfolder;
  final int batch;

  final _arrived = <int, ReceivedFile>{};
  final _failed = <int>{};
  final _art = <String>{};
  var _songs = 0;
  var _updated = 0;
  var _albums = 0;
  var _artists = 0;
  var _committing = Future<void>.value();

  int get arrived => _songs + _arrived.length;
  int get expected => from.files.length;

  // ---------------------------------------------------------------- pictures

  static final _sha = RegExp(r'^[0-9a-f]{64}$');

  Directory get _artDir => Directory(p.join(staging.path, transferArtworkDirName));

  /// The pictures that are not here yet.
  Future<List<String>> missingArt() async {
    final here = {
      for (final row in await db.customSelect('SELECT sha256 FROM images').get()) row.read<String>('sha256'),
    };
    return {
      for (final image in from.bundle.images)
        if (_sha.hasMatch(image.sha256) && !here.contains(image.sha256)) image.sha256,
    }.toList();
  }

  Future<void> addArt(String sha, List<int> bytes) async {
    if (!_sha.hasMatch(sha) || sha256.convert(bytes).toString() != sha) return;
    await _artDir.create(recursive: true);
    await File(p.join(_artDir.path, sha)).writeAsBytes(bytes);
    _art.add(sha);
  }

  // ------------------------------------------------------------------- songs

  /// Named after the audio rather than the transfer, so a new one goes on where
  /// a broken one stopped.
  File _part(SongFile file) {
    final name = sha256.convert('${file.quickKey}|${file.sizeBytes}|${file.fileName}'.codeUnits);
    return File(p.join(staging.path, 'parts', '$name.part'));
  }

  bool isDone(int trackId) => _arrived.containsKey(trackId) || _failed.contains(trackId) || _placed.contains(trackId);
  final _placed = <int>{};

  /// How much of a song is here already.
  Future<int> have(int trackId) async {
    final file = from.files[trackId];
    if (file == null) return 0;
    if (isDone(trackId)) return file.sizeBytes;
    final part = _part(file);
    if (!await part.exists()) return 0;
    final length = await part.length();
    if (length <= file.sizeBytes) return length;
    await part.delete();
    return 0;
  }

  /// Adds [bytes] to what is here of a song. True once it is whole, in its place
  /// and playable; false when it is whole and is not what was promised.
  ///
  /// Throws when the bytes stop early, with what came kept for the next try.
  Future<bool> addSong(int trackId, int start, Stream<List<int>> bytes, {void Function(int bytes)? onBytes}) async {
    final file = from.files[trackId];
    if (file == null) throw const FormatException('not a song of this transfer');
    if (isDone(trackId)) {
      await bytes.drain<void>();
      return !_failed.contains(trackId);
    }
    if (start != await have(trackId)) throw const FormatException('wrong place to go on from');

    final part = _part(file);
    await part.parent.create(recursive: true);
    var length = start;
    final out = await part.open(mode: start == 0 ? FileMode.write : FileMode.append);
    try {
      await for (final chunk in bytes) {
        length += chunk.length;
        if (length > file.sizeBytes) throw const FormatException('longer than promised');
        await out.writeFrom(chunk);
        onBytes?.call(chunk.length);
      }
    } finally {
      await out.close();
    }
    if (length < file.sizeBytes) throw const HttpException('the song stopped early');

    final placed = await _place(trackId, part, file);
    if (placed == null) {
      _failed.add(trackId);
      return false;
    }
    _arrived[trackId] = placed;
    if (_arrived.length >= batch) await _commit();
    return true;
  }

  /// Checks a finished file and puts it in the library folder.
  Future<ReceivedFile?> _place(int trackId, File part, SongFile file) async {
    void refuse(String why) =>
        AppLog.instance.warn('a received song was not kept', tag: 'nearby', fields: {'file': file.fileName, 'why': why});

    final folder = this.folder;
    final there = safeRelativePath(file.relativePath);
    if (folder == null || there == null) return null;
    final relative = await _formerPlace(trackId, folder, there) ??
        (subfolder == null ? there : '${safeRelativePath(subfolder!.replaceAll(RegExp(r'[/\\]'), '_')) ?? '_'}/$there');
    final extension = p.posix.extension(relative).replaceFirst('.', '').toLowerCase();
    if (!supportedAudioExtensions.contains(extension)) {
      refuse('this version does not play $extension');
      await part.delete();
      return null;
    }

    final path = part.path;
    final key = await Isolate.run(() => const FileHasher().quickIdentify(File(path)).quickKey);
    // It arrived as it was sent, which the connection sees to. This is for a file
    // that was replaced over there since that library was last scanned.
    if (file.quickKey != null && file.quickKey != key) {
      refuse('it is not the same audio');
      await part.delete();
      return null;
    }

    final stem = p.posix.withoutExtension(relative);
    final ending = p.posix.extension(relative);
    for (var n = 1; n < 100; n++) {
      final name = n == 1 ? relative : '$stem ($n)$ending';
      final target = File(p.joinAll([folder.path, ...name.split('/')]));
      if (await target.exists()) {
        // Never written over. The same song is as good as received.
        final targetPath = target.path;
        final same = await target.length() == file.sizeBytes &&
            await Isolate.run(() => const FileHasher().quickIdentify(File(targetPath)).quickKey) == key;
        if (!same) continue;
      } else {
        await target.parent.create(recursive: true);
        try {
          await part.copy(target.path);
          if (await target.length() != file.sizeBytes) throw FileSystemException('cut short', target.path);
        } catch (_) {
          if (await target.exists()) await target.delete();
          rethrow;
        }
      }
      await part.delete();
      onPlaced?.call(target.path);
      return ReceivedFile(
        folderId: folder.id,
        relativePath: name,
        modifiedAt: (await target.stat()).modified.toUtc(),
        quickKey: key,
        info: file,
      );
    }
    return null;
  }

  /// Where the file of this song was, when it was taken off this device or lost.
  /// Not for one in another format than [path].
  Future<String?> _formerPlace(int trackId, LibraryFolder folder, String path) async {
    final ours = pairs[trackId];
    if (ours == null) return null;
    final gone = await (db.select(db.mediaFiles)
          ..where((f) =>
              f.trackId.equals(ours) &
              f.folderId.equals(folder.id) &
              f.status.isInValues(const [FileStatus.away, FileStatus.missing])))
        .get();
    final ending = p.posix.extension(path).toLowerCase();
    return gone
        .map((f) => f.relativePath.replaceAll('\\', '/'))
        .where((path) => p.posix.extension(path).toLowerCase() == ending)
        .map(safeRelativePath)
        .nonNulls
        .firstOrNull;
  }

  // ----------------------------------------------------------------- library

  /// One at a time, however the files come in.
  Future<void> _commit({Set<int> details = const {}}) =>
      _committing = _committing.catchError((Object _) {}).then((_) => _import(details));

  Future<void> _import(Set<int> details) async {
    final files = {..._arrived};
    if (files.isNotEmpty) {
      _songs += (await _merge(files.keys.toSet(), files)).filesReceived;
      _placed.addAll(files.keys);
      files.keys.forEach(_arrived.remove);
      if (folder case final folder?) await countFiles(db, folder.id);
    }
    if (details.isNotEmpty) {
      final report = await _merge(details, const {});
      _updated += report.tracksUpdated;
      _albums += report.albumsUpdated;
      _artists += report.artistsUpdated;
    }
  }

  Future<TransferReport> _merge(Set<int> tracks, Map<int, ReceivedFile> files) => importer.import(
        _withArt(bundleFor(from.bundle, tracks, personal: isMine)),
        bundleDirectory: staging,
        received: files,
        matches: pairs,
      );

  /// With the pictures that came, under the names they were given here: a name
  /// from outside is not used as a path.
  TransferBundle _withArt(TransferBundle bundle) => TransferBundle.fromJson(
        bundle.toJson()
          ..['images'] = [
            for (final image in bundle.images)
              image.toJson()..['file'] = _art.contains(image.sha256) ? image.sha256 : null,
          ],
      );

  /// Adds what has not been added yet, with the details of the songs both
  /// devices have when [details] is on.
  Future<IncomingResult> finish({bool details = true}) async {
    if (settles != Settles.nothing) {
      final report = await importer.import(
        _withArt(from.bundle),
        bundleDirectory: staging,
        matches: settles == Settles.songs ? {for (final track in from.bundle.tracks) track.id: track.id} : const {},
        options: TransferImportOptions(
          conflicts:
              settles == Settles.catalog ? TransferConflictPolicy.preferTheirs : TransferConflictPolicy.keepMine,
          settlesSongs: settles == Settles.songs,
          importPlaylists: false,
          importHome: false,
          importPlayCounts: false,
          importAudio: false,
        ),
      );
      if (await _artDir.exists()) await _artDir.delete(recursive: true);
      return IncomingResult(
        updated: report.tracksUpdated,
        albums: report.albumsUpdated,
        artists: report.artistsUpdated,
      );
    }
    await _commit(
      details: {
        if (details)
          for (final track in from.bundle.tracks)
            if (!from.files.containsKey(track.id) && pairs.containsKey(track.id)) track.id,
      },
    );
    if (await _artDir.exists()) await _artDir.delete(recursive: true);
    return IncomingResult(
      songs: _songs,
      updated: _updated,
      albums: _albums,
      artists: _artists,
      failed: expected - _songs,
      isCut: !details,
    );
  }
}
