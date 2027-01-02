import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../data/db/enums.dart' show QueueSource;
import '../../data/repositories/tag_repository.dart' show TagTarget;
import '../../data/db/enums.dart' show HomeItemKind;
import '../../domain/search/smart_query.dart';
import '../home/library_draggable.dart';
import '../../domain/text/normalize.dart' show matchesQuery;
import '../../widgets/facet_filter.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/filter_field.dart';
import '../../widgets/quick_scroll.dart';
import '../../widgets/section_title.dart';
import '../../widgets/selection.dart';
import 'bulk_actions.dart';
import 'list_sections_by_sort.dart';
import '../../widgets/time_text.dart';
import '../../widgets/long_press_menu.dart';
import '../../app/screen_size.dart';
import '../../widgets/compact_toolbar.dart';
import '../../l10n/tr.dart';
import '../home/home_places.dart';

/// The artists a smart-query filter currently matches, or null when the
/// filter is not written that way.
///
/// The query language only ever filters tracks -- there is no artist-level
/// `is:Favourite` or `tag:` of its own (see [SmartPlaylistResolver]) -- so an
/// artist counts as a match here when at least one track they are credited
/// on does. Debounced the same way search is: a fast typist should not fire
/// one resolve per keystroke.
final _smartArtistFilterProvider = FutureProvider<Set<int>?>((ref) async {
  final filter = ref.watch(artistFilterProvider);
  if (SmartQuery.parse(filter).clauses.isEmpty) return null;

  var superseded = false;
  ref.onDispose(() => superseded = true);
  await Future<void>.delayed(const Duration(milliseconds: 200));
  if (superseded) return null;

  final matchedTrackIds =
      (await ref.read(smartPlaylistResolverProvider).resolve(filter)).toSet();
  // Awaited, not read synchronously: this may be the first thing to ever
  // watch allTracksProvider (nobody has visited Songs yet), in which case a
  // synchronous read would race its own loading state and see nothing.
  final tracks = await ref.watch(allTracksProvider.future);
  return {
    for (final track in tracks)
      if (matchedTrackIds.contains(track.id))
        for (final credit in track.credits) credit.artistId,
  };
});

/// Every artist, and the ones that survive the current filter.
///
/// Shared between [ArtistsToolbar] (which only needs the counts) and the
/// grid (which needs the filtered list) so the filtering itself happens once
/// regardless of which of them rebuilds.
/// What the filter panel offers for artists: their type, how they are
/// connected to other artists, a few things worth tidying, their tags, and the
/// ones that are hidden.
///
/// The list shows either the hidden artists or the others ([hiddenShown]), so
/// everything but the "Hidden artists" facet counts only those.
List<FacetGroup<ArtistCard>> artistFacets(List<ArtistCard> all, {bool hiddenShown = false}) => [
      for (final group in _artistFacets([for (final a in all) if (a.isHidden == hiddenShown) a]))
        FacetGroup(title: group.title, facets: [
          for (final facet in group.facets)
            Facet(key: facet.key, label: facet.label, icon: facet.icon, test: (a) => a.isHidden == hiddenShown && facet.test(a)),
        ]),
      FacetGroup(title: tr('Out of the list'), facets: [
        Facet(key: hiddenArtistsFacet, label: tr('Hidden artists'), icon: Icons.visibility_off_outlined, test: (a) => a.isHidden),
      ]),
    ];

/// The facet that shows the hidden artists instead of the others.
const hiddenArtistsFacet = 'is:hidden';

List<FacetGroup<ArtistCard>> _artistFacets(List<ArtistCard> all) => [
      FacetGroup(title: tr('Type'), facets: [
        // An artist whose kind was never set counts as a person, the way the
        // editor shows them.
        Facet(key: 'kind:person', label: tr('People'), icon: Icons.person_outline, test: (a) => a.kind == 'person' || a.kind == 'unknown'),
        Facet(key: 'kind:group', label: tr('Groups'), icon: Icons.groups_outlined, test: (a) => a.kind == 'group'),
        Facet(key: 'kind:orchestra', label: tr('Orchestras'), icon: Icons.queue_music_outlined, test: (a) => a.kind == 'orchestra'),
        Facet(key: 'kind:character', label: tr('Characters'), icon: Icons.theater_comedy_outlined, test: (a) => a.isCharacter),
      ]),
      FacetGroup(title: tr('Connections'), facets: [
        Facet(key: 'has:roles', label: tr('Has roles'), icon: Icons.record_voice_over_outlined, test: (a) => a.roleCount > 0),
        Facet(key: 'has:groups', label: tr('In a group'), icon: Icons.group_work_outlined, test: (a) => a.groupCount > 0),
        Facet(key: 'has:members', label: tr('Has members'), icon: Icons.groups_outlined, test: (a) => a.memberCount > 0),
      ]),
      FacetGroup(title: tr('In your library'), facets: [
        Facet(key: 'is:favourite', label: tr('Favourites'), icon: Icons.favorite_border, test: (a) => a.isFavorite),
        Facet(key: 'no:picture', label: tr('No picture'), icon: Icons.hide_image_outlined, test: (a) => a.imagePath == null),
        Facet(key: 'no:tracks', label: tr('No songs'), icon: Icons.music_off_outlined, test: (a) => a.trackCount == 0),
      ]),
      FacetGroup(title: tr('Tags'), facets: tagFacets(all, (a) => a.tags)),
    ];

final artistFacetsProvider = Provider<List<FacetGroup<ArtistCard>>>(
  (ref) => artistFacets(
    ref.watch(artistsProvider).value ?? const [],
    hiddenShown: ref.watch(_hiddenShownProvider),
  ),
);

final _hiddenShownProvider = Provider<bool>(
  (ref) => ref.watch(facetChoiceProvider(FacetView.artists)).contains(hiddenArtistsFacet),
);

/// [shown], narrowed to what is chosen in the filter panel.
List<ArtistCard> _faceted(Ref ref, List<ArtistCard> shown) {
  final chosen = ref.watch(facetChoiceProvider(FacetView.artists));
  if (chosen.isEmpty) return shown;
  final groups = ref.watch(artistFacetsProvider);
  return [for (final artist in shown) if (passesFacets(artist, groups, chosen)) artist];
}

final artistsShownProvider =
    Provider<({List<ArtistCard> all, List<ArtistCard> shown})>((ref) {
  final hiddenShown = ref.watch(_hiddenShownProvider);
  final all = [
    for (final artist in ref.watch(artistsProvider).value ?? const <ArtistCard>[])
      if (artist.isHidden == hiddenShown) artist,
  ];
  final filter = ref.watch(artistFilterProvider);

  // A query written in field syntax -- `artist:Camellia`, `is:Favourite` --
  // is answered precisely through the smart-query resolver instead of by
  // treating the whole typed string as a literal substring.
  final smartMatches = ref.watch(_smartArtistFilterProvider).value;
  if (smartMatches != null) {
    return (
      all: all,
      shown: _faceted(ref, [for (final artist in all) if (smartMatches.contains(artist.id)) artist]),
    );
  }

  final shown = [
    for (final artist in all)
      // Every name they go by, and the tags they wear: someone typing the
      // Japanese name of an artist filed under a romanised one is not making
      // a mistake, and neither is someone typing "chiptune" to find the
      // people who make it.
      if (matchesQuery(filter, [artist.name, ...artist.aliases, ...artist.tags]))
        artist,
  ];
  return (all: all, shown: _faceted(ref, shown));
});

String _hideLabel(bool hidden, int count) => hidden
    ? tr('Show in the artists list')
    : count > 1
        ? tr('Hide these {0} artists', [count])
        : tr('Hide from the artists list');

/// Hides artists from the list or puts them back, and says so with a way back:
/// they vanish from under the pointer either way.
Future<void> setArtistsHidden(
  BuildContext context,
  WidgetRef ref,
  Set<int> artistIds,
  bool hidden,
) async {
  // Kept, because the selection the ids came from changes with the list.
  final ids = {...artistIds};
  final library = ref.read(libraryRepositoryProvider);
  final messenger = ScaffoldMessenger.of(context);
  await library.setArtistsHidden(ids, hidden);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(hidden
          ? tr('{0} {0:artist|artists} hidden from the list. "Hidden artists" in the filters shows {0:it|them}.', [ids.length])
          : tr('{0} {0:artist|artists} back in the list.', [ids.length])),
      persist: false,
      action: SnackBarAction(
        label: tr('Undo'),
        onPressed: () => library.setArtistsHidden(ids, !hidden),
      ),
    ));
}

/// The artists and groups list.
///
/// Groups appear here alongside people, marked as groups, because in this app a
/// group *is* an artist - the same table, the same crediting - and hiding them
/// in a separate list would misrepresent the model.
class ArtistsView extends ConsumerWidget {
  const ArtistsView({
    super.key,
    required this.onOpenArtist,
    this.onOpenReview,
  });

  final void Function(int artistId) onOpenArtist;

  /// Opens the credit review queue, when there is anything in it.
  final VoidCallback? onOpenReview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artists = ref.watch(artistsProvider);
    final filter = ref.watch(artistFilterProvider);
    final shown = ref.watch(artistsShownProvider).shown;
    final pendingCredits = ref.watch(pendingCreditCountProvider).value ?? 0;

    return Column(
      children: [
        if (pendingCredits > 0 && onOpenReview != null)
          _ReviewBanner(count: pendingCredits, onOpen: onOpenReview!),
        _ArtistSelectionBar(artists: shown, onOpenArtist: onOpenArtist),
        Expanded(
          child: artists.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyState(
              icon: Icons.error_outline,
              title: tr('Could not read the library'),
              message: '$error',
            ),
            data: (items) {
              if (items.isEmpty) {
                return EmptyState(
                  icon: Icons.person_outline,
                  title: tr('No artists yet'),
                  message: tr('Artists appear once music has been indexed.'),
                );
              }
              if (shown.isEmpty) {
                // Every artist hidden, and nothing typed or chosen.
                if (filter.isEmpty && ref.watch(facetChoiceProvider(FacetView.artists)).isEmpty) {
                  return EmptyState(
                    icon: Icons.visibility_off_outlined,
                    title: tr('Every artist is hidden'),
                    message: tr('Choose Hidden artists in the filters to see them.'),
                  );
                }
                return FilteredEmpty(
                  query: filter,
                  noun: 'artist',
                  filtersOn: ref.watch(facetChoiceProvider(FacetView.artists)).isNotEmpty,
                  onClear: () {
                    ref.read(artistFilterProvider.notifier).set('');
                    ref.read(facetChoiceProvider(FacetView.artists).notifier).set(const {});
                  },
                );
              }
              return _ArtistGrid(artists: shown, onOpen: onOpenArtist);
            },
          ),
        ),
      ],
    );
  }
}

/// Title, count, filter and sort -- the artists section's own toolbar,
/// merged into the window's title bar. See [AppShell] and
/// `WindowChrome.content`.
///
/// The credit-review banner is deliberately not part of this: it is
/// contextual to the list underneath (it disappears once the queue is
/// empty), not a toolbar control, so it stays in [ArtistsView]'s own body.
class ArtistsToolbar extends ConsumerWidget {
  const ArtistsToolbar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sort = ref.watch(artistSortProvider);
    final filter = ref.watch(artistFilterProvider);
    final data = ref.watch(artistsShownProvider);
    final facets = ref.watch(artistFacetsProvider);
    final chosen = ref.watch(facetChoiceProvider(FacetView.artists));
    final narrowed = filter.isNotEmpty || liveFacetChoices(facets, chosen).isNotEmpty;
    // Hidden ones included: the filters count them.
    final everyone = ref.watch(artistsProvider).value ?? const <ArtistCard>[];

    final sortMenu = PopupMenuButton<LibrarySort>(
      tooltip: tr('Sort'),
      initialValue: sort,
      onSelected: (value) =>
          ref.read(artistSortProvider.notifier).set(value),
      icon: const Icon(Icons.sort),
      itemBuilder: (context) => [
        for (final option in const [
          LibrarySort.nameAscending,
          LibrarySort.nameDescending,
          LibrarySort.trackCount,
          LibrarySort.recentlyAdded,
        ])
          PopupMenuItem(value: option, child: Text(option.label)),
      ],
    );

    if (isToolbarShort(context)) {
      return CompactToolbar(
        label: tr('Artists'),
        count: !narrowed
            ? pluralize(data.all.length, 'artist')
            : tr('{0} of {1}', [data.shown.length, pluralize(data.all.length, 'artist')]),
        filter: filter,
        filterHint: tr('Filter artists'),
        onFilterChanged: (value) =>
            ref.read(artistFilterProvider.notifier).set(value),
        facets: FacetFilterButton<ArtistCard>(
          items: everyone,
          groups: facets,
          chosen: chosen,
          onChanged: (value) => ref
              .read(facetChoiceProvider(FacetView.artists).notifier)
              .set(value),
        ),
        actions: [
          sortMenu,
        ],
      );
    }

    return Row(
      children: [
        SectionTitle(icon: Icons.people, label: tr('Artists')),
        const SizedBox(width: 12),
        Text(
          !narrowed
              ? pluralize(data.all.length, 'artist')
              : tr('{0} of {1}', [data.shown.length, pluralize(data.all.length, 'artist')]),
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
                hint: tr('Filter artists'),
                leading: FacetFilterButton<ArtistCard>(
                  items: everyone,
                  groups: facets,
                  chosen: chosen,
                  onChanged: (value) => ref.read(facetChoiceProvider(FacetView.artists).notifier).set(value),
                ),
                onChanged: (value) =>
                    ref.read(artistFilterProvider.notifier).set(value),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        sortMenu,
      ],
    );
  }
}

class _ArtistGrid extends ConsumerWidget {
  const _ArtistGrid({required this.artists, required this.onOpen});

  final List<ArtistCard> artists;
  final void Function(int artistId) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = [for (final artist in artists) artist.id];
    final sections = artistSections(artists, ref.watch(artistSortProvider));

    return LayoutBuilder(
      builder: (context, constraints) {
        const target = 170.0;
        final columns = (constraints.maxWidth / target).floor().clamp(2, 12);
        final padding = EdgeInsets.fromLTRB(pageMargin(context), 8, pageMargin(context), 24);

        return QuickScroll(
          sections: sections,
          itemCount: artists.length,
          columns: columns,
          padding: padding,
          spacing: 22,
          builder: (context, controller) => GridView.builder(
          controller: controller,
          // A few pixels of headroom at the top: the hover lift scales a
          // tile up in place, and with no top padding the top row's lift
          // pokes past the grid's own clip boundary and gets cut off.
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: isCompact(context) ? 14 : 18,
            mainAxisSpacing: 22,
            childAspectRatio: 1 / 1.28,
          ),
          itemCount: artists.length,
          itemBuilder: (context, index) => _ArtistTile(
            artist: artists[index],
            order: order,
            onOpen: onOpen,
          ),
          ),
        );
      },
    );
  }
}

class _ArtistTile extends ConsumerStatefulWidget {
  const _ArtistTile({
    required this.artist,
    required this.order,
    required this.onOpen,
  });

  final ArtistCard artist;
  final List<int> order;
  final void Function(int artistId) onOpen;

  @override
  ConsumerState<_ArtistTile> createState() => _ArtistTileState();
}

class _ArtistTileState extends ConsumerState<_ArtistTile> {
  var _hovering = false;

  List<MenuAction> _menu() {
    final ids = ref.read(selectionProvider(SelectionScope.artists)).ids;
    final many = ids.length > 1;
    final player = ref.read(playerProvider.notifier);
    final bulk = BulkActions(ref);

    return [
      if (!many)
        MenuAction(
          label: tr('Open'),
          icon: Icons.open_in_new,
          onSelected: () => widget.onOpen(widget.artist.id),
        ),
      MenuAction(
        label: many ? tr('Play everything by these {0}', [ids.length]) : tr('Play all'),
        icon: Icons.play_arrow,
        onSelected: () async {
          final tracks = await bulk.tracksOfArtists(ids);
          if (tracks.isNotEmpty) {
            await player.playAll(tracks, source: QueueSource.artist);
          }
        },
      ),
      MenuAction(
        label: tr('Add to the queue'),
        icon: Icons.playlist_add,
        onSelected: () async =>
            player.addToQueue(await bulk.tracksOfArtists(ids)),
      ),
      const MenuAction.separator(),
      MenuAction(
        label: tr('Add to a playlist'),
        icon: Icons.library_add_outlined,
        onSelected: () async {
          final tracks = await bulk.tracksOfArtists(ids);
          if (mounted) await addTracksToPlaylist(context, ref, tracks);
        },
      ),
      addToHomeAction(
        context,
        ref,
        name: many ? tr('Artists') : widget.artist.name,
        items: [for (final id in ids) (kind: HomeItemKind.artist, refId: id)],
      ),
      MenuAction(
        label: many ? tr('Tag these {0} artists', [ids.length]) : tr('Add a tag'),
        icon: Icons.label_outline,
        onSelected: () => tagSelection(
          context,
          ref,
          target: TagTarget.artist,
          ids: ids,
          noun: 'artist',
        ),
      ),
      MenuAction(
        label: _hideLabel(widget.artist.isHidden, ids.length),
        icon: widget.artist.isHidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        onSelected: () => setArtistsHidden(context, ref, ids, !widget.artist.isHidden),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artist = widget.artist;
    final selected = ref.watch(
      selectionProvider(SelectionScope.artists)
          .select((s) => s.contains(artist.id)),
    );

    void openMenu(Offset at) => openSelectableMenu(
          context,
          ref,
          SelectionScope.artists,
          artist.id,
          at,
          _menu,
        );

    return LibraryDraggable(
      kind: HomeItemKind.artist,
      refId: artist.id,
      title: artist.name,
      child: LongPressMenu(
      onMenu: openMenu,
      child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: () {
          if (applyClick(
            ref,
            SelectionScope.artists,
            artist.id,
            widget.order,
          )) {
            widget.onOpen(artist.id);
          }
        },
        onSecondaryTapUp: (details) => openMenu(details.globalPosition),
        child: Column(
          children: [
            Expanded(
              child: AnimatedScale(
                scale: _hovering ? 1.04 : 1,
                duration: const Duration(milliseconds: 160),
                // A ring rather than a rectangle: the portrait is round, and a
                // square highlight around a circle reads as a rendering bug.
                curve: Curves.easeOutCubic,
                // Circular for people, rounded-square for groups: a shape
                // difference reads faster than a label.
                child: Container(
                  padding: selected ? const EdgeInsets.all(3) : EdgeInsets.zero,
                  decoration: selected
                      ? BoxDecoration(
                          shape: artist.isGroup
                              ? BoxShape.rectangle
                              : BoxShape.circle,
                          borderRadius:
                              artist.isGroup ? BorderRadius.circular(15) : null,
                          color: theme.colorScheme.primary,
                        )
                      : null,
                  child: ClipPath(
                    clipper: artist.isGroup ? null : const _CircleClipper(),
                    child: Artwork(
                      storedPath: artist.imagePath,
                      borderRadius: artist.isGroup ? 12 : 999,
                      fallbackSeed: artist.name,
                      fallbackIcon: artist.isGroup
                          ? Icons.groups_outlined
                          : artist.isCharacter
                              ? Icons.theater_comedy_outlined
                              : Icons.person_outline,
                      heroTag: 'artist-art-${artist.id}',
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              [
                // Said first: "Madoka Kaname" the character and a person who
                // shares the name look the same in a grid of portraits.
                if (artist.isCharacter) tr('Character'),
                pluralize(artist.trackCount, 'track'),
                if (artist.isGroup && artist.memberCount > 0)
                  pluralize(artist.memberCount, 'member'),
                if (artist.aliasCount > 0) tr('{0} alias', [artist.aliasCount]),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      ),
      ),
    );
  }
}

/// Clips a widget to a circle inscribed in its box.
class _CircleClipper extends CustomClipper<Path> {
  const _CircleClipper();

  @override
  Path getClip(Size size) => Path()
    ..addOval(Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: size.shortestSide / 2,
    ));

  @override
  bool shouldReclip(CustomClipper<Path> oldClipper) => false;
}

/// Says how many credits the resolver could not decide, and opens the queue.
///
/// This list is where an unsplit credit does its damage -- a composite name
/// sitting among the real artists -- so this is where the offer to fix it
/// belongs. It disappears entirely once the queue is empty.
class _ReviewBanner extends StatelessWidget {
  const _ReviewBanner({required this.count, required this.onOpen});

  final int count;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: scheme.secondaryContainer,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 16, 12),
          child: Row(
            children: [
              Icon(Icons.rule, size: 20, color: scheme.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr('{0} {0:credit|credits} could not be split for sure, and {0:waits|wait} for you.', [count]),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSecondaryContainer),
                ),
              ),
              const SizedBox(width: 12),
              TextButton(onPressed: onOpen, child: Text(tr('Review'))),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bulk actions for a selection of artists.
class _ArtistSelectionBar extends ConsumerWidget {
  const _ArtistSelectionBar({
    required this.artists,
    required this.onOpenArtist,
  });

  final List<ArtistCard> artists;
  final void Function(int artistId) onOpenArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(selectionProvider(SelectionScope.artists));
    final ids = selection.ids;
    final player = ref.read(playerProvider.notifier);
    final bulk = BulkActions(ref);

    return SelectionBar(
      scope: SelectionScope.artists,
      noun: 'artist',
      onSelectAll: () => ref
          .read(selectionProvider(SelectionScope.artists).notifier)
          .selectAll([for (final artist in artists) artist.id]),
      actions: [
        MenuAction(
          label: tr('Queue'),
          icon: Icons.playlist_add,
          onSelected: () async =>
              player.addToQueue(await bulk.tracksOfArtists(ids)),
        ),
        MenuAction(
          label: tr('Playlist'),
          icon: Icons.library_add_outlined,
          onSelected: () async {
            final tracks = await bulk.tracksOfArtists(ids);
            if (context.mounted) {
              await addTracksToPlaylist(context, ref, tracks);
            }
          },
        ),
        MenuAction(
          label: tr('Tag'),
          icon: Icons.label_outline,
          onSelected: () => tagSelection(
            context,
            ref,
            target: TagTarget.artist,
            ids: ids,
            noun: 'artist',
          ),
        ),
        MenuAction(
          label: ref.watch(_hiddenShownProvider) ? tr('Show in list') : tr('Hide'),
          icon: ref.watch(_hiddenShownProvider) ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          onSelected: () {
            setArtistsHidden(context, ref, ids, !ref.read(_hiddenShownProvider));
            ref.read(selectionProvider(SelectionScope.artists).notifier).clear();
          },
        ),
        // Two or more of the same person under different spellings is the
        // reason this library needs an artist editor at all, and selecting
        // them is the fastest way to say so.
        if (ids.length > 1)
          MenuAction(
            label: tr('Merge'),
            icon: Icons.merge_type,
            onSelected: () => _merge(context, ref, ids),
          ),
      ],
    );
  }

  /// Asks which artist to keep, then moves every reference onto it.
  Future<void> _merge(
    BuildContext context,
    WidgetRef ref,
    Set<int> ids,
  ) async {
    final candidates = [
      for (final artist in artists)
        if (ids.contains(artist.id)) artist,
    ]..sort((a, b) => b.trackCount.compareTo(a.trackCount));
    if (candidates.length < 2) return;

    final keep = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Merge {0} artists', [candidates.length])),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Which name should survive? Every credit, other name, album, tag and link from the others moves onto it, and a picture or description it lacks is taken from them. Then the others are deleted.'),
              ),
              const SizedBox(height: 16),
              for (final artist in candidates)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.person_outline),
                  title: Text(artist.name),
                  subtitle: Text(pluralize(artist.trackCount, 'track')),
                  onTap: () => Navigator.of(context).pop(artist.id),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    if (keep == null) return;

    await ref.read(editRepositoryProvider).mergeArtists(
          keep,
          ids.where((id) => id != keep).toList(),
        );
    ref.read(selectionProvider(SelectionScope.artists).notifier).clear();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Merged {0} artists into one.', [ids.length])),
      ),
    );
  }
}
