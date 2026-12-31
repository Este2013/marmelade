import 'dart:io';
import 'dart:isolate';

import '../db/enums.dart';
import 'file_identity.dart';
import 'library_scanner.dart';

/// A file the library already has a row for, reduced to what reconciliation
/// needs to know.
class KnownFile {
  const KnownFile({
    required this.id,
    required this.relativePath,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.status,
    this.fileName,
    this.quickKey,
    this.contentKey,
  });

  final int id;
  final String relativePath;
  final int sizeBytes;
  final DateTime modifiedAt;
  final FileStatus status;

  final String? fileName;

  /// Tag-invariant cheap hash recorded when the file was last indexed.
  ///
  /// This is what makes move detection possible at all: once a file is gone
  /// from disk it cannot be re-hashed, so its identity has to already be in
  /// the database.
  final String? quickKey;

  final String? contentKey;

  @override
  String toString() => 'KnownFile($id, $relativePath, $status)';
}

/// Something reconciliation decided to do about one file.
sealed class FileOperation {
  const FileOperation();
}

/// The file is exactly as last seen. Nothing to do but touch `lastSeenAt`.
class KeepFile extends FileOperation {
  const KeepFile(this.id);
  final int id;
}

/// Same path, changed content or timestamp. Re-read and update in place.
class UpdateFile extends FileOperation {
  const UpdateFile({
    required this.id,
    required this.scanned,
    required this.identity,
    this.wasMissing = false,
  });

  final int id;
  final ScannedFile scanned;
  final FileIdentity identity;

  /// True when a file the library had given up on came back - a reconnected
  /// drive, a restored backup.
  final bool wasMissing;
}

/// The same content turned up at a new path. Repoint the existing row.
///
/// This is the quiet-update case: no track is created, no play count is lost,
/// no artwork is re-imported. The library simply notices the file moved.
class MoveFile extends FileOperation {
  const MoveFile({
    required this.id,
    required this.fromPath,
    required this.scanned,
    required this.identity,
    required this.confirmedByContentKey,
  });

  final int id;
  final String fromPath;
  final ScannedFile scanned;
  final FileIdentity identity;

  /// Whether the full payload hash was compared, not just the cheap key.
  final bool confirmedByContentKey;

  String get toPath => scanned.relativePath;
}

/// Genuinely new. Parse it and create rows.
class AddFile extends FileOperation {
  const AddFile({required this.scanned, required this.identity});
  final ScannedFile scanned;
  final FileIdentity identity;
}

/// Recorded but no longer on disk.
///
/// Marked missing rather than deleted, so ratings, play counts, tags and
/// hand-made edits survive an unplugged drive.
class MarkMissing extends FileOperation {
  const MarkMissing(this.id, this.relativePath);
  final int id;
  final String relativePath;
}

/// Whether a file is as the library last saw it, going by its size and its
/// modified time.
///
/// The time is compared to the second, because the second is all the database
/// keeps: it stores a time as whole seconds, so the one it hands back has lost
/// the fraction the file still has. Compared to the microsecond, a file whose
/// timestamp has a fraction -- anything written by something other than an
/// archive, which is most of a library that was downloaded or ripped -- could
/// never equal its own stored copy, and was read again on every refresh.
///
/// That was not only slow. Reading a file again files its album again, from the
/// title in its tag, which undid whatever had been done to the album since.
bool _looksUnchanged(KnownFile existing, ScannedFile file) =>
    existing.sizeBytes == file.sizeBytes &&
    existing.modifiedAt.millisecondsSinceEpoch ~/ 1000 ==
        file.modifiedAt.millisecondsSinceEpoch ~/ 1000;

/// The full set of operations for one folder.
class ReconciliationPlan {
  ReconciliationPlan({
    required this.keep,
    required this.update,
    required this.moves,
    required this.adds,
    required this.missing,
    required this.hashedFiles,
  });

  final List<KeepFile> keep;
  final List<UpdateFile> update;
  final List<MoveFile> moves;
  final List<AddFile> adds;
  final List<MarkMissing> missing;

  /// How many files had to be hashed to produce this plan, for the debug view.
  final int hashedFiles;

  /// Everything, in the order it should be applied.
  ///
  /// Moves precede adds so a moved row is repointed before anything could
  /// claim its new path.
  List<FileOperation> get all => [...moves, ...update, ...adds, ...missing, ...keep];

  bool get isEmpty =>
      update.isEmpty && moves.isEmpty && adds.isEmpty && missing.isEmpty;

  int get changeCount =>
      update.length + moves.length + adds.length + missing.length;

  @override
  String toString() => 'ReconciliationPlan(keep: ${keep.length}, '
      'update: ${update.length}, moves: ${moves.length}, '
      'adds: ${adds.length}, missing: ${missing.length})';
}

/// The identity of each of [files]. Null for one that vanished between the walk
/// and here, which is simply not identifiable.
List<FileIdentity?> _identifyAll(FileHasher hasher, List<File> files) => [
      for (final file in files) _identifyOrNull(hasher, file),
    ];

FileIdentity? _identifyOrNull(FileHasher hasher, File file) {
  try {
    return hasher.quickIdentify(file);
  } on FileSystemException {
    return null;
  }
}

Future<List<FileIdentity?>> _identifyInBackground(
  FileHasher hasher,
  List<File> files,
) =>
    Isolate.run(() => _identifyAll(hasher, files));

/// Works out what changed between the database and the disk.
///
/// The interesting part is move detection. A file that disappears from one
/// path while unfamiliar content appears at another is, in the overwhelming
/// majority of cases, the same file: the user reorganised their folders. Naive
/// indexers treat that as a delete plus an insert and throw away everything
/// the user had accumulated about the track.
///
/// Identity comes from a tag-invariant hash of the audio payload, so a file
/// that was moved *and* retagged in the same breath is still recognised.
class FileReconciler {
  FileReconciler({
    FileHasher? hasher,
    this.confirmMovesWithContentKey = true,
  }) : _hasher = hasher ?? const FileHasher();

  final FileHasher _hasher;

  /// Whether to compare full payload hashes before accepting a move.
  ///
  /// The cheap key is already strong, but a move is a destructive-feeling
  /// operation if it is wrong, so the default is to confirm. Only ever costs a
  /// full read for files that are already believed to match.
  final bool confirmMovesWithContentKey;

  /// Builds a plan for one folder.
  ///
  /// Synchronous, and deliberately so: the logic is pure and the tests want to
  /// read like assertions rather than futures. Callers that hash real files
  /// should prefer [reconcileAsync], which yields between files so a large
  /// library does not freeze the UI for the duration.
  ///
  /// [identify] is injectable so the logic can be tested without real files.
  ReconciliationPlan reconcile({
    required List<ScannedFile> scanned,
    required List<KnownFile> known,
    FileIdentity Function(ScannedFile)? identify,
  }) {
    final identifier = identify ?? ((f) => _hasher.quickIdentify(f.file));
    var hashed = 0;

    final knownByPath = {for (final k in known) k.relativePath: k};
    final seenIds = <int>{};

    final keep = <KeepFile>[];
    final update = <UpdateFile>[];
    final adds = <AddFile>[];
    final pendingNew = <ScannedFile>[];

    for (final file in scanned) {
      final existing = knownByPath[file.relativePath];
      if (existing == null) {
        pendingNew.add(file);
        continue;
      }
      seenIds.add(existing.id);

      if (_looksUnchanged(existing, file) &&
          existing.status == FileStatus.present) {
        keep.add(KeepFile(existing.id));
        continue;
      }

      hashed++;
      update.add(UpdateFile(
        id: existing.id,
        scanned: file,
        identity: identifier(file),
        wasMissing: existing.status == FileStatus.missing || existing.status == FileStatus.away,
      ));
    }

    // Rows whose path no longer exists. Candidates for having moved.
    final vanished = [
      for (final k in known)
        if (!seenIds.contains(k.id) && k.status != FileStatus.missing) k,
    ];

    // Index vanished rows by their recorded cheap key.
    final vanishedByQuickKey = <String, List<KnownFile>>{};
    for (final k in vanished) {
      final key = k.quickKey;
      if (key == null) continue;
      (vanishedByQuickKey[key] ??= []).add(k);
    }

    final claimed = <int>{};
    final moves = <MoveFile>[];

    for (final file in pendingNew) {
      final identity = identifier(file);
      hashed++;

      final candidates = (vanishedByQuickKey[identity.quickKey] ?? const [])
          .where((k) => !claimed.contains(k.id))
          .toList();

      if (candidates.isEmpty) {
        adds.add(AddFile(scanned: file, identity: identity));
        continue;
      }

      final match = _pickBestCandidate(candidates, file);
      var confirmed = false;

      if (confirmMovesWithContentKey && match.contentKey != null) {
        // The vanished row recorded a full hash, so it can be checked. If it
        // disagrees, the cheap keys collided and this is not the same file.
        String? actual;
        try {
          actual = _hasher.contentKey(file.file);
        } catch (_) {
          actual = null;
        }
        if (actual != null && actual != match.contentKey) {
          adds.add(AddFile(scanned: file, identity: identity));
          continue;
        }
        confirmed = actual != null;
      }

      claimed.add(match.id);
      moves.add(MoveFile(
        id: match.id,
        fromPath: match.relativePath,
        scanned: file,
        identity: identity,
        confirmedByContentKey: confirmed,
      ));
    }

    final missing = [
      for (final k in vanished)
        if (!claimed.contains(k.id) && k.status != FileStatus.away) MarkMissing(k.id, k.relativePath),
    ];

    return ReconciliationPlan(
      keep: keep,
      update: update,
      moves: moves,
      adds: adds,
      missing: missing,
      hashedFiles: hashed,
    );
  }

  /// Builds a plan, yielding to the event loop while it hashes, or hashing on
  /// another thread when [background] is set.
  ///
  /// Hashing is synchronous file I/O, so on a library of a few thousand files
  /// the synchronous [reconcile] blocks the isolate long enough for the window
  /// to stop responding - measured at sixteen seconds for 5,216 files. This
  /// splits the work into slices and hands control back between them.
  Future<ReconciliationPlan> reconcileAsync({
    required List<ScannedFile> scanned,
    required List<KnownFile> known,
    int sliceSize = 16,
    bool background = false,
    void Function(int done, int total)? onProgress,
  }) async {
    final knownByPath = {for (final k in known) k.relativePath: k};

    // Only new or changed files need an identity. Hashing everything would
    // undo the point of the fast path and make a no-op rescan of a large
    // library as expensive as a first import.
    final needsHashing = [
      for (final file in scanned)
        if (_needsIdentity(knownByPath[file.relativePath], file)) file,
    ];

    final identities = <String, FileIdentity>{};
    for (var start = 0; start < needsHashing.length; start += sliceSize) {
      final slice = needsHashing.skip(start).take(sliceSize).toList();
      final files = [for (final file in slice) file.file];
      final found = background
          ? await _identifyInBackground(_hasher, files)
          : _identifyAll(_hasher, files);
      for (final (i, file) in slice.indexed) {
        if (found[i] case final identity?) identities[file.relativePath] = identity;
      }
      onProgress?.call(start + slice.length, needsHashing.length);
      await Future<void>.delayed(Duration.zero);
    }
    onProgress?.call(needsHashing.length, needsHashing.length);

    return reconcile(
      scanned: scanned,
      known: known,
      identify: (file) =>
          identities[file.relativePath] ?? _hasher.quickIdentify(file.file),
    );
  }

  /// Whether [file] has to be hashed, mirroring the fast path in [reconcile].
  static bool _needsIdentity(KnownFile? existing, ScannedFile file) {
    if (existing == null) return true;
    return !(_looksUnchanged(existing, file) &&
        existing.status == FileStatus.present);
  }

  /// Chooses which vanished row a new file most likely came from.
  ///
  /// Only reached when several vanished files share a payload hash, which
  /// means the library held duplicates. Filename is the strongest remaining
  /// hint - a move usually keeps the name - then exact size.
  static KnownFile _pickBestCandidate(
    List<KnownFile> candidates,
    ScannedFile file,
  ) {
    if (candidates.length == 1) return candidates.single;

    final sameName = candidates.where((k) =>
        (k.fileName ?? _basename(k.relativePath)).toLowerCase() ==
        file.fileName.toLowerCase());
    if (sameName.length == 1) return sameName.single;

    final pool = sameName.isEmpty ? candidates : sameName.toList();
    final sameSize = pool.where((k) => k.sizeBytes == file.sizeBytes);
    if (sameSize.isNotEmpty) return sameSize.first;
    return pool.first;
  }

  static String _basename(String relativePath) {
    final index = relativePath.lastIndexOf('/');
    return index < 0 ? relativePath : relativePath.substring(index + 1);
  }
}
