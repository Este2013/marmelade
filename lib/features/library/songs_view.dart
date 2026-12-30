import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/os/platform_support.dart';
import '../../domain/list_sections.dart';
import '../../domain/models/library_views.dart';
import '../../data/repositories/tag_repository.dart' show TagTarget;
import '../../domain/search/smart_query.dart';
import '../../domain/text/normalize.dart' show matchesQuery;
import '../../widgets/facet_filter.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/filter_field.dart';
import '../../widgets/section_title.dart';
import '../../widgets/selection.dart';
import 'bulk_actions.dart';
import 'list_sections_by_sort.dart';
import '../../widgets/time_text.dart';
import '../../widgets/quick_scroll.dart';
import '../../widgets/track_list.dart';
import '../../app/screen_size.dart';
import '../../widgets/compact_toolbar.dart';
import '../../l10n/tr.dart';

/// The tracks a smart-query filter currently matches, or null when the
/// filter is not written that way. Debounced the same way search is: a fast
/// typist should not fire one resolve per keystroke.
final _smartSongFilterProvider = FutureProvider<Set<int>?>((ref) async {
  final filter = ref.watch(songFilterProvider);
  if (SmartQuery.parse(filter).clauses.isEmpty) return null;

  var superseded = false;
  ref.onDispose(() => superseded = true);
  await Future<void>.delayed(const Duration(milliseconds: 200));
  if (superseded) return null;

  return (await ref.read(smartPlaylistResolverProvider).resolve(filter))
      .toSet();
});

/// Every song, and the ones that survive the current filter.
///
/// Shared between [SongsToolbar] (which only needs the counts and the
/// shuffle button) and the list (which needs the filtered rows) so the
/// filtering itself happens once regardless of which of them rebuilds.
/// What the filter panel offers for songs: a few facts about each, and the
/// decade it came out in.
List<FacetGroup<TrackRow>> songFacets(List<TrackRow> all) => [
      FacetGroup(title: tr('In your library'), facets: [
        Facet(key: 'is:favourite', label: tr('Favourites'), icon: Icons.favorite_border, test: (t) => t.isFavorite),
        Facet(key: 'is:rated', label: tr('Rated'), icon: Icons.star_outline, test: (t) => (t.rating ?? 0) > 0),
        Facet(key: 'never:played', label: tr('Never played'), icon: Icons.play_disabled_outlined, test: (t) => t.playCount == 0),
        Facet(key: 'no:album', label: tr('Not on an album'), icon: Icons.music_note_outlined, test: (t) => t.albumId == null),
        Facet(key: 'is:missing', label: tr('File missing'), icon: Icons.error_outline, test: (t) => t.isMissing),
        Facet(key: 'is:away', label: tr('Not on this device'), icon: Icons.devices_other, test: (t) => t.isAway),
      ]),
      FacetGroup(title: tr('Quality'), facets: [
        Facet(key: 'is:lossless', label: tr('Lossless'), icon: Icons.graphic_eq, test: (t) => t.lossless),
        Facet(key: 'is:lossy', label: tr('Lossy'), icon: Icons.compress, test: (t) => !t.lossless),
      ]),
      FacetGroup(title: tr('Released'), facets: decadeFacets<TrackRow>(all.map((t) => t.releaseYear), (t) => t.releaseYear)),
    ];

final songFacetsProvider = Provider<List<FacetGroup<TrackRow>>>(
  (ref) => songFacets(ref.watch(allTracksProvider).value ?? const []),
);

/// [shown], narrowed to what is chosen in the filter panel.
List<TrackRow> _faceted(Ref ref, List<TrackRow> shown) {
  final chosen = ref.watch(facetChoiceProvider(FacetView.songs));
  if (chosen.isEmpty) return shown;
  final groups = ref.watch(songFacetsProvider);
  return [for (final track in shown) if (passesFacets(track, groups, chosen)) track];
}

final songsShownProvider =
    Provider<({List<TrackRow> all, List<TrackRow> shown})>((ref) {
  final all = ref.watch(allTracksProvider).value ?? const <TrackRow>[];
  final filter = ref.watch(songFilterProvider);

  // A query written in field syntax -- `artist:Camellia`, `is:Favourite` --
  // is answered precisely through the smart-query resolver instead of by
  // treating the whole typed string as a literal substring.
  final smartMatches = ref.watch(_smartSongFilterProvider).value;
  if (smartMatches != null) {
    return (
      all: all,
      shown: _faceted(ref, [for (final track in all) if (smartMatches.contains(track.id)) track]),
    );
  }

  // Matched on everything the row shows: a song is as likely to be looked for
  // by who is on it or which release it is from as by its title.
  final shown = [
    for (final track in all)
      if (matchesQuery(filter, [
        track.title,
        track.albumTitle,
        for (final credit in track.credits) credit.name,
        for (final credit in track.credits) credit.creditedAs,
      ]))
        track,
  ];
  return (all: all, shown: _faceted(ref, shown));
});

final _songSectionsProvider = Provider<List<ListSection>>(
  (ref) => trackSections(ref.watch(songsShownProvider).shown, ref.watch(trackSortProvider)),
);

/// The full song list.
class SongsView extends ConsumerWidget {
  const SongsView({
    super.key,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    this.onEditTrack,
    this.onOpenSettings,
  });

  final void Function(int artistId) onOpenArtist;
  final void Function(int albumId) onOpenAlbum;
  final void Function(int trackId)? onEditTrack;

  /// Opens settings, where folders live -- offered on the empty state, since
  /// a library with nothing in it is the one time that is the next step.
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(allTracksProvider);
    final filter = ref.watch(songFilterProvider);
    final shown = ref.watch(songsShownProvider).shown;

    return Column(
      children: [
        _SongSelectionBar(tracks: shown, onEditTrack: onEditTrack),
        Expanded(
          child: tracks.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyState(
              icon: Icons.error_outline,
              title: tr('Could not read the library'),
              message: '$error',
            ),
            data: (items) {
              if (items.isEmpty) {
                return LibraryEmptyState(onOpenSettings: onOpenSettings);
              }
              if (shown.isEmpty) {
                return FilteredEmpty(
                  query: filter,
                  noun: 'song',
                  filtersOn: ref.watch(facetChoiceProvider(FacetView.songs)).isNotEmpty,
                  onClear: () {
                    ref.read(songFilterProvider.notifier).set('');
                    ref.read(facetChoiceProvider(FacetView.songs).notifier).set(const {});
                  },
                );
              }
              return QuickScroll(
                sections: ref.watch(_songSectionsProvider),
                itemCount: shown.length,
                padding: const EdgeInsets.only(bottom: 24),
                builder: (context, controller) => TrackList(
                  controller: controller,
                  evenRows: isTouch,
                  tracks: shown,
                  onOpenArtist: onOpenArtist,
                  onOpenAlbum: onOpenAlbum,
                  onEditTrack: onEditTrack,
                  selectionScope: SelectionScope.songs,
                  menuFor: (track) => _trackMenu(context, ref, track),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The right-click menu for a row.
  ///
  /// Deliberately overlaps the hover buttons: the buttons are faster once you
  /// know they are there, and a menu is what someone tries first. Neither is
  /// the only way to reach anything.
  List<MenuAction> _trackMenu(
    BuildContext context,
    WidgetRef ref,
    TrackRow track,
  ) {
    final selection = ref.read(selectionProvider(SelectionScope.songs));
    // Right-clicking outside the selection has already narrowed it to this
    // row, so the selection is always what to act on.
    final ids = selection.contains(track.id) && selection.isNotEmpty
        ? selection.ids.toList()
        : [track.id];
    return trackContextMenu(
      context,
      ref,
      track,
      ids: ids,
      onOpenAlbum: onOpenAlbum,
      onOpenArtist: onOpenArtist,
      onEditTrack: onEditTrack,
    );
  }
}

/// Title, count, filter, shuffle and sort -- the songs section's own
/// toolbar, merged into the window's title bar. See [AppShell] and
/// `WindowChrome.content`.
class SongsToolbar extends ConsumerWidget {
  const SongsToolbar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sort = ref.watch(trackSortProvider);
    final filter = ref.watch(songFilterProvider);
    final data = ref.watch(songsShownProvider);
    final facets = ref.watch(songFacetsProvider);
    final chosen = ref.watch(facetChoiceProvider(FacetView.songs));
    final narrowed = filter.isNotEmpty || liveFacetChoices(facets, chosen).isNotEmpty;

    final sortMenu = PopupMenuButton<LibrarySort>(
      tooltip: tr('Sort'),
      initialValue: sort,
      onSelected: (value) =>
          ref.read(trackSortProvider.notifier).set(value),
      icon: const Icon(Icons.sort),
      itemBuilder: (context) => [
        for (final option in const [
          LibrarySort.nameAscending,
          LibrarySort.nameDescending,
          LibrarySort.recentlyAdded,
          LibrarySort.recentlyPlayed,
          LibrarySort.mostPlayed,
          LibrarySort.releaseYear,
          LibrarySort.duration,
          LibrarySort.random,
        ])
          PopupMenuItem(value: option, child: Text(option.label)),
      ],
    );

    if (isCompact(context)) {
      return CompactToolbar(
        label: tr('Songs'),
        count: !narrowed
            ? pluralize(data.all.length, 'song')
            : tr('{0} of {1}', [data.shown.length, pluralize(data.all.length, 'song')]),
        filter: filter,
        filterHint: tr('Filter songs'),
        onFilterChanged: (value) =>
            ref.read(songFilterProvider.notifier).set(value),
        facets: FacetFilterButton<TrackRow>(
          items: data.all,
          groups: facets,
          chosen: chosen,
          onChanged: (value) => ref
              .read(facetChoiceProvider(FacetView.songs).notifier)
              .set(value),
        ),
        actions: [
          if (data.shown.isNotEmpty)
            IconButton(
              tooltip: narrowed ? tr('Shuffle these') : tr('Shuffle all'),
              onPressed: () => _shuffleEverything(ref, data.shown),
              icon: const Icon(Icons.shuffle),
            ),
          sortMenu,
        ],
      );
    }

    return Row(
      children: [
        SectionTitle(icon: Icons.music_note, label: tr('Songs')),
        const SizedBox(width: 12),
        Text(
          !narrowed
              ? pluralize(data.all.length, 'song')
              : tr('{0} of {1}', [data.shown.length, pluralize(data.all.length, 'song')]),
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: FilterField(
                value: filter,
                width: null,
                hint: tr('Filter songs'),
                leading: FacetFilterButton<TrackRow>(
                  items: data.all,
                  groups: facets,
                  chosen: chosen,
                  onChanged: (value) => ref.read(facetChoiceProvider(FacetView.songs).notifier).set(value),
                ),
                onChanged: (value) =>
                    ref.read(songFilterProvider.notifier).set(value),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        if (data.shown.isNotEmpty)
          OutlinedButton.icon(
            // Shuffles what is on screen, so a filter narrows this too.
            onPressed: () => _shuffleEverything(ref, data.shown),
            icon: const Icon(Icons.shuffle, size: 18),
            label: Text(narrowed ? tr('Shuffle these') : tr('Shuffle all')),
          ),
        const SizedBox(width: 8),
        sortMenu,
      ],
    );
  }
}

/// Queues the whole library in a random order and starts playing.
Future<void> _shuffleEverything(WidgetRef ref, List<TrackRow> tracks) async {
  final player = ref.read(playerProvider.notifier);
  await player.playAll(tracks.map((t) => t.id).toList());
  await player.shuffleQueue();
  await player.playAt(0);
}

/// The bulk actions for a selection of songs.
class _SongSelectionBar extends ConsumerWidget {
  const _SongSelectionBar({required this.tracks, this.onEditTrack});

  final List<TrackRow> tracks;
  final void Function(int trackId)? onEditTrack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(selectionProvider(SelectionScope.songs));
    final ids = selection.ids.toList();
    final player = ref.read(playerProvider.notifier);

    return SelectionBar(
      scope: SelectionScope.songs,
      noun: 'song',
      onSelectAll: () => ref
          .read(selectionProvider(SelectionScope.songs).notifier)
          .selectAll([for (final track in tracks) track.id]),
      actions: [
        MenuAction(
          label: tr('Play'),
          icon: Icons.play_arrow,
          onSelected: () => player.playAll(ids),
        ),
        MenuAction(
          label: tr('Queue'),
          icon: Icons.playlist_add,
          onSelected: () => player.addToQueue(ids),
        ),
        MenuAction(
          label: tr('Playlist'),
          icon: Icons.library_add_outlined,
          onSelected: () => addTracksToPlaylist(context, ref, ids),
        ),
        MenuAction(
          label: tr('Tag'),
          icon: Icons.label_outline,
          onSelected: () => tagSelection(
            context,
            ref,
            target: TagTarget.track,
            ids: ids.toSet(),
            noun: 'song',
          ),
        ),
      ],
    );
  }
}
