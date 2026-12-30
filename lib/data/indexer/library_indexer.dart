import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';

import '../../domain/credits/credit_resolver.dart';
import '../../domain/credits/credit_tokenizer.dart';
import '../../domain/credits/separator.dart';
import '../../domain/text/normalize.dart';
import '../../services/art/art_store.dart';
import '../db/database.dart';
import '../fs/art_sidecar.dart';
import '../fs/file_identity.dart';
import '../fs/file_reconciler.dart';
import '../fs/library_scanner.dart';
import '../metadata/tag_reader.dart';
import '../metadata/track_metadata.dart';
import 'catalog_writer.dart';
import 'search_indexer.dart';

/// Stage of an index run, for progress reporting.
enum IndexPhase {
  scanning,
  reconciling,
  readingTags,
  resolvingCredits,
  writing,
  artwork,
  indexingSearch,
  done,
}

/// Progress of an index run.
class IndexProgress {
  const IndexProgress({
    required this.phase,
    this.completed = 0,
    this.total = 0,
    this.detail,
  });

  final IndexPhase phase;
  final int completed;
  final int total;

  /// Usually the file being worked on.
  final String? detail;

  double get fraction => total == 0 ? 0 : (completed / total).clamp(0.0, 1.0);

  @override
  String toString() => 'IndexProgress(${phase.name} $completed/$total)';
}

/// What an index run did.
class IndexOutcome {
  IndexOutcome({required this.scanRunId, required this.folderId});

  final int scanRunId;
  final int? folderId;

  int filesSeen = 0;
  int filesAdded = 0;
  int filesUpdated = 0;
  int filesMoved = 0;
  int filesMissing = 0;
  int filesUnreadable = 0;

  int tracksCreated = 0;
  int artistsCreated = 0;
  int albumsCreated = 0;
  int imagesStored = 0;
  int creditsWritten = 0;
  int pendingCredits = 0;
  int aliasesLearned = 0;

  /// Whether the folder is on a memory card or drive that is not there.
  bool storageAway = false;

  Duration elapsed = Duration.zero;
  final List<String> problems = [];

  int get changeCount =>
      filesAdded + filesUpdated + filesMoved + filesMissing;

  @override
  String toString() => 'IndexOutcome(seen: $filesSeen, added: $filesAdded, '
      'updated: $filesUpdated, moved: $filesMoved, missing: $filesMissing, '
      'tracks: +$tracksCreated, artists: +$artistsCreated, '
      'pending: $pendingCredits, ${elapsed.inMilliseconds}ms)';
}

/// Whether [path] is on an Android memory card or USB drive that is not there.
///
/// Those are mounted as `/storage/<volume id>`; the phone's own storage is
/// `/storage/emulated`, which always is.
bool removableStorageAway(String path) {
  final volume = RegExp(r'^/storage/(?!emulated/|self/)[^/]+').stringMatch(path);
  return volume != null && !Directory(volume).existsSync();
}

/// What an album or song can take its picture from inside [file]: the declared
/// front cover, or else whatever comes first.
EmbeddedPicture? _coverIn(TagReader reader, File file) {
  final pictures =
      reader.tryRead(file, includePictures: true)?.pictures ?? const [];
  return pictures.where((pic) => pic.role == ImageRole.front).firstOrNull ??
      pictures.firstOrNull;
}

({TrackFileMetadata? metadata, String? error}) _tagsOf(
  TagReader reader,
  File file,
) {
  try {
    return (metadata: reader.read(file), error: null);
  } catch (e) {
    return (metadata: null, error: e.toString().split('\n').first);
  }
}

// The slow parts of a scan, each on another thread. Functions of their own,
// so that what crosses over is their arguments and nothing else.

Future<ScanResult> _walkInBackground(
  List<String> excludes,
  String path,
  bool recursive,
) =>
    Isolate.run(
      () => LibraryScanner(excludeGlobs: excludes).scan(path, recursive: recursive),
    );

Future<List<({TrackFileMetadata? metadata, String? error})>> _tagsInBackground(
  TagReader reader,
  List<File> files,
) =>
    Isolate.run(() => [for (final file in files) _tagsOf(reader, file)]);

Future<List<EmbeddedPicture?>> _coversInBackground(
  TagReader reader,
  List<File> files,
) =>
    Isolate.run(() => [for (final file in files) _coverIn(reader, file)]);

/// One file that needs its metadata written.
class _PendingFile {
  _PendingFile({
    required this.scanned,
    required this.identity,
    this.existingFileId,
    this.wasMissing = false,
  });

  final ScannedFile scanned;
  final FileIdentity identity;

  /// Null for a genuinely new file.
  final int? existingFileId;
  final bool wasMissing;

  TrackFileMetadata? metadata;
  String? error;

  // Filled in by the write pass, consumed by the artwork pass.
  int? trackId;
  int? albumId;
  int? mediaFileId;
  final List<int> mainArtistIds = [];
}

/// Indexes watched folders into the catalog.
///
/// Runs in two passes, which is what lets credit resolution reason about the
/// collection rather than one file at a time: every credit string is gathered
/// first, then resolved once the whole picture is available. See
/// docs/ARTIST-MATCHING.md.
class LibraryIndexer {
  LibraryIndexer({
    required this.db,
    required this.artStore,
    this.tagReader = const TagReader(),
    this.hasher = const FileHasher(),
    this.sidecarFinder = const ArtSidecarFinder(),
    this.resolverOptions = const ResolverOptions(),
    this.batchSize = 200,
    this.computeContentKeys = false,
    this.background = true,
  })  : writer = CatalogWriter(db),
        searchIndexer = SearchIndexer(db);

  final MarmeladeDatabase db;
  final ArtStore artStore;
  final TagReader tagReader;
  final FileHasher hasher;
  final ArtSidecarFinder sidecarFinder;
  final ResolverOptions resolverOptions;

  /// How many files to write per transaction.
  ///
  /// One transaction for a whole library would hold a write lock for minutes;
  /// one per file would fsync thousands of times.
  final int batchSize;

  /// Whether to hash the full audio payload of every indexed file.
  ///
  /// Off by default. The cheap key already drives move detection; the full key
  /// only *confirms* a match that was already very likely. Enabling it means
  /// reading every byte of the library - fine for a few hundred files,
  /// unreasonable for fifty thousand - so it is offered as a setting for people
  /// who want moves confirmed rather than merely inferred.
  final bool computeContentKeys;

  /// Whether files are read on another thread.
  ///
  /// Reading them on this one froze the app for as long as a memory card took
  /// to answer, and Android offers to close an app that is frozen for five
  /// seconds. Off only for a test whose reader keeps count, which it could not
  /// do from another thread.
  final bool background;

  final CatalogWriter writer;
  final SearchIndexer searchIndexer;

  Future<List<EmbeddedPicture?>> _covers(List<File> files) => background
      ? _coversInBackground(tagReader, files)
      : Future.value([for (final file in files) _coverIn(tagReader, file)]);

  /// How many files to read the tags of at a time. Also how often the progress
  /// moves on.
  static const _tagSlice = 32;

  /// How many files to read the pictures of at a time: few, because every one
  /// of them can be several megabytes.
  static const _coverSlice = 8;

  /// How many files between progress log lines.
  static const _logEvery = 64;

  /// How many directories between artwork progress log lines.
  static const _artworkLogEvery = 25;

  /// How many files to try for embedded art before giving up on an album.
  ///
  /// An album with neither a cover file nor embedded pictures should cost a
  /// couple of probes, not one full tag read per track.
  static const _maxEmbeddedAttemptsPerAlbum = 3;

  /// Registers a folder for indexing, or returns the existing row.
  Future<int> addFolder(String path, {String? displayName}) async {
    final normalized = p.normalize(p.absolute(path));
    final existing = await (db.select(db.libraryFolders)
          ..where((t) => t.path.equals(normalized)))
        .getSingleOrNull();
    if (existing != null) return existing.id;

    return db.into(db.libraryFolders).insert(
          LibraryFoldersCompanion.insert(
            path: normalized,
            displayName: Value(displayName),
          ),
        );
  }

  /// Indexes every enabled folder.
  Future<List<IndexOutcome>> indexAll({
    ScanTrigger trigger = ScanTrigger.manual,
    void Function(IndexProgress)? onProgress,
  }) async {
    final folders = await (db.select(db.libraryFolders)
          ..where((t) => t.enabled.equals(true))
          ..orderBy([(t) => OrderingTerm(expression: t.sortOrder)]))
        .get();

    final outcomes = <IndexOutcome>[];
    for (final folder in folders) {
      outcomes.add(await indexFolder(
        folder.id,
        trigger: trigger,
        onProgress: onProgress,
        rebuildSearch: false,
      ));
    }
    // One rebuild at the end rather than one per folder.
    onProgress?.call(const IndexProgress(phase: IndexPhase.indexingSearch));
    await searchIndexer.rebuildAll();
    onProgress?.call(const IndexProgress(phase: IndexPhase.done));
    return outcomes;
  }

  /// Indexes one folder.
  Future<IndexOutcome> indexFolder(
    int folderId, {
    ScanTrigger trigger = ScanTrigger.manual,
    void Function(IndexProgress)? onProgress,
    bool rebuildSearch = true,
  }) async {
    final started = DateTime.now();
    final folder = await (db.select(db.libraryFolders)
          ..where((t) => t.id.equals(folderId)))
        .getSingle();

    final scanRunId = await db.into(db.scanRuns).insert(
          ScanRunsCompanion.insert(
            folderId: Value(folderId),
            trigger: trigger,
          ),
        );
    final outcome = IndexOutcome(scanRunId: scanRunId, folderId: folderId);
    final log = AppLog.instance;
    log.info('scan started', tag: 'indexer', fields: {
      'folder': folder.path,
      'trigger': trigger.name,
      'scanRun': scanRunId,
      'rss': AppLog.formatBytes(AppLog.residentBytes()),
    });

    // A card that is out, or that a phone just switched on has not mounted yet,
    // is not a folder somebody emptied. Its songs stay as they are.
    if (removableStorageAway(folder.path)) {
      log.warn('storage is not mounted, scan skipped', tag: 'indexer', fields: {'folder': folder.path});
      outcome.storageAway = true;
      outcome.problems.add('The memory card is not in this device.');
      outcome.elapsed = DateTime.now().difference(started);
      await _finishScanRun(scanRunId, outcome, ScanStatus.completed);
      onProgress?.call(const IndexProgress(phase: IndexPhase.done));
      return outcome;
    }

    try {
      // ---- Scan ----
      onProgress?.call(IndexProgress(
        phase: IndexPhase.scanning,
        detail: folder.path,
      ));
      final excludes = (jsonDecode(folder.excludeGlobs) as List)
          .map((e) => e.toString())
          .toList();
      final walkStarted = DateTime.now();
      final scan = background
          ? await _walkInBackground(excludes, folder.path, folder.recursive)
          : LibraryScanner(excludeGlobs: excludes)
              .scan(folder.path, recursive: folder.recursive);
      outcome.filesSeen = scan.files.length;
      outcome.filesUnreadable = scan.unreadable.length;
      log.info('walk finished', tag: 'indexer', fields: {
        'audioFiles': scan.files.length,
        'unreadable': scan.unreadable.length,
        'ms': DateTime.now().difference(walkStarted).inMilliseconds,
      });

      for (final entry in scan.unreadable.entries) {
        await _recordIssue(
          scanRunId: scanRunId,
          kind: ScanIssueKind.unreadableFile,
          filePath: entry.key,
          message: entry.value,
        );
        outcome.problems.add('${p.basename(entry.key)}: ${entry.value}');
      }

      // ---- Reconcile ----
      onProgress?.call(const IndexProgress(phase: IndexPhase.reconciling));
      final known = await _loadKnownFiles(folderId);
      final reconcileStarted = DateTime.now();
      final plan = await FileReconciler(hasher: hasher).reconcileAsync(
        scanned: scan.files,
        known: known,
        background: background,
        onProgress: (done, total) => onProgress?.call(IndexProgress(
          phase: IndexPhase.reconciling,
          completed: done,
          total: total,
        )),
      );
      log.info('reconciled', tag: 'indexer', fields: {
        'known': known.length,
        'keep': plan.keep.length,
        'update': plan.update.length,
        'moves': plan.moves.length,
        'adds': plan.adds.length,
        'missing': plan.missing.length,
        'hashed': plan.hashedFiles,
        'ms': DateTime.now().difference(reconcileStarted).inMilliseconds,
      });

      outcome.filesAdded = plan.adds.length;
      outcome.filesUpdated = plan.update.length;
      outcome.filesMoved = plan.moves.length;
      outcome.filesMissing = plan.missing.length;

      await _applyCheapOperations(plan, outcome);

      // ---- Read tags ----
      final pending = <_PendingFile>[
        for (final move in plan.moves)
          // A moved file needs no reparse unless its tags changed too, which
          // shows up as a size change.
          if (move.scanned.sizeBytes != _sizeOf(known, move.id))
            _PendingFile(
              scanned: move.scanned,
              identity: move.identity,
              existingFileId: move.id,
            ),
        for (final update in plan.update)
          _PendingFile(
            scanned: update.scanned,
            identity: update.identity,
            existingFileId: update.id,
            wasMissing: update.wasMissing,
          ),
        for (final add in plan.adds)
          _PendingFile(scanned: add.scanned, identity: add.identity),
      ];

      final tagsStarted = DateTime.now();
      log.info('reading tags', tag: 'indexer',
          fields: {'files': pending.length});

      var read = 0;
      for (final slice in _chunks(pending, _tagSlice)) {
        onProgress?.call(IndexProgress(
          phase: IndexPhase.readingTags,
          completed: read,
          total: pending.length,
          detail: slice.first.scanned.fileName,
        ));
        // Logged before the read, so a hard crash leaves the files it may have
        // been about, rather than the last ones that succeeded.
        for (final file in slice) {
          log.trace('reading', tag: 'indexer',
              fields: {'file': file.scanned.relativePath});
        }

        final files = [for (final file in slice) file.scanned.file];
        final results = background
            ? await _tagsInBackground(tagReader, files)
            : [for (final file in files) _tagsOf(tagReader, file)];

        for (final (i, file) in slice.indexed) {
          file.metadata = results[i].metadata;
          file.error = results[i].error;
          if (file.error case final error?) {
            await _recordIssue(
              scanRunId: scanRunId,
              kind: ScanIssueKind.unsupportedFormat,
              filePath: file.scanned.file.path,
              message: error,
            );
            outcome.problems.add('${file.scanned.fileName}: $error');
          }
        }
        read += slice.length;
        if (read % _logEvery == 0) {
          log.debug('tag progress', tag: 'indexer', fields: {
            'done': read,
            'of': pending.length,
            'rss': AppLog.formatBytes(AppLog.residentBytes()),
          });
        }
      }

      log.info('tags read', tag: 'indexer', fields: {
        'files': pending.length,
        'failures': pending.where((f) => f.error != null).length,
        'ms': DateTime.now().difference(tagsStarted).inMilliseconds,
        'rss': AppLog.formatBytes(AppLog.residentBytes()),
      });

      // ---- Resolve credits across the whole batch ----
      onProgress?.call(const IndexProgress(phase: IndexPhase.resolvingCredits));
      final resolveStarted = DateTime.now();
      final resolver = await _buildResolver(pending);
      log.info('resolver ready', tag: 'indexer', fields: {
        'ms': DateTime.now().difference(resolveStarted).inMilliseconds,
      });

      // ---- Write ----
      final writeStarted = DateTime.now();
      var completed = 0;
      for (final chunk in _chunks(pending, batchSize)) {
        await db.transaction(() async {
          for (final file in chunk) {
            if (file.metadata == null) continue;
            await _writeFile(
              folderId: folderId,
              folderPath: folder.path,
              file: file,
              resolver: resolver,
              outcome: outcome,
            );
          }
        });
        completed += chunk.length;
        onProgress?.call(IndexProgress(
          phase: IndexPhase.writing,
          completed: completed,
          total: pending.length,
        ));
        log.debug('write batch', tag: 'indexer', fields: {
          'done': completed,
          'of': pending.length,
          'rss': AppLog.formatBytes(AppLog.residentBytes()),
        });
        // Let the UI breathe between transactions.
        await Future<void>.delayed(Duration.zero);
      }
      log.info('written', tag: 'indexer', fields: {
        'tracks': outcome.tracksCreated,
        'artists': outcome.artistsCreated,
        'albums': outcome.albumsCreated,
        'credits': outcome.creditsWritten,
        'ms': DateTime.now().difference(writeStarted).inMilliseconds,
      });

      // ---- Artwork ----
      onProgress?.call(const IndexProgress(phase: IndexPhase.artwork));
      final artStarted = DateTime.now();
      await _importArtwork(folder.path, pending, outcome);
      await _repairLooseTrackArtwork(folderId, outcome);
      await _repairAlbumArtwork(folderId, outcome);
      log.info('artwork imported', tag: 'indexer', fields: {
        'stored': outcome.imagesStored,
        'ms': DateTime.now().difference(artStarted).inMilliseconds,
        'rss': AppLog.formatBytes(AppLog.residentBytes()),
      });

      // ---- Search ----
      if (rebuildSearch) {
        onProgress?.call(const IndexProgress(phase: IndexPhase.indexingSearch));
        final searchStarted = DateTime.now();
        await searchIndexer.rebuildAll();
        log.info('search index rebuilt', tag: 'indexer', fields: {
          'ms': DateTime.now().difference(searchStarted).inMilliseconds,
        });
      }

      outcome.aliasesLearned = writer.aliasesAdded;
      outcome.elapsed = DateTime.now().difference(started);
      await _finishScanRun(scanRunId, outcome, ScanStatus.completed);
      await (db.update(db.libraryFolders)..where((t) => t.id.equals(folderId)))
          .write(LibraryFoldersCompanion(
        lastScanFinishedAt: Value(DateTime.now().toUtc()),
        lastScanDurationMs: Value(outcome.elapsed.inMilliseconds),
        trackedFileCount: Value(scan.files.length),
      ));

      log.info('scan finished', tag: 'indexer', fields: {
        'seen': outcome.filesSeen,
        'added': outcome.filesAdded,
        'moved': outcome.filesMoved,
        'missing': outcome.filesMissing,
        'pending': outcome.pendingCredits,
        'ms': outcome.elapsed.inMilliseconds,
        'rss': AppLog.formatBytes(AppLog.residentBytes()),
      });

      onProgress?.call(const IndexProgress(phase: IndexPhase.done));
      return outcome;
    } catch (e, stack) {
      log.error('scan failed', tag: 'indexer', error: e, stack: stack);
      outcome.elapsed = DateTime.now().difference(started);
      outcome.problems.add('$e');
      await _finishScanRun(
        scanRunId,
        outcome,
        ScanStatus.failed,
        errorMessage: '$e\n$stack',
      );
      rethrow;
    }
  }

  // ------------------------------------------------------------------ helpers

  Future<List<KnownFile>> _loadKnownFiles(int folderId) async {
    final rows = await (db.select(db.mediaFiles)
          ..where((t) => t.folderId.equals(folderId)))
        .get();
    return [
      for (final row in rows)
        KnownFile(
          id: row.id,
          relativePath: row.relativePath,
          fileName: row.fileName,
          sizeBytes: row.sizeBytes,
          modifiedAt: row.modifiedAt,
          status: row.status,
          quickKey: row.quickKey,
          contentKey: row.contentKey,
        ),
    ];
  }

  static int _sizeOf(List<KnownFile> known, int id) =>
      known.firstWhere((k) => k.id == id).sizeBytes;

  /// Applies the operations that need no tag parsing.
  Future<void> _applyCheapOperations(
    ReconciliationPlan plan,
    IndexOutcome outcome,
  ) async {
    final now = DateTime.now().toUtc();
    await db.transaction(() async {
      if (plan.keep.isNotEmpty) {
        await db.customStatement(
          'UPDATE media_files SET last_seen_at = ? WHERE id IN '
          '(${plan.keep.map((_) => '?').join(',')})',
          [now.millisecondsSinceEpoch ~/ 1000, ...plan.keep.map((k) => k.id)],
        );
      }

      for (final move in plan.moves) {
        // Repointing the row is the whole trick: the track, its rating, its
        // play count and its artwork all stay attached.
        await (db.update(db.mediaFiles)..where((t) => t.id.equals(move.id)))
            .write(MediaFilesCompanion(
          relativePath: Value(move.scanned.relativePath),
          fileName: Value(move.scanned.fileName),
          sizeBytes: Value(move.scanned.sizeBytes),
          modifiedAt: Value(move.scanned.modifiedAt),
          quickKey: Value(move.identity.quickKey),
          status: const Value(FileStatus.present),
          lastSeenAt: Value(now),
        ));
      }

      for (final missing in plan.missing) {
        // Marked, never deleted.
        await (db.update(db.mediaFiles)..where((t) => t.id.equals(missing.id)))
            .write(const MediaFilesCompanion(
          status: Value(FileStatus.missing),
        ));
      }
    });
  }

  /// Builds a resolver that knows both the library and this batch.
  Future<CreditResolver> _buildResolver(List<_PendingFile> pending) async {
    final separators = await _loadSeparators();
    final tokenizer = CreditTokenizer(separators);

    final vocabulary = await writer.loadVocabulary();
    final evidence = MapCreditEvidence();

    // Everything the library already knows, so a second folder cannot reach a
    // different conclusion than the first.
    await writer.seedEvidenceFromLibrary(evidence, tokenizer);

    // Then this batch, before anything is resolved.
    for (final file in pending) {
      final metadata = file.metadata;
      if (metadata == null) continue;
      for (final credit in metadata.mainCredits) {
        if (credit.isPreSplit) continue;
        evidence.observe(credit.value, tokenizer);
      }
      final albumArtist = metadata.albumArtistRaw;
      if (albumArtist != null) evidence.observe(albumArtist, tokenizer);
    }

    return CreditResolver(
      tokenizer: tokenizer,
      vocabulary: vocabulary,
      evidence: evidence,
      options: resolverOptions,
    );
  }

  /// Loads the user's separator configuration, falling back to the defaults.
  Future<List<SeparatorSpec>> _loadSeparators() async {
    final rows = await (db.select(db.separatorTokens)
          ..where((t) => t.enabled.equals(true))
          ..orderBy([(t) => OrderingTerm(expression: t.sortOrder)]))
        .get();
    if (rows.isEmpty) return defaultSeparators;
    return [
      for (final row in rows)
        SeparatorSpec(
          row.token,
          row.kind,
          requiresSpaces: row.requiresSpaces,
          isAmbiguous: row.isAmbiguous,
        ),
    ];
  }

  static Iterable<List<T>> _chunks<T>(List<T> items, int size) => [
        for (var i = 0; i < items.length; i += size)
          items.sublist(i, i + size > items.length ? items.length : i + size),
      ];

  // ------------------------------------------------------------ artwork pass

  /// Imports artwork for everything this run touched.
  ///
  /// Works a directory at a time, because artwork belongs to a folder far more
  /// often than to a file: one `cover.jpg` serves a whole album, and probing it
  /// once per folder instead of once per track is the difference between a fast
  /// scan and a slow one. Embedded pictures are therefore only extracted when
  /// the folder offered nothing, since decoding a multi-megabyte APIC frame
  /// per track is the expensive path -- except for a track with no album,
  /// which no folder cover ever reaches and whose own picture is the only
  /// artwork about it.
  Future<void> _importArtwork(
    String folderPath,
    List<_PendingFile> pending,
    IndexOutcome outcome,
  ) async {
    final byDirectory = <String, List<_PendingFile>>{};
    for (final file in pending) {
      if (file.metadata == null || file.trackId == null) continue;
      (byDirectory[p.dirname(file.scanned.file.path)] ??= []).add(file);
    }

    final log = AppLog.instance;
    log.info('importing artwork', tag: 'artwork', fields: {
      'directories': byDirectory.length,
      'files': pending.length,
    });

    final albumsHandled = <int>{};
    final artistsHandled = <int>{};

    /// Files already tried for embedded art, per album.
    ///
    /// Without a cap, an album with neither a cover file nor embedded pictures
    /// gets every one of its tracks re-parsed with picture loading on - and a
    /// twenty-track album then costs twenty full tag reads to learn the same
    /// nothing.
    final embeddedAttempts = <int, int>{};

    var directoriesDone = 0;
    final started = DateTime.now();

    for (final entry in byDirectory.entries) {
      // Yield per directory so the window keeps painting: everything below is
      // filesystem work with no natural suspension points.
      await Future<void>.delayed(Duration.zero);

      final front = _folderCover(Directory(entry.key));

      // An artist portrait may sit in this folder or in a
      // "[Collection] <Artist>" ancestor, which is how the convention shows up
      // in practice. Resolved once per directory and memoised, because
      // hundreds of album folders share the same few ancestors.
      final artistArt = _findArtistArtCached(entry.key, folderPath);

      // The portrait's target artists depend only on the directory, so this is
      // resolved here rather than per file. Doing it per file meant one
      // database query per track in the library.
      final portraitTargets = artistArt == null
          ? const <int>[]
          : artistArt.artistName != null
              ? await _artistIdsNamedCached(artistArt.artistName!)
              : const <int>[];

      for (final file in entry.value) {
        final albumId = file.albumId;

        // 1. Folder-level cover art, applied to the album.
        if (albumId != null && front != null && albumsHandled.add(albumId)) {
          final imageId = await _storeSidecarCached(front, outcome);
          if (imageId != null) {
            await writer.setAlbumImageIfAbsent(albumId, imageId);
          }
        }

        // 2. Embedded art.
        //
        // For a track on an album, only when the folder had nothing to
        // offer: one cover.jpg already serves the whole release, and
        // decoding a multi-megabyte APIC frame per track is the expensive
        // path this pass exists to avoid.
        //
        // For a track with no album, always. Step 1 only ever hands a folder
        // cover to an album, so a loose single in a folder that happens to
        // have one came away with nothing and fell through the artwork view
        // to its artist's portrait -- which is a picture of the person, not
        // of the song. The picture inside the file is the only artwork that
        // is actually about *this* track, and there is no album to keep it
        // on, so it is always worth the read.
        final loose = albumId == null;
        if (loose || (front == null && !albumsHandled.contains(albumId))) {
          final attempts = albumId == null ? 0 : (embeddedAttempts[albumId] ?? 0);
          if (attempts < _maxEmbeddedAttemptsPerAlbum) {
            if (albumId != null) embeddedAttempts[albumId] = attempts + 1;
            final imageId = await _importEmbeddedArt(file, outcome);
            if (imageId != null) {
              if (albumId != null) {
                albumsHandled.add(albumId);
                await writer.setAlbumImageIfAbsent(albumId, imageId);
              } else {
                // A loose single has nowhere else to keep its art.
                await writer.setTrackImageIfAbsent(file.trackId!, imageId);
              }
            }
          }
        }

        // 3. Artist portrait. When it came from a "[Collection] <Artist>"
        // folder it belongs to that artist alone; applying it to every artist
        // in the tree would hand the collection owner's photo to each guest.
        if (artistArt != null) {
          final targets =
              artistArt.artistName != null ? portraitTargets : file.mainArtistIds;
          for (final artistId in targets) {
            if (!artistsHandled.add(artistId)) continue;
            final imageId = await _storeSidecarCached(
              artistArt.candidate,
              outcome,
              role: ImageRole.artist,
            );
            if (imageId != null) {
              await writer.setArtistImageIfAbsent(artistId, imageId);
            }
          }
        }
      }

      directoriesDone++;
      if (directoriesDone % _artworkLogEvery == 0) {
        log.debug('artwork progress', tag: 'artwork', fields: {
          'directories': '$directoriesDone/${byDirectory.length}',
          'stored': outcome.imagesStored,
          'ms': DateTime.now().difference(started).inMilliseconds,
          'rss': AppLog.formatBytes(AppLog.residentBytes()),
        });
      }
    }
  }

  Future<int?> _storeSidecar(
    ArtCandidate candidate,
    IndexOutcome outcome, {
    ImageRole? role,
  }) async {
    final stored = await artStore.putFile(candidate.file);
    if (stored == null) return null;
    if (!stored.wasAlreadyStored) outcome.imagesStored++;
    return writer.upsertImage(
      sha256: stored.sha256,
      storedPath: stored.storedPath,
      mimeType: stored.mimeType,
      byteSize: stored.byteSize,
      width: stored.width,
      height: stored.height,
      kind: ImageKind.sidecar,
      role: role ?? ImageRole.front,
      sourceDescription: '${p.basename(candidate.file.path)} '
          '(${candidate.reason})',
    );
  }

  /// Fills in artwork for album-less tracks this scan did not otherwise
  /// touch.
  ///
  /// The pass above only ever sees files that were added, moved or changed,
  /// which is right for everything it does -- but it means a rule about
  /// where artwork goes only applies to music indexed after the rule
  /// existed. A loose single that was scanned before this one did came away
  /// with nothing, and nothing would ever go back for it.
  ///
  /// Narrow by construction: only tracks with no album *and* no picture, so
  /// it finds nothing at all once a library is in order, and a track drops
  /// out of the set the moment it gets a picture.
  ///
  /// Deliberately uncapped, after a cap made it useless. `LIMIT` with no
  /// cursor returns the *same* rows every time, so a library with more
  /// candidates than the cap re-read its first two hundred on every scan and
  /// never once reached the rest -- the tracks that needed it most being the
  /// ones added last. Measured on a real library, the two hundred it did
  /// read cost 127ms between them: rejecting a file with no picture is a
  /// header read, and the expensive part only happens for a file that has
  /// one, which then leaves this set for good.
  Future<void> _repairLooseTrackArtwork(
    int folderId,
    IndexOutcome outcome,
  ) async {
    final rows = await db.customSelect(
      '''
      SELECT t.id AS track_id, mf.id AS file_id,
        lf.path AS folder_path, mf.relative_path AS relative_path
      FROM tracks t
      JOIN media_files mf ON mf.track_id = t.id
      JOIN library_folders lf ON lf.id = mf.folder_id
      WHERE t.album_id IS NULL
        AND t.image_id IS NULL
        AND mf.status = 'present'
        AND mf.folder_id = ?1
      ''',
      variables: [Variable(folderId)],
      readsFrom: {db.tracks, db.mediaFiles, db.libraryFolders},
    ).get();
    if (rows.isEmpty) return;

    final started = DateTime.now();
    final log = AppLog.instance;
    log.info('looking for artwork on loose tracks', tag: 'artwork', fields: {
      'candidates': rows.length,
    });

    var found = 0;
    for (final slice in _chunks(rows, _coverSlice)) {
      // Relative paths are stored with forward slashes; Windows accepts them.
      final files = [
        for (final row in slice)
          File(
            '${row.read<String>('folder_path')}/'
            '${row.read<String>('relative_path')}',
          ),
      ];
      // One that is not there has no picture, like any other that cannot be
      // read.
      final covers = await _covers(files);
      for (final (i, row) in slice.indexed) {
        final cover = covers[i];
        if (cover == null) continue;
        final imageId = await _storeEmbedded(
          cover,
          files[i],
          outcome,
          sourceFileId: row.read<int>('file_id'),
        );
        if (imageId == null) continue;
        await writer.setTrackImageIfAbsent(row.read<int>('track_id'), imageId);
        found++;
      }
    }

    log.info('loose track artwork', tag: 'artwork', fields: {
      'checked': rows.length,
      'found': found,
      'ms': DateTime.now().difference(started).inMilliseconds,
    });
  }

  /// Fills in the covers of albums that came out of an earlier scan without
  /// one.
  ///
  /// Songs are written first and their artwork after, so a scan that was cut
  /// short in between -- a phone closes an app it thinks is stuck -- left
  /// albums that no later scan would look at again, their files being
  /// unchanged. Once a library is in order this finds only the few albums that
  /// have no picture anywhere.
  Future<void> _repairAlbumArtwork(int folderId, IndexOutcome outcome) async {
    final rows = await db.customSelect(
      '''
      SELECT t.album_id AS album_id, mf.id AS file_id,
        lf.path AS folder_path, mf.relative_path AS relative_path
      FROM albums al
      JOIN tracks t ON t.album_id = al.id
      JOIN media_files mf ON mf.track_id = t.id
      JOIN library_folders lf ON lf.id = mf.folder_id
      WHERE al.image_id IS NULL
        AND mf.status = 'present'
        AND mf.folder_id = ?1
      ORDER BY t.album_id, COALESCE(t.disc_no, 1), COALESCE(t.track_no, 0), mf.id
      ''',
      variables: [Variable(folderId)],
      readsFrom: {db.albums, db.tracks, db.mediaFiles, db.libraryFolders},
    ).get();
    if (rows.isEmpty) return;

    final byAlbum = <int, List<QueryRow>>{};
    for (final row in rows) {
      final files = byAlbum[row.read<int>('album_id')] ??= [];
      if (files.length < _maxEmbeddedAttemptsPerAlbum) files.add(row);
    }

    var found = 0;
    for (final MapEntry(key: albumId, value: files) in byAlbum.entries) {
      // Lets the window go on painting.
      await Future<void>.delayed(Duration.zero);
      for (final row in files) {
        final file = File(
          '${row.read<String>('folder_path')}/'
          '${row.read<String>('relative_path')}',
        );
        final front = _folderCover(file.parent);
        var imageId =
            front == null ? null : await _storeSidecarCached(front, outcome);
        if (imageId == null) {
          final cover = (await _covers([file])).single;
          if (cover != null) {
            imageId = await _storeEmbedded(
              cover,
              file,
              outcome,
              sourceFileId: row.read<int>('file_id'),
            );
          }
        }
        if (imageId == null) continue;
        await writer.setAlbumImageIfAbsent(albumId, imageId);
        found++;
        break;
      }
    }

    AppLog.instance.info('album artwork', tag: 'artwork', fields: {
      'withoutCover': byAlbum.length,
      'found': found,
    });
  }

  /// The image in [directory] that is the cover of the album in it.
  ArtCandidate? _folderCover(Directory directory) {
    // A "[Collection] <Artist>" folder is the artist's, not an album's: songs
    // sit loose in it beside the artist's portrait, whatever album their tags
    // name. Only a picture *named* as a cover is one there; the folder's one
    // unnamed image is far likelier the artist than the album.
    final artistsFolder =
        ArtSidecarFinder.artistNameFromFolder(p.basename(directory.path)) != null;
    return sidecarFinder
        .forAlbumFolder(directory)
        .where((c) =>
            c.role == ImageRole.front ||
            (c.role == ImageRole.other && !artistsFolder))
        .firstOrNull;
  }

  Future<int?> _importEmbeddedArt(
    _PendingFile file,
    IndexOutcome outcome,
  ) async {
    final source = file.scanned.file;
    final cover = (await _covers([source])).single;
    if (cover == null) return null;
    return _storeEmbedded(cover, source, outcome, sourceFileId: file.mediaFileId);
  }

  Future<int?> _storeEmbedded(
    EmbeddedPicture picture,
    File source,
    IndexOutcome outcome, {
    int? sourceFileId,
  }) async {
    final stored = await artStore.putBytes(picture.bytes);
    if (stored == null) return null;
    if (!stored.wasAlreadyStored) outcome.imagesStored++;

    return writer.upsertImage(
      sha256: stored.sha256,
      storedPath: stored.storedPath,
      mimeType: stored.mimeType,
      byteSize: stored.byteSize,
      width: stored.width,
      height: stored.height,
      kind: ImageKind.embedded,
      role: picture.role,
      sourceFileId: sourceFileId,
      sourceDescription: 'embedded in ${p.basename(source.path)}',
    );
  }

  /// Looks for an artist portrait here, then in each ancestor up to the
  /// library root.
  ///
  /// [artistName] is set when the containing folder names its artist, as
  /// `[Collection] <Artist>` does. That turns the portrait from "some artist in
  /// this tree" into "this specific artist", which is the difference between
  /// getting it right and handing one artist's photo to everyone they ever
  /// collaborated with.
  ({ArtCandidate candidate, String? artistName})? _findArtistArt(
    String directory,
    String folderRoot,
  ) {
    var current = directory;
    for (var depth = 0; depth < 6; depth++) {
      final found = sidecarFinder.forArtistFolder(Directory(current));
      if (found.isNotEmpty) {
        return (
          candidate: found.first,
          artistName: ArtSidecarFinder.artistNameFromFolder(
            p.basename(current),
          ),
        );
      }

      if (p.equals(current, folderRoot)) break;
      final parent = p.dirname(current);
      if (parent == current) break;
      current = parent;
    }
    return null;
  }

  // ---------------------------------------------------- artwork memoisation

  /// Portrait lookups per directory.
  final _artistArtCache =
      <String, ({ArtCandidate candidate, String? artistName})?>{};

  /// Artist ids per collection-folder name.
  final _artistIdsCache = <String, List<int>>{};

  /// Stored image ids per source file path.
  ///
  /// One portrait typically serves a whole collection, and without this it
  /// would be re-read and re-hashed once per artist that references it.
  final _storedImageCache = <String, int?>{};

  /// [_findArtistArt], memoised by directory.
  ({ArtCandidate candidate, String? artistName})? _findArtistArtCached(
    String directory,
    String folderRoot,
  ) =>
      _artistArtCache.putIfAbsent(
        directory,
        () => _findArtistArt(directory, folderRoot),
      );

  /// [_artistIdsNamed], memoised by name.
  Future<List<int>> _artistIdsNamedCached(String name) async {
    final cached = _artistIdsCache[name];
    if (cached != null) return cached;
    final ids = await _artistIdsNamed(name);
    _artistIdsCache[name] = ids;
    return ids;
  }

  /// [_storeSidecar], memoised by source path.
  Future<int?> _storeSidecarCached(
    ArtCandidate candidate,
    IndexOutcome outcome, {
    ImageRole? role,
  }) async {
    final key = '${candidate.file.path}|${role?.name ?? ''}';
    if (_storedImageCache.containsKey(key)) return _storedImageCache[key];
    final id = await _storeSidecar(candidate, outcome, role: role);
    _storedImageCache[key] = id;
    return id;
  }

  /// Artists whose canonical name or an alias matches [name].
  Future<List<int>> _artistIdsNamed(String name) async {
    final key = normalizeKey(name);
    if (key.isEmpty) return const [];
    final rows = await db.customSelect(
      'SELECT id FROM artists WHERE name_key = ? '
      'UNION '
      'SELECT artist_id AS id FROM artist_aliases WHERE alias_key = ?',
      variables: [Variable(key), Variable(key)],
    ).get();
    return rows.map((r) => r.read<int>('id')).toList();
  }

  // -------------------------------------------------------------- write pass

  /// Writes one file's metadata: album, track, credits, tags and the file row.
  Future<void> _writeFile({
    required int folderId,
    required String folderPath,
    required _PendingFile file,
    required CreditResolver resolver,
    required IndexOutcome outcome,
  }) async {
    final md = file.metadata!;
    final scanned = file.scanned;
    final title = md.title ?? _titleFromFileName(scanned.fileName);

    // ---- Album artist ----
    int? albumArtistId;
    var isVariousArtists = false;
    final albumArtistRaw = md.albumArtistRaw;
    if (albumArtistRaw != null) {
      final resolution = resolver.resolve(albumArtistRaw);
      if (resolution.outcome == ResolutionOutcome.compilation) {
        // "Various Artists" describes the release, not a performer.
        isVariousArtists = true;
      } else if (resolution.isActionable && resolution.credits.isNotEmpty) {
        final primary = resolution.credits.first;
        final upserted = await writer.upsertArtist(
          primary.creditedAs,
          candidateIds: primary.candidateArtistIds,
          aliases: primary.aliases,
        );
        albumArtistId = upserted.id;
        if (upserted.created) outcome.artistsCreated++;
      }
    }

    // ---- Album ----
    int? albumId;
    if (md.albumTitle != null) {
      final album = await writer.upsertAlbum(
        title: md.albumTitle!,
        albumArtistId: albumArtistId,
        year: md.year,
        month: md.month,
        day: md.day,
        totalTracks: md.trackTotal,
        totalDiscs: md.discTotal,
        folderHint: p.dirname(scanned.file.path),
        isVariousArtists: isVariousArtists,
        kind: md.isCompilation ? AlbumKind.compilation : AlbumKind.unknown,
      );
      albumId = album.id;
      if (album.created) outcome.albumsCreated++;
      if (albumArtistId != null) {
        await writer.upsertAlbumCredit(
          albumId: albumId,
          artistId: albumArtistId,
          creditedAs: albumArtistRaw,
        );
      }
    }
    file.albumId = albumId;

    // ---- Track ----
    var trackId = file.existingFileId == null
        ? null
        : await _trackIdOfFile(file.existingFileId!);

    trackId ??= await writer.findExistingTrack(
      contentKey: file.identity.contentKey,
      title: title,
      albumId: albumId,
      trackNo: md.trackNo,
      discNo: md.discNo,
      durationMs: md.duration?.inMilliseconds,
    );

    if (trackId == null) {
      trackId = await writer.insertTrack(
        title: title,
        albumId: albumId,
        trackNo: md.trackNo,
        discNo: md.discNo,
        durationMs: md.duration?.inMilliseconds,
        year: md.year,
        bpm: md.bpm,
        initialKey: md.initialKey,
        comment: md.comment,
        rating: md.rating,
      );
      outcome.tracksCreated++;
    } else {
      await writer.refreshTrack(
        trackId,
        title: title,
        albumId: albumId,
        trackNo: md.trackNo,
        discNo: md.discNo,
        durationMs: md.duration?.inMilliseconds,
        year: md.year,
      );
    }
    file.trackId = trackId;

    await _writeCredits(
      trackId: trackId,
      metadata: md,
      resolver: resolver,
      file: file,
      outcome: outcome,
    );
    await _writeTags(trackId, md);

    // Lyrics that travelled inside the file.
    if (md.lyrics != null) {
      await db.into(db.lyrics).insert(
            LyricsCompanion.insert(
              trackId: trackId,
              format: const Value(LyricsFormat.plainText),
              content: Value(md.lyrics),
              source: const Value(DataSource.fileMetadata),
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }

    file.mediaFileId = await _writeMediaFile(
      folderId: folderId,
      file: file,
      trackId: trackId,
      metadata: md,
    );
  }

  /// Resolves and writes every artist credit on a track.
  Future<void> _writeCredits({
    required int trackId,
    required TrackFileMetadata metadata,
    required CreditResolver resolver,
    required _PendingFile file,
    required IndexOutcome outcome,
  }) async {
    final companions = <TrackCreditsCompanion>[];
    var sortOrder = 0;

    for (final raw in metadata.credits) {
      // A field that already listed its artists separately is authoritative.
      // Running heuristics over it could only make a well-tagged file worse.
      if (raw.isPreSplit) {
        // Even so, a compilation marker is not a performer. Taggers put
        // "Various Artists" in artist fields often enough that skipping this
        // check creates a phantom artist with hundreds of tracks.
        if (compilationMarkers.contains(normalizeKey(raw.value))) continue;

        final upserted = await writer.upsertArtist(raw.value);
        final artistId = upserted.id;
        if (upserted.created) outcome.artistsCreated++;
        companions.add(TrackCreditsCompanion.insert(
          trackId: trackId,
          artistId: artistId,
          role: Value(raw.role),
          sortOrder: Value(sortOrder++),
          creditedAs: Value(raw.value),
          source: const Value(DataSource.fileMetadata),
          confidence: const Value(1),
        ));
        if (raw.role == CreditRole.mainArtist) file.mainArtistIds.add(artistId);
        continue;
      }

      final resolution = resolver.resolve(raw.value);
      if (resolution.outcome == ResolutionOutcome.compilation ||
          resolution.outcome == ResolutionOutcome.empty) {
        continue;
      }

      if (resolution.outcome == ResolutionOutcome.needsReview) {
        // Park the decision rather than guess. The conservative reading is
        // still applied, so the track is never left without an artist.
        await writer.recordPendingCredit(
          trackId: trackId,
          rawCredit: raw.value,
          suggestionsJson: _encodeSuggestions(resolution),
        );
        outcome.pendingCredits++;
      }

      for (final credit in resolution.credits) {
        final upserted = await writer.upsertArtist(
          credit.creditedAs,
          candidateIds: credit.candidateArtistIds,
          aliases: credit.aliases,
        );
        final artistId = upserted.id;
        if (upserted.created) outcome.artistsCreated++;

        // A split keeps the field's own role for its lead parts, so a composer
        // field listing two people yields two composers, while a "feat."
        // inside it still yields a guest credit.
        final role = credit.role == SegmentRole.main
            ? raw.role
            : creditRoleFor(credit.role);

        companions.add(TrackCreditsCompanion.insert(
          trackId: trackId,
          artistId: artistId,
          role: Value(role),
          sortOrder: Value(sortOrder++),
          creditedAs: Value(credit.creditedAs),
          source: Value(_sourceFor(resolution.outcome)),
          confidence: Value(resolution.confidence),
        ));
        if (role == CreditRole.mainArtist) file.mainArtistIds.add(artistId);
      }
    }

    await writer.replaceTrackCredits(trackId, companions);
    outcome.creditsWritten += companions.length;
  }

  static DataSource _sourceFor(ResolutionOutcome outcome) => switch (outcome) {
        ResolutionOutcome.split ||
        ResolutionOutcome.aliasPair =>
          DataSource.inferredFromSplit,
        _ => DataSource.fileMetadata,
      };

  static String _encodeSuggestions(CreditResolution resolution) => jsonEncode({
        'raw': resolution.raw,
        'reason': resolution.reason,
        'confidence': resolution.confidence,
        'applied': [
          for (final c in resolution.credits)
            {'creditedAs': c.creditedAs, 'role': c.role.name},
        ],
        'alternative': [
          for (final c in resolution.alternative)
            {
              'creditedAs': c.creditedAs,
              'role': c.role.name,
              'artistIds': c.candidateArtistIds,
            },
        ],
      });

  /// Writes genre and language tags into their system categories.
  Future<void> _writeTags(int trackId, TrackFileMetadata metadata) async {
    final tagIds = <int>[];

    if (metadata.genres.isNotEmpty) {
      final categoryId =
          await writer.upsertTagCategory(systemTagCategoryGenre, 'Genre');
      for (final genre in metadata.genres) {
        tagIds.add(await writer.upsertTag(name: genre, categoryId: categoryId));
      }
    }
    if (metadata.languages.isNotEmpty) {
      final categoryId =
          await writer.upsertTagCategory(systemTagCategoryLanguage, 'Language');
      for (final language in metadata.languages) {
        tagIds.add(await writer.upsertTag(
          name: _prettyLanguage(language),
          categoryId: categoryId,
        ));
      }
    }

    if (tagIds.isNotEmpty) {
      await writer.replaceMetadataTags(trackId, tagIds);
    }
  }

  /// Inserts or updates the `media_files` row.
  Future<int> _writeMediaFile({
    required int folderId,
    required _PendingFile file,
    required int trackId,
    required TrackFileMetadata metadata,
  }) async {
    final scanned = file.scanned;
    final contentKey = computeContentKeys
        ? (file.identity.contentKey ?? _tryContentKey(scanned.file))
        : file.identity.contentKey;
    final now = DateTime.now().toUtc();

    final values = MediaFilesCompanion(
      folderId: Value(folderId),
      relativePath: Value(scanned.relativePath),
      fileName: Value(scanned.fileName),
      extension: Value(scanned.extension),
      sizeBytes: Value(scanned.sizeBytes),
      modifiedAt: Value(scanned.modifiedAt),
      quickKey: Value(file.identity.quickKey),
      contentKey: Value(contentKey),
      codec: Value(metadata.codec),
      bitrate: Value(metadata.bitrate),
      sampleRate: Value(metadata.sampleRate),
      channels: Value(metadata.channels),
      bitDepth: Value(metadata.bitDepth),
      lossless: Value(metadata.lossless),
      durationMs: Value(metadata.duration?.inMilliseconds),
      replayGainDb: Value(metadata.replayGainDb),
      replayGainPeak: Value(metadata.replayGainPeak),
      status: const Value(FileStatus.present),
      trackId: Value(trackId),
      lastSeenAt: Value(now),
      lastIndexedAt: Value(now),
      errorMessage: const Value(null),
    );

    final existingId = file.existingFileId;
    if (existingId != null) {
      await (db.update(db.mediaFiles)..where((t) => t.id.equals(existingId)))
          .write(values);
      return existingId;
    }
    return db
        .into(db.mediaFiles)
        .insert(values.copyWith(firstSeenAt: Value(now)));
  }

  String? _tryContentKey(File file) {
    try {
      return hasher.contentKey(file);
    } on FileSystemException {
      return null;
    }
  }

  Future<int?> _trackIdOfFile(int mediaFileId) async {
    final row = await (db.select(db.mediaFiles)
          ..where((t) => t.id.equals(mediaFileId)))
        .getSingleOrNull();
    return row?.trackId;
  }

  /// Derives a title from a filename when the file carries no tags.
  ///
  /// Strips the extension and a leading track number, and nothing else. In
  /// particular it does not try to read an artist out of an
  /// "Artist - Title" filename: that pattern is real but so are titles
  /// containing a dash, and inventing an artist produces plausible nonsense
  /// that is then hard to notice and correct. An untagged file gets a title and
  /// no credits, which is honest and easy to fix.
  ///
  /// The number is capped at three digits so a title opening with a year
  /// survives. A title genuinely starting with a small number - "99
  /// Luftballons" - does lose it, which is the accepted cost of handling the
  /// far more common "07 Title" convention. Only untagged files reach here.
  static String _titleFromFileName(String fileName) {
    var stem = p.basenameWithoutExtension(fileName);
    final stripped =
        stem.replaceFirst(RegExp(r'^\s*\d{1,3}\s*[-._)]?\s+'), '');
    // Never strip everything away, and never leave a fragment.
    if (stripped.length >= 2 && !RegExp(r'^\d').hasMatch(stripped)) {
      stem = stripped;
    }
    stem = stem.replaceAll(RegExp(r'\s+'), ' ').trim();
    return stem.isEmpty ? fileName : stem;
  }

  /// Turns a language tag into something worth showing on a chip.
  static String _prettyLanguage(String code) {
    final normalized = code.trim().toLowerCase();
    const names = <String, String>{
      'eng': 'English', 'en': 'English',
      'jpn': 'Japanese', 'ja': 'Japanese',
      'fra': 'French', 'fre': 'French', 'fr': 'French',
      'deu': 'German', 'ger': 'German', 'de': 'German',
      'spa': 'Spanish', 'es': 'Spanish',
      'ita': 'Italian', 'it': 'Italian',
      'kor': 'Korean', 'ko': 'Korean',
      'zho': 'Chinese', 'chi': 'Chinese', 'zh': 'Chinese',
      'rus': 'Russian', 'ru': 'Russian',
      'por': 'Portuguese', 'pt': 'Portuguese',
      'nld': 'Dutch', 'dut': 'Dutch', 'nl': 'Dutch',
      'swe': 'Swedish', 'sv': 'Swedish',
      'pol': 'Polish', 'pl': 'Polish',
      'zxx': 'Instrumental',
    };
    return names[normalized] ?? code.trim();
  }

  Future<void> _recordIssue({
    required int scanRunId,
    required ScanIssueKind kind,
    String? filePath,
    required String message,
    String? detail,
  }) =>
      db.into(db.scanIssues).insert(
            ScanIssuesCompanion.insert(
              scanRunId: Value(scanRunId),
              kind: kind,
              filePath: Value(filePath),
              message: message,
              detail: Value(detail),
            ),
          );

  Future<void> _finishScanRun(
    int scanRunId,
    IndexOutcome outcome,
    ScanStatus status, {
    String? errorMessage,
  }) =>
      (db.update(db.scanRuns)..where((t) => t.id.equals(scanRunId)))
          .write(ScanRunsCompanion(
        status: Value(status),
        finishedAt: Value(DateTime.now().toUtc()),
        filesSeen: Value(outcome.filesSeen),
        filesAdded: Value(outcome.filesAdded),
        filesUpdated: Value(outcome.filesUpdated),
        filesMoved: Value(outcome.filesMoved),
        filesMissing: Value(outcome.filesMissing),
        errorCount: Value(outcome.problems.length),
        errorMessage: Value(errorMessage),
      ));
}
