/// Progress and outcome types shared by export, import and sync.
///
/// Plain Dart with no Flutter imports, matching `IndexProgress`: the phase to
/// label mapping lives in the widget, so these stay usable from a
/// command-line tool and testable without a binding.
library;

import '../../l10n/tr.dart';

/// Stage of a transfer job.
enum TransferPhase {
  readingLibrary,
  writingBundle,
  copyingArtwork,
  copyingAudio,
  readingBundle,
  matchingTracks,
  merging,
  rebuildingIndex,
  done,
}

/// Progress of a transfer job.
class TransferProgress {
  const TransferProgress({
    required this.phase,
    this.completed = 0,
    this.total = 0,
    this.detail,
  });

  final TransferPhase phase;
  final int completed;
  final int total;

  /// Usually what is being worked on: a track title, a machine name.
  final String? detail;

  /// Zero when there is no total to divide by, which the UI reads as
  /// "indeterminate" rather than as 0%.
  double get fraction => total == 0 ? 0 : (completed / total).clamp(0.0, 1.0);

  @override
  String toString() => 'TransferProgress(${phase.name} $completed/$total)';
}

/// How much of the library to put in a bundle.
///
/// Metadata always travels. The two heavy things are opt-in, because a bundle
/// often goes somewhere metered -- a cloud folder that syncs over a phone
/// tether, a USB stick with other things on it.
class TransferExportOptions {
  const TransferExportOptions({
    this.includeArtwork = true,
    this.includeAudio = false,
    this.includeHome = true,
  });

  /// Copy the artwork store's files for every image the bundle references.
  /// Cheap next to audio -- a few MB for a large library -- and without it a
  /// picture someone chose by hand does not travel.
  final bool includeArtwork;

  /// Copy the audio files themselves. Off by default: this turns a bundle of
  /// a few megabytes into one the size of the music.
  final bool includeAudio;

  /// Send the home page: its sections, what is on them, and the pictures
  /// chosen for collections.
  ///
  /// On by default and weightless -- a few kilobytes of JSON plus whatever
  /// artwork was hand-picked -- but opt-out, because a home page is a
  /// personal arrangement and sending somebody a bundle is not always the
  /// same as syncing your own two machines.
  final bool includeHome;
}

/// What an importer does when both machines have a value for the same field.
enum TransferConflictPolicy {
  /// Keep what is here, and only fill in what is missing. The default,
  /// because a bundle can be older than the local edits and nothing in the
  /// schema reliably says which came first.
  keepMine,

  /// Take the bundle's value wherever it has one. For "I did the real work
  /// over there, bring it here".
  preferTheirs,
}

/// How hard to try when matching a bundle's track to a local one.
enum TransferMatchMode {
  /// Only the same audio: the payload fingerprint, or a file of the same
  /// name, size and length. What you want when the files were copied.
  sameFiles,

  /// Also accept a title, album and track-number match, so a re-encoded or
  /// re-downloaded copy of the same song still finds its ratings and tags.
  alsoByTags,
}

/// The knobs an import run offers.
class TransferImportOptions {
  const TransferImportOptions({
    this.conflicts = TransferConflictPolicy.keepMine,
    this.matching = TransferMatchMode.sameFiles,
    this.importPlaylists = true,
    this.importArtwork = true,
    this.importHome = true,
    this.importPlayCounts = true,
    this.importAudio = true,
    this.audioDestination,
    this.settlesSongs = false,
  });

  final TransferConflictPolicy conflicts;

  /// Whether what the bundle says about a song replaces what is here, its
  /// artists included, while [conflicts] goes on for everything else. For a
  /// bundle that holds only what somebody picked.
  final bool settlesSongs;
  final TransferMatchMode matching;
  final bool importPlaylists;
  final bool importArtwork;

  /// Take the bundle's home page. Under [TransferConflictPolicy.keepMine]
  /// this only adds sections this machine does not already have by name;
  /// under `preferTheirs` a section of the same name is rebuilt from the
  /// bundle. Neither ever deletes a section the bundle does not mention.
  final bool importHome;

  /// Play and skip counts merge by taking the larger of the two, which is the
  /// only honest option: they are counters, and neither side's history is
  /// wrong.
  final bool importPlayCounts;

  /// Copy the music the bundle carries into the library.
  ///
  /// On, unlike the export side, and the asymmetry is deliberate: including
  /// audio in a bundle costs upload and disk on a shared folder, so it is
  /// asked for explicitly. Having asked for it, being handed the files and
  /// then leaving them in the bundle -- for someone to drag into place by
  /// hand before the metadata has anything to attach to -- is not a
  /// meaningful choice, it is an unfinished job.
  final bool importAudio;

  /// One knob changed, the rest carried over.
  ///
  /// The dialog used to rebuild this by listing every field at each switch,
  /// which quietly drops any field added later -- toggling "include
  /// playlists" would have reset where the music was going.
  TransferImportOptions copyWith({
    TransferConflictPolicy? conflicts,
    TransferMatchMode? matching,
    bool? importPlaylists,
    bool? importArtwork,
    bool? importHome,
    bool? importPlayCounts,
    bool? importAudio,
    String? audioDestination,
  }) =>
      TransferImportOptions(
        conflicts: conflicts ?? this.conflicts,
        matching: matching ?? this.matching,
        importPlaylists: importPlaylists ?? this.importPlaylists,
        importArtwork: importArtwork ?? this.importArtwork,
        importHome: importHome ?? this.importHome,
        importPlayCounts: importPlayCounts ?? this.importPlayCounts,
        importAudio: importAudio ?? this.importAudio,
        audioDestination: audioDestination ?? this.audioDestination,
        settlesSongs: settlesSongs,
      );

  /// Which library folder the music lands in.
  ///
  /// Null means the only folder there is. A machine with several is asked,
  /// and a machine with none cannot receive music at all until it has one --
  /// the import flow says so rather than quietly bringing in metadata for
  /// files that will never exist.
  final String? audioDestination;
}

/// A track in a bundle that this machine does not have.
///
/// Not an error: it is the normal state right after tagging new music
/// elsewhere. Reported so the UI can say "copy the files over and import
/// again", which is the actual fix.
class TransferMissingTrack {
  const TransferMissingTrack({required this.title, this.artist, this.album});

  final String title;
  final String? artist;
  final String? album;

  String describe() {
    final parts = [
      if (artist != null && artist!.isNotEmpty) artist!,
      title,
      if (album != null && album!.isNotEmpty) '($album)',
    ];
    return parts.join(' - ');
  }
}

/// What an import did, or -- for a preview run -- what it would do.
///
/// Every counter is "rows actually changed", not "rows considered", so a
/// second import of the same bundle reports zeros. That is the property that
/// makes it safe to press the button twice.
class TransferReport {
  TransferReport({required this.origin, required this.exportedAt, this.preview = false});

  /// Which machine the bundle came from, for the summary line.
  final String origin;
  final DateTime exportedAt;

  /// True when nothing was written: the whole run happened inside a
  /// transaction that was rolled back.
  final bool preview;

  int artistsCreated = 0;
  int artistsUpdated = 0;
  int albumsCreated = 0;
  int albumsUpdated = 0;
  int tracksMatched = 0;

  /// Songs that came from another device with their file, and the files that
  /// came: a song that was only missing its file is not a new one.
  int tracksCreated = 0;
  int filesReceived = 0;
  int tracksUpdated = 0;
  int tagsCreated = 0;
  int tagLinksAdded = 0;
  int aliasesAdded = 0;
  int creditsAdded = 0;
  int linksAdded = 0;
  int membershipsAdded = 0;

  /// Franchises, and who plays which character.
  int copyrightsCreated = 0;
  int copyrightsUpdated = 0;
  int voicesAdded = 0;

  /// Songs said to be about someone ("theme of").
  int subjectsAdded = 0;

  /// A franchise's parts, and songs given a place in one.
  int partsCreated = 0;
  int partsUpdated = 0;
  int partPlacesAdded = 0;

  /// Ways between places on a map.
  int partLinksAdded = 0;

  /// Version groups, and songs given a place in one.
  int versionGroupsCreated = 0;
  int versionGroupsUpdated = 0;
  int versionPlacesAdded = 0;

  /// Looks chosen for a kind of version that this machine had none for.
  int versionLooksAdded = 0;
  int playlistsCreated = 0;
  int playlistsUpdated = 0;
  int playlistItemsAdded = 0;
  int imagesAdded = 0;
  int artworkAttached = 0;
  int lyricsAdded = 0;
  int splitRulesAdded = 0;
  int separatorsAdded = 0;

  int homeSectionsAdded = 0;
  int homeSectionsUpdated = 0;

  /// Sections this machine already had, left exactly as they were. Counted
  /// rather than silently passed over: "your home page is unchanged" is a
  /// result, and one somebody may not have expected.
  int homeSectionsSkipped = 0;

  int homeItemsAdded = 0;

  /// Tiles pointing at something this machine does not have.
  int homeItemsSkipped = 0;

  /// Fields where both sides had a different value and the local one was
  /// kept. Surfaced so "nothing happened" is never a silent outcome.
  int conflictsKept = 0;

  /// Music files copied out of the bundle into the library, and files the
  /// destination already had.
  ///
  /// Separate from the metadata counters because they happen before the
  /// merge and outside its transaction -- a copied file stays copied whether
  /// or not the rest of the run is rolled back, which is also why a preview
  /// copies nothing.
  int audioCopied = 0;
  int audioAlreadyHere = 0;

  /// Tracks the bundle knows about that are not on this machine.
  final List<TransferMissingTrack> missingTracks = [];

  /// Anything that went wrong without stopping the run.
  final List<String> problems = [];

  int get changeCount =>
      artistsCreated +
      artistsUpdated +
      albumsCreated +
      albumsUpdated +
      tracksCreated +
      filesReceived +
      tracksUpdated +
      tagsCreated +
      tagLinksAdded +
      aliasesAdded +
      creditsAdded +
      linksAdded +
      membershipsAdded +
      copyrightsCreated +
      copyrightsUpdated +
      voicesAdded +
      subjectsAdded +
      partsCreated +
      partsUpdated +
      partPlacesAdded +
      partLinksAdded +
      versionGroupsCreated +
      versionGroupsUpdated +
      versionPlacesAdded +
      versionLooksAdded +
      playlistsCreated +
      playlistsUpdated +
      playlistItemsAdded +
      imagesAdded +
      artworkAttached +
      lyricsAdded +
      splitRulesAdded +
      separatorsAdded +
      homeSectionsAdded +
      homeSectionsUpdated +
      homeItemsAdded;

  bool get changedNothing => changeCount == 0;

  /// A one-line summary for a snackbar. Deliberately says the two things a
  /// person wants to know: what landed, and what could not.
  String summarize() {
    if (changedNothing && missingTracks.isEmpty && audioCopied == 0) {
      return tr('Nothing to bring over -- this computer is already up to date.');
    }
    final parts = <String>[
      // First, because it is the part that took the time and the disk space.
      if (audioCopied > 0) tr('{0} music files copied in', [audioCopied]),
      if (tracksUpdated > 0) tr('{0} tracks updated', [tracksUpdated]),
      if (tagLinksAdded > 0) tr('{0} tags applied', [tagLinksAdded]),
      if (creditsAdded > 0) tr('{0} credits added', [creditsAdded]),
      if (aliasesAdded > 0) tr('{0} aliases added', [aliasesAdded]),
      if (artistsCreated > 0) tr('{0} artists added', [artistsCreated]),
      if (copyrightsCreated > 0) tr('{0} copyrights added', [copyrightsCreated]),
      if (voicesAdded > 0) tr('{0} voices added', [voicesAdded]),
      if (subjectsAdded > 0) tr('{0} themes added', [subjectsAdded]),
      if (partsCreated > 0) tr('{0} franchise parts added', [partsCreated]),
      if (partPlacesAdded > 0) tr('{0} songs placed in parts', [partPlacesAdded]),
      if (partLinksAdded > 0) tr('{0} ways added between places', [partLinksAdded]),
      if (versionGroupsCreated > 0)
        tr('{0} version groups added', [versionGroupsCreated]),
      if (versionPlacesAdded > 0)
        tr('{0} songs grouped as versions', [versionPlacesAdded]),
      if (playlistsCreated > 0) tr('{0} playlists added', [playlistsCreated]),
      if (playlistItemsAdded > 0) tr('{0} playlist entries added', [playlistItemsAdded]),
      if (artworkAttached > 0) tr('{0} pictures attached', [artworkAttached]),
      if (splitRulesAdded > 0) tr('{0} split rules learned', [splitRulesAdded]),
    ];
    final head = parts.isEmpty ? tr('No changes') : parts.join(' · ');
    if (missingTracks.isEmpty) return head;
    return tr('{0} · {1} tracks not on this computer yet', [head, missingTracks.length]);
  }
}

/// What an export wrote.
class TransferExportReport {
  const TransferExportReport({
    required this.path,
    required this.tracks,
    required this.artists,
    required this.playlists,
    required this.artworkFiles,
    required this.audioFiles,
    required this.bytes,
  });

  /// The bundle folder.
  final String path;
  final int tracks;
  final int artists;
  final int playlists;
  final int artworkFiles;
  final int audioFiles;

  /// Total size on disk, so the UI can warn before a metered upload.
  final int bytes;
}
