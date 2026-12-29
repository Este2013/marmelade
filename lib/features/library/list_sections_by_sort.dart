import '../../domain/list_sections.dart';
import '../../domain/models/library_views.dart';
import '../../l10n/tr.dart';

/// The sections of each list under the order it is in, for [QuickScroll].
/// None for a random order, which has nothing to find a place by.

List<ListSection> trackSections(List<TrackRow> tracks, LibrarySort sort) => switch (sort) {
  LibrarySort.random => const [],
  LibrarySort.recentlyAdded => _byDate(tracks, (t) => t.addedAt),
  LibrarySort.recentlyPlayed => _byDate(tracks, (t) => t.lastPlayedAt),
  LibrarySort.mostPlayed => sectionsOf(tracks, (t) => countSection(t.playCount, 'play')),
  LibrarySort.releaseYear => sectionsOf(tracks, (t) => yearSection(t.releaseYear)),
  LibrarySort.duration => sectionsOf(tracks, (t) => durationSection(t.durationMs)),
  _ => sectionsOf(tracks, (t) => nameSection(t.sortKey ?? t.title)),
};

/// The songs on no album come after the albums, always by name, whatever the
/// albums are sorted by.
List<ListSection> albumSections(List<AlbumCard> albums, LibrarySort sort) {
  if (sort == LibrarySort.random) return const [];
  final first = albums.indexWhere((a) => a.id < 0);
  if (first < 0) return _albums(albums, sort);
  return [
    ..._albums(albums.sublist(0, first), sort),
    ListSection(start: first, label: '♪', name: tr('Singles')),
  ];
}

List<ListSection> _albums(List<AlbumCard> albums, LibrarySort sort) => switch (sort) {
  LibrarySort.recentlyAdded => _byDate(albums, (a) => a.addedAt),
  LibrarySort.releaseYear => sectionsOf(albums, (a) => yearSection(a.releaseYear)),
  LibrarySort.trackCount => sectionsOf(albums, (a) => countSection(a.trackCount, 'track')),
  LibrarySort.duration => sectionsOf(albums, (a) => durationSection(a.totalDurationMs)),
  _ => sectionsOf(albums, (a) => nameSection(a.sortKey ?? a.title)),
};

List<ListSection> artistSections(List<ArtistCard> artists, LibrarySort sort) => switch (sort) {
  LibrarySort.random => const [],
  LibrarySort.recentlyAdded => _byDate(artists, (a) => a.addedAt),
  LibrarySort.trackCount => sectionsOf(artists, (a) => countSection(a.trackCount, 'track')),
  _ => sectionsOf(artists, (a) => nameSection(a.sortKey ?? a.name)),
};

List<ListSection> _byDate<T>(List<T> items, DateTime? Function(T item) at) {
  final section = dateSections(items.map(at));
  return sectionsOf(items, (item) => section(at(item)));
}
