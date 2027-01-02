import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show HomeItemKind, QueueSource;
import '../../domain/models/library_views.dart';
import '../../domain/text/normalize.dart' show matchesQuery;
import '../../widgets/facet_filter.dart';
import '../../widgets/artwork.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/filter_field.dart';
import '../../widgets/section_title.dart';
import '../../widgets/selection.dart' show MenuAction, showItemMenu;
import '../../widgets/time_text.dart';
import '../home/library_draggable.dart';
import 'bulk_actions.dart';
import '../../widgets/long_press_menu.dart';
import '../../app/screen_size.dart';
import '../../widgets/compact_toolbar.dart';
import '../../l10n/tr.dart';
import '../home/home_places.dart';

/// Every copyright, and the ones that survive the current filter.
///
/// Shared between [CopyrightsToolbar] (which only needs the counts) and the grid
/// (which needs the list), so the filtering itself happens once however many of
/// them rebuild.
/// What the filter panel offers for copyrights: what is in them so far.
List<FacetGroup<CopyrightCard>> copyrightFacets(List<CopyrightCard> all) => [
      FacetGroup(title: tr('What is in it'), facets: [
        Facet(key: 'has:characters', label: tr('Has characters'), icon: Icons.theater_comedy_outlined, test: (c) => c.characterCount > 0),
        Facet(key: 'has:albums', label: tr('Has albums'), icon: Icons.album_outlined, test: (c) => c.albumCount > 0),
        Facet(key: 'has:tracks', label: tr('Has songs'), icon: Icons.music_note_outlined, test: (c) => c.trackCount > 0),
        Facet(key: 'is:empty', label: tr('Nothing yet'), icon: Icons.inbox_outlined, test: (c) => c.characterCount == 0 && c.albumCount == 0 && c.trackCount == 0),
      ]),
      FacetGroup(title: tr('In your library'), facets: [
        Facet(key: 'no:picture', label: tr('No picture'), icon: Icons.hide_image_outlined, test: (c) => c.imagePath == null),
      ]),
    ];

final copyrightFacetsProvider = Provider<List<FacetGroup<CopyrightCard>>>(
  (ref) => copyrightFacets(ref.watch(copyrightsProvider).value ?? const []),
);

final copyrightsShownProvider =
    Provider<({List<CopyrightCard> all, List<CopyrightCard> shown})>((ref) {
  final all = ref.watch(copyrightsProvider).value ?? const <CopyrightCard>[];
  final filter = ref.watch(copyrightFilterProvider);

  final shown = [
    for (final copyright in all)
      // Every title it goes by: somebody typing the Japanese title of a franchise
      // filed under the English one is not making a mistake.
      if (matchesQuery(filter, [copyright.name, ...copyright.aliases]))
        copyright,
  ];
  final chosen = ref.watch(facetChoiceProvider(FacetView.copyrights));
  if (chosen.isEmpty) return (all: all, shown: shown);
  final groups = ref.watch(copyrightFacetsProvider);
  return (
    all: all,
    shown: [for (final c in shown) if (passesFacets(c, groups, chosen)) c],
  );
});

/// The franchises -- anime, games, series -- a library's music comes from.
///
/// A grid like the artists': a franchise is a thing with a picture of its own
/// and a body of work behind it, and the picture is what tells them apart at a
/// glance.
class CopyrightsView extends ConsumerWidget {
  const CopyrightsView({
    super.key,
    required this.onOpenCopyright,
    this.onEditCopyright,
  });

  final void Function(int copyrightId) onOpenCopyright;
  final void Function(int copyrightId)? onEditCopyright;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copyrights = ref.watch(copyrightsProvider);
    final filter = ref.watch(copyrightFilterProvider);
    final shown = ref.watch(copyrightsShownProvider).shown;

    return copyrights.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: tr('Could not read the library'),
        message: '$error',
      ),
      data: (items) {
        if (items.isEmpty) {
          return EmptyState(
            icon: Icons.copyright_outlined,
            title: tr('No copyrights yet'),
            message: tr('A copyright is a franchise -- an anime, a game, a series. It gathers its characters, its albums and its songs in one place, so a soundtrack does not have to be tagged song by song.'),
            action: FilledButton.icon(
              onPressed: () => _create(context, ref),
              icon: const Icon(Icons.add, size: 18),
              label: Text(tr('New copyright')),
            ),
          );
        }
        if (shown.isEmpty) {
          return FilteredEmpty(
            query: filter,
            noun: 'copyright',
            filtersOn: ref.watch(facetChoiceProvider(FacetView.copyrights)).isNotEmpty,
            onClear: () {
              ref.read(copyrightFilterProvider.notifier).set('');
              ref.read(facetChoiceProvider(FacetView.copyrights).notifier).set(const {});
            },
          );
        }
        return _CopyrightGrid(
          copyrights: shown,
          onOpen: onOpenCopyright,
          onEdit: onEditCopyright,
        );
      },
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final id = await createCopyright(context, ref);
    if (id != null) onOpenCopyright(id);
  }
}

/// Title, count, filter, sort and "New copyright" -- the section's own toolbar,
/// merged into the window's title bar. See [AppShell] and
/// `WindowChrome.content`.
class CopyrightsToolbar extends ConsumerWidget {
  const CopyrightsToolbar({super.key, this.onCreated});

  /// Called with a copyright that has just been made, so the shell can open it.
  final void Function(int copyrightId)? onCreated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sort = ref.watch(copyrightSortProvider);
    final filter = ref.watch(copyrightFilterProvider);
    final data = ref.watch(copyrightsShownProvider);
    final facets = ref.watch(copyrightFacetsProvider);
    final chosen = ref.watch(facetChoiceProvider(FacetView.copyrights));
    final narrowed = filter.isNotEmpty || liveFacetChoices(facets, chosen).isNotEmpty;

    Future<void> create() async {
      final id = await createCopyright(context, ref);
      if (id != null) onCreated?.call(id);
    }

    final sortMenu = PopupMenuButton<LibrarySort>(
      tooltip: tr('Sort'),
      initialValue: sort,
      onSelected: (value) =>
          ref.read(copyrightSortProvider.notifier).set(value),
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
        label: tr('Copyrights'),
        count: !narrowed
            ? pluralize(data.all.length, 'copyright')
            : tr('{0} of {1}', [data.shown.length, pluralize(data.all.length, 'copyright')]),
        filter: filter,
        filterHint: tr('Filter copyrights'),
        onFilterChanged: (value) =>
            ref.read(copyrightFilterProvider.notifier).set(value),
        facets: FacetFilterButton<CopyrightCard>(
          items: data.all,
          groups: facets,
          chosen: chosen,
          onChanged: (value) => ref
              .read(facetChoiceProvider(FacetView.copyrights).notifier)
              .set(value),
        ),
        actions: [
          sortMenu,
          IconButton(
            tooltip: tr('New copyright'),
            onPressed: create,
            icon: const Icon(Icons.add),
          ),
        ],
      );
    }

    final total = data.all.length;
    final shown = data.shown.length;

    // A title, a count, a filter, a sort menu and a button, in a strip that
    // shares the window's width with the caption buttons. This one has a button
    // the other sections' toolbars do not, so it is the one that has to give
    // something up when the window is at its narrowest -- and what it gives up
    // is words, not the filter, which is what the strip is for: the button
    // keeps its icon and its tooltip, and the count keeps its numbers, since the
    // title right beside it already says what is being counted.
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < compactToolbarWidth;
        final noun = pluralize(total, 'copyright');
        final count = !narrowed
            ? (compact ? '$total' : noun)
            : (compact ? tr('{0} of {1}', [shown, total]) : tr('{0} of {1}', [shown, noun]));

        return Row(
          children: [
            SectionTitle(icon: Icons.copyright, label: tr('Copyrights')),
            const SizedBox(width: 12),
            Text(
              count,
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
                    hint: tr('Filter copyrights'),
                    leading: FacetFilterButton<CopyrightCard>(
                      items: data.all,
                      groups: facets,
                      chosen: chosen,
                      onChanged: (value) => ref.read(facetChoiceProvider(FacetView.copyrights).notifier).set(value),
                    ),
                    onChanged: (value) =>
                        ref.read(copyrightFilterProvider.notifier).set(value),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            sortMenu,
            const SizedBox(width: 8),
            if (compact)
              IconButton.filled(
                tooltip: tr('New copyright'),
                onPressed: create,
                icon: const Icon(Icons.add),
              )
            else
              FilledButton.icon(
                onPressed: create,
                icon: const Icon(Icons.add, size: 18),
                label: Text(tr('New copyright')),
              ),
          ],
        );
      },
    );
  }

  /// How narrow the toolbar has to be before it economises: the button is an
  /// icon alone and the count is only numbers.
  ///
  /// The window's narrowest allowed size leaves the strip somewhere near 600
  /// logical pixels. A title, a count, a sort menu and the labelled button need
  /// roughly 500 of them in the app's own font, which leaves a filter too
  /// little room to be any use, so the strip gives the words up well before
  /// that.
  static const compactToolbarWidth = 700.0;
}

/// Asks for a name and makes a copyright of it.
///
/// Returns its id -- the one that already goes by that name, if there is one --
/// so a caller that wants to open it can. Null when dismissed, or when the name
/// folds to nothing.
Future<int?> createCopyright(BuildContext context, WidgetRef ref) async {
  final name = await showDialog<String>(
    context: context,
    builder: (context) => const _NewCopyrightDialog(),
  );
  if (name == null || name.trim().isEmpty) return null;

  final id = await ref.read(copyrightRepositoryProvider).create(name);
  if (id == null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('That name has nothing in it to go by.'))),
    );
  }
  return id;
}

/// The question "what is it called?".
///
/// A widget of its own rather than a controller made beside the dialog: the
/// dialog is still on screen, animating away, when the answer comes back, and a
/// controller disposed by the code that asked would be disposed under a field
/// that is still being drawn.
class _NewCopyrightDialog extends StatefulWidget {
  const _NewCopyrightDialog();

  @override
  State<_NewCopyrightDialog> createState() => _NewCopyrightDialogState();
}

class _NewCopyrightDialogState extends State<_NewCopyrightDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('New copyright')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: tr('Name'),
          hintText: 'Puella Magi Madoka Magica',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(tr('Create')),
        ),
      ],
    );
  }
}

/// Asks before deleting a copyright, and does it.
///
/// Says plainly what goes and what does not: the franchise itself, its other
/// titles, its picture and any tile for it on the home page. Its characters,
/// albums and songs stay, and so does everything about them -- they just stop
/// belonging to it. Returns whether it was deleted.
Future<bool> confirmDeleteCopyright(
  BuildContext context,
  WidgetRef ref, {
  required int id,
  required String name,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Delete {0}?', [name])),
      content: Text(
        tr('Its characters, albums and songs stay in the library, with everything else about them. They only stop belonging to it. Any tile for it on the home page goes too. This cannot be undone.'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(tr('Delete')),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  await ref.read(copyrightRepositoryProvider).delete(id);
  return true;
}

class _CopyrightGrid extends StatelessWidget {
  const _CopyrightGrid({
    required this.copyrights,
    required this.onOpen,
    this.onEdit,
  });

  final List<CopyrightCard> copyrights;
  final void Function(int copyrightId) onOpen;
  final void Function(int copyrightId)? onEdit;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const target = 170.0;
        final columns = (constraints.maxWidth / target).floor().clamp(2, 12);
        return GridView.builder(
          // A few pixels of headroom at the top: the hover lift scales a tile up
          // in place, and with no top padding the top row's lift pokes past the
          // grid's own clip boundary and gets cut off.
          padding: EdgeInsets.fromLTRB(pageMargin(context), 8, pageMargin(context), 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: isCompact(context) ? 14 : 18,
            mainAxisSpacing: 22,
            childAspectRatio: 1 / 1.28,
          ),
          itemCount: copyrights.length,
          itemBuilder: (context, index) => _CopyrightTile(
            copyright: copyrights[index],
            onOpen: onOpen,
            onEdit: onEdit,
          ),
        );
      },
    );
  }
}

class _CopyrightTile extends ConsumerStatefulWidget {
  const _CopyrightTile({
    required this.copyright,
    required this.onOpen,
    this.onEdit,
  });

  final CopyrightCard copyright;
  final void Function(int copyrightId) onOpen;
  final void Function(int copyrightId)? onEdit;

  @override
  ConsumerState<_CopyrightTile> createState() => _CopyrightTileState();
}

class _CopyrightTileState extends ConsumerState<_CopyrightTile> {
  var _hovering = false;

  List<MenuAction> _menu() {
    final copyright = widget.copyright;
    final player = ref.read(playerProvider.notifier);
    final bulk = BulkActions(ref);

    return [
      MenuAction(
        label: tr('Open'),
        icon: Icons.open_in_new,
        onSelected: () => widget.onOpen(copyright.id),
      ),
      MenuAction(
        label: tr('Play all'),
        icon: Icons.play_arrow,
        onSelected: () async {
          final tracks = await bulk.tracksOfCopyright(copyright.id);
          if (tracks.isEmpty) return;
          await player.playAll(
            tracks,
            source: QueueSource.copyright,
            sourceRefId: copyright.id,
          );
        },
      ),
      MenuAction(
        label: tr('Add to the queue'),
        icon: Icons.playlist_add,
        onSelected: () async =>
            player.addToQueue(await bulk.tracksOfCopyright(copyright.id)),
      ),
      MenuAction(
        label: tr('Add to a playlist'),
        icon: Icons.library_add_outlined,
        onSelected: () async {
          final tracks = await bulk.tracksOfCopyright(copyright.id);
          if (mounted) await addTracksToPlaylist(context, ref, tracks);
        },
      ),
      addToHomeAction(
        context,
        ref,
        name: copyright.name,
        items: [(kind: HomeItemKind.copyright, refId: copyright.id)],
      ),
      const MenuAction.separator(),
      if (widget.onEdit != null)
        MenuAction(
          label: tr('Edit'),
          icon: Icons.edit_outlined,
          onSelected: () => widget.onEdit!(copyright.id),
        ),
      MenuAction(
        label: tr('Delete'),
        icon: Icons.delete_outline,
        isDestructive: true,
        onSelected: () => confirmDeleteCopyright(
          context,
          ref,
          id: copyright.id,
          name: copyright.name,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final copyright = widget.copyright;

    // Pick it up with a long press and drop it on the home page, like an album or
    // an artist: the same gesture everywhere, which is the point of
    // [LibraryDraggable].
    return LibraryDraggable(
      kind: HomeItemKind.copyright,
      refId: copyright.id,
      title: copyright.name,
      child: LongPressMenu(
      onMenu: (at) => showItemMenu(context, at, _menu()),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onTap: () => widget.onOpen(copyright.id),
          onSecondaryTapUp: (details) =>
              showItemMenu(context, details.globalPosition, _menu()),
          child: Column(
            children: [
              Expanded(
                child: AnimatedScale(
                  scale: _hovering ? 1.04 : 1,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  child: Artwork(
                    storedPath: copyright.imagePath,
                    borderRadius: 12,
                    fallbackSeed: copyright.name,
                    fallbackIcon: Icons.copyright,
                    heroTag: 'copyright-art-${copyright.id}',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                copyright.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 2),
              Text(
                [
                  if (copyright.characterCount > 0)
                    pluralize(copyright.characterCount, 'character'),
                  pluralize(copyright.trackCount, 'track'),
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
