import 'empty_albums_repository.dart';
import 'lost_songs_repository.dart';
import 'missing_files_repository.dart';

/// Everything about the library that is worth telling somebody about.
///
/// One value for the lot, so the check made when the app starts, the page that
/// lets somebody deal with what it found, and the sentence in between all agree
/// on what a warning *is*. A new kind of warning is a field here and a card on
/// that page; nothing else needs to learn it exists.
class LibraryWarnings {
  const LibraryWarnings({
    this.emptyAlbums = const [],
    this.ignoredEmptyAlbums = 0,
    this.missing = MissingSummary.none,
    this.lost = const [],
  });

  static const none = LibraryWarnings();

  /// Albums with no songs in them that have not been put aside.
  final List<EmptyAlbum> emptyAlbums;

  /// Empty albums that were put aside. Not warnings, and kept in the value only
  /// so the page can still offer to bring them back.
  final int ignoredEmptyAlbums;

  /// Songs whose files are gone.
  final MissingSummary missing;

  /// Songs without a file whose file is here under a second copy.
  final List<LostSong> lost;

  /// Whether anything needs attention. Ignored albums do not count: ignoring
  /// is how somebody says they have heard.
  bool get any => emptyAlbums.isNotEmpty || missing.any || lost.isNotEmpty;
}
