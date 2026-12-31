import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/home_views.dart';
import '../../core/os/platform_support.dart';
import 'add_home_item.dart';
import 'arrange_home.dart';
import '../../widgets/selection.dart';
import 'collection_picture.dart';
import 'detail_overlay.dart';
import 'drag_scroll.dart';
import 'edit_search.dart';
import 'editable_picture.dart';
import 'home_drag.dart';
import 'home_overlay.dart';
import 'home_places.dart';
import 'home_actions.dart';
import 'home_tile.dart';
import 'item_menu.dart';
import 'search_results.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// Expands a collection tile into a panel showing what is inside it.
///
/// The panel grows out of the tile that was clicked rather than appearing in
/// the middle of the screen, so the thing that opened and the thing that was
/// pressed are visibly the same object. [from] is the tile's own context,
/// which is how the growth point is found.
///
/// A collection with a negative number is one a search made up -- the group of
/// songs found on one album, say -- and is shown as it is rather than looked up
/// on the page, with nothing in the panel that would change it: there is no row
/// to add to, to repicture, or to drop anything onto.
///
/// Recursive: a collection inside a collection opens another one of these on top, and
/// closing them walks back out the way it came in. That is the whole of
/// "recursively nested" -- there is no special case for depth, because every
/// level is the same widget.
Future<void> showHomeCollection(
  BuildContext from,
  HomeItemView collection,
  HomeActions actions,
) {
  return showHomeOverlay<void>(
    from,
    label: tr('Close {0}', [collection.title]),
    builder: (context) =>
        _CollectionPanel(collection: collection, actions: actions),
  );
}

/// The expanded contents of one collection.
class _CollectionPanel extends ConsumerStatefulWidget {
  const _CollectionPanel({required this.collection, required this.actions});

  final HomeItemView collection;
  final HomeActions actions;

  @override
  ConsumerState<_CollectionPanel> createState() => _CollectionPanelState();
}

class _CollectionPanelState extends ConsumerState<_CollectionPanel> {
  /// The grid is held back until the zoom has finished.
  ///
  /// Not for looks: a `ScaleTransition` is a `Transform`, and a transform
  /// rewrites the semantics geometry of every node inside it on every frame.
  /// A grid of tiles with play buttons inside a running scale is exactly the
  /// shape that floods the Windows accessibility bridge. Letting the panel
  /// zoom as a plain picture and bringing the interactive tiles in afterwards
  /// costs one frame of patience and takes that cost to nothing.
  var _settled = false;

  /// What each search in this collection currently matches, by its item id.
  final _resolved = <int, List<HomeItemView>>{};

  /// The rule each entry in [_resolved] was produced from, so rewriting one
  /// re-runs it rather than showing what the old one found.
  final _resolvedFor = <int, String>{};

  /// Whether this shows a collection a search made up, which nothing in the
  /// panel may change -- see [showHomeCollection].
  bool get _readOnly => widget.collection.isComputed;

  final _scroll = ScrollController();
  var _running = false;

  /// Set when the page changed while a resolve was already running, so the
  /// loop below takes another pass instead of dropping that change.
  var _again = false;

  /// The actions this panel hands to its tiles: albums, artists and playlists
  /// open on top of it rather than behind, and the editors close it first. See
  /// [overlayActions].
  HomeActions get _actions => overlayActions(context, widget.actions);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 330), () {
      if (mounted) setState(() => _settled = true);
    });

    // Nothing to run for a collection a search made up: everything in it is
    // an answer already.
    if (_readOnly) return;

    // fireImmediately, because the page almost certainly already has its
    // data by the time this panel opens -- waiting for a *change* would mean
    // the searches never ran at all on a collection nobody edits.
    ref.listenManual(
      homeProvider,
      (_, _) => _syncSearches(),
      fireImmediately: true,
    );
  }

  /// The collection as it is now, rather than as it was when the panel opened.
  ///
  /// The panel is a dialog route: nothing rebuilds it when the page behind
  /// changes, so holding the [HomeItemView] it was handed meant a search
  /// added from in here was written to the database and never shown. Looking
  /// the collection up by id on every build is what makes the panel live.
  HomeItemView? _lookUp(List<HomeSectionView>? page) =>
      page?.itemById(widget.collection.id);

  /// Runs any search whose results are missing or were found for an older
  /// version of its query, and forgets the ones whose rule has been deleted.
  ///
  /// Only the searches that list their answers here need running: one that is
  /// a tile shows nothing of what it finds until it is opened, and its own
  /// panel does the asking then.
  ///
  /// Driven from a listen on the page rather than from [initState]: a rule
  /// can be added, rewritten or removed while the panel is open, and each of
  /// those is a different list of results a moment later.
  ///
  /// Loops rather than returning early when one is already running. Two edits
  /// in quick succession -- adding a rule and then another -- would otherwise
  /// see the second arrive mid-resolve and be dropped, leaving results that
  /// are correct for a collection nobody has any more.
  Future<void> _syncSearches() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    do {
      _again = false;
      // Re-read every pass: the whole point of looping is that it changed.
      final collection = _lookUp(ref.read(homeProvider).value);
      if (collection == null) break;

      final present = {for (final child in collection.children) child.id};
      _resolved.removeWhere((id, _) => !present.contains(id));
      _resolvedFor.removeWhere((id, _) => !present.contains(id));

      final stale = [
        for (final child in collection.children)
          if (child.isSearchBlock &&
              _resolvedFor[child.id] != child.keyAmong(collection.children))
            child,
      ];
      for (final child in stale) {
        _resolved[child.id] = await ref.read(homeQueryItemsProvider)(child);
        _resolvedFor[child.id] = child.keyAmong(collection.children);
      }
    } while (_again && mounted);
    _running = false;
    if (mounted) setState(() {});
  }

  /// Drops something after the last item of a run.
  ///
  /// "After this run" is "before whatever follows it", which is how the rest
  /// of the ordering already works -- and when nothing follows, it is the
  /// end of the collection and needs no anchor at all.
  ///
  /// A search dropped here becomes a tile: this is the end of a run of tiles,
  /// and what lands among tiles is one of them.
  void _afterRun(HomeDrag dragged, HomeItemView collection, _Block run) {
    final children = collection.children;
    final last = run.items.isEmpty ? null : run.items.last;
    final at = last == null ? -1 : children.indexWhere((c) => c.id == last.id);
    final next = at >= 0 && at + 1 < children.length ? children[at + 1] : null;
    _move(dragged, parentId: collection.id, beforeId: next?.id, asTile: true);
  }

  /// The collection's contents, broken into the blocks that make it up.
  ///
  /// A run of tiles is one block -- hand-picked things, and searches that are
  /// tiles -- and each search that is not a tile is a block of its own, headed
  /// by the rule and filled with what it currently finds. That is what makes
  /// a search movable: it is a thing on the page with a handle, rather than a
  /// chip in the header describing something spliced invisibly into a flat
  /// grid.
  ///
  /// Order comes straight from the children, so moving a search among them is
  /// an ordinary reorder and needs no separate notion of where blocks sit.
  List<_Block> _blocks(HomeItemView collection) {
    final blocks = <_Block>[];
    var picked = <HomeItemView>[];

    void flush() {
      if (picked.isEmpty) return;
      blocks.add((search: null, items: picked));
      picked = [];
    }

    for (final child in collection.children) {
      if (child.isSearchBlock) {
        flush();
        blocks.add((search: child, items: _resolved[child.id] ?? const []));
      } else {
        picked.add(child);
      }
    }
    flush();
    return blocks;
  }

  Widget _body(ThemeData theme, HomeItemView collection, bool dragging) {
    final blocks = _blocks(collection);
    if (blocks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(48),
        child: Text(
          tr('Nothing in here yet.'),
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }

    return AnimatedOpacity(
      opacity: _settled ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      alwaysIncludeSemantics: true,
      child: DragScroll(
        controller: _scroll,
        active: dragging,
        child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(20),
        children: [
          for (final block in blocks)
            if (block.search case final search?)
              _SearchBlock(
                search: search,
                results: block.items,
                actions: _actions,
                // The dialog lives beside the menu that offers it, so a search
                // tile on the page itself edits the same way.
                onEdit: () => editHomeSearch(context, ref, search),
                onRemove: () =>
                    ref.read(homeRepositoryProvider).removeItem(search.id),
                onShowAsTile: () =>
                    ref.read(homeRepositoryProvider).setQueryAsTile(search.id, true),
                // The gap before a block is a place between blocks, so what
                // lands there is one: a search dropped on it stops being a
                // tile.
                onDropBefore: (dragged) => _move(
                  dragged,
                  parentId: collection.id,
                  beforeId: search.id,
                  asTile: false,
                ),
                onToggleCollapsed: () => ref
                    .read(homeRepositoryProvider)
                    .setItemCollapsed(search.id, !search.collapsed),
              )
            else
              _PickedBlock(
                items: block.items,
                collection: collection,
                dragging: dragging,
                readOnly: _readOnly,
                actions: _actions,
                onOpenMenu: _menuForChild,
                // Among tiles, so a search dropped before one is a tile.
                onBefore: (dragged, before) => _move(
                  dragged,
                  parentId: collection.id,
                  beforeId: before.id,
                  asTile: true,
                ),
                // Into a collection says nothing about how a search should
                // show: it goes in as whatever it already was.
                onInto: (dragged, target) =>
                    _move(dragged, parentId: target.id),
                onCombine: _combine,
                onAfterLast: (dragged) => _afterRun(dragged, collection, block),
              ),
          // The way to put something at the very end, which every other
          // target's "before this one" leaves unreachable. A new section's
          // worth of room, as it were: what a search is dropped on here ends
          // up on a line of its own, listing what it finds, rather than as a
          // tile in a run.
          if (dragging && !_readOnly)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: HomeDropEnd(
                enabled: true,
                axis: Axis.vertical,
                onDrop: (dragged) =>
                    _move(dragged, parentId: collection.id, asTile: false),
              ),
            ),
        ],
        ),
      ),
    );
  }

  /// [asTile] is what the place dropped on says about how a search should show:
  /// a place among tiles makes it one, a place between blocks makes it a block.
  /// Null says nothing -- see [applyHomeDrop].
  void _move(
    HomeDrag dragged, {
    required int parentId,
    int? beforeId,
    bool? asTile,
  }) {
    applyHomeDrop(
      ref.read(homeRepositoryProvider),
      dragged,
      sectionId: widget.collection.sectionId,
      parentId: parentId,
      beforeId: beforeId,
      asTile: asTile,
    );
  }

  /// Wraps a tile inside this collection and the dropped thing in a new
  /// collection of their own, nested one level deeper.
  ///
  /// Two tiles being made into a collection, so a search that is one of them is
  /// a tile in it.
  Future<void> _combine(HomeDrag dragged, HomeItemView target) async {
    final sectionId = widget.collection.sectionId;
    final repository = ref.read(homeRepositoryProvider);
    final collectionId = await repository.wrapInCollection(
      sectionId: sectionId,
      targetId: target.id,
    );
    if (collectionId == null) return;
    await applyHomeDrop(
      repository,
      dragged,
      sectionId: sectionId,
      parentId: collectionId,
      asTile: true,
    );
  }

  /// The right-click menu on a tile inside this panel.
  ///
  /// The same offers a tile on the page gets, because it is the same menu --
  /// a collection two levels down is still a collection, and having to close
  /// the panel to rename its picture would be a rule with no reason behind it.
  /// Plus, for a search that is a tile here, the way back to a block.
  List<MenuAction> _menuForChild(HomeItemView child) =>
      homeItemMenu(context, ref, _actions, child, inCollection: !_readOnly);

  /// Puts something new straight into this collection.
  Future<void> _addItems(HomeItemView collection) => addHomeItems(
        context,
        ref,
        title: collection.title,
        sectionId: collection.sectionId,
        parentId: collection.id,
      );

  /// Renames the collection -- and by touch, where the picture shows no button
  /// and the tiles are hard to drag, offers those two with it.
  void _edit(HomeItemView collection, Offset at) {
    if (!isTouch) {
      renameHomeItem(context, ref, collection);
      return;
    }
    showItemMenu(context, at, [
      MenuAction(
        label: tr('Rename'),
        icon: Icons.drive_file_rename_outline,
        onSelected: () => renameHomeItem(context, ref, collection),
      ),
      MenuAction(
        label: tr('Change picture'),
        icon: Icons.image_outlined,
        onSelected: () => pickCollectionPicture(context, ref, collection),
      ),
      MenuAction(
        label: tr('Arrange what is inside'),
        icon: Icons.swap_vert,
        onSelected: () => showArrangeHome(context, collectionId: collection.id),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A collection a search made up is not on the page to be looked up, and
    // nothing about it changes while it is open.
    final collection = _readOnly
        ? widget.collection
        : _lookUp(ref.watch(homeProvider).value) ?? widget.collection;
    final dragging = ref.watch(homeDragProvider) != null;

    return HomeOverlayCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(
            collection: collection,
            actions: _actions,
            // Both absent for a collection a search made up, which has no row
            // to put things in or to keep a picture on.
            onAddItems: _readOnly ? null : () => _addItems(collection),
            onEdit: _readOnly ? null : (at) => _edit(collection, at),
            onPickPicture: _readOnly
                ? null
                : () => pickCollectionPicture(context, ref, collection),
          ),
          const Divider(height: 1),
          Flexible(child: _body(theme, collection, dragging)),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.collection,
    required this.actions,
    required this.onAddItems,
    required this.onEdit,
    required this.onPickPicture,
  });

  final HomeItemView collection;
  final HomeActions actions;

  final VoidCallback? onAddItems;

  /// Pressed on the name, and told where that is.
  final void Function(Offset at)? onEdit;
  final VoidCallback? onPickPicture;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      child: Row(
        children: [
          EditablePicture(
            item: collection,
            onPressed: onPickPicture,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _Name(collection.title, onEdit: onEdit),
                if (collection.displaySubtitle != null)
                  Text(
                    collection.displaySubtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          // Icons alone on a phone, which leaves the name room to be read.
          if (isCompact(context)) ...[
            if (onAddItems != null)
              IconButton(
                tooltip: tr('Add items'),
                onPressed: onAddItems,
                icon: const Icon(Icons.add),
              ),
            IconButton.filled(
              tooltip: tr('Play all'),
              onPressed: () => actions.play(collection),
              icon: const Icon(Icons.play_arrow),
            ),
          ] else ...[
            if (onAddItems != null) ...[
              OutlinedButton.icon(
                onPressed: onAddItems,
                icon: const Icon(Icons.add),
                label: Text(tr('Add items')),
              ),
              const SizedBox(width: 8),
            ],
            FilledButton.icon(
              onPressed: () => actions.play(collection),
              icon: const Icon(Icons.play_arrow),
              label: Text(tr('Play all')),
            ),
            const SizedBox(width: 8),
          ],
          IconButton(
            tooltip: tr('Close'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

/// The collection's name, with the way to change it right behind it.
class _Name extends StatelessWidget {
  const _Name(this.name, {required this.onEdit});

  final String name;
  final void Function(Offset at)? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = Text(name, style: theme.textTheme.titleLarge);
    if (onEdit == null) return text;
    return Tooltip(
      message: isTouch ? tr('Edit') : tr('Rename'),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          final box = context.findRenderObject()! as RenderBox;
          onEdit!(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
        },
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: isTouch ? 8 : 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: text),
              const SizedBox(width: 8),
              Icon(
                Icons.edit_outlined,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One run of a collection's contents: either hand-picked items, or a search
/// and what it found.
typedef _Block = ({HomeItemView? search, List<HomeItemView> items});

/// A run of tiles, as a grid: hand-picked things, and searches that are tiles.
class _PickedBlock extends StatelessWidget {
  const _PickedBlock({
    required this.items,
    required this.collection,
    required this.dragging,
    required this.readOnly,
    required this.actions,
    required this.onOpenMenu,
    required this.onBefore,
    required this.onInto,
    required this.onCombine,
    required this.onAfterLast,
  });

  final List<HomeItemView> items;
  final HomeItemView collection;

  /// Whether something is in flight, which is the only time the trailing
  /// slot is worth the space it takes.
  final bool dragging;

  /// Whether these are the answers a search made up, which nobody placed and
  /// nothing can be dropped among.
  final bool readOnly;

  final HomeActions actions;
  final List<MenuAction> Function(HomeItemView) onOpenMenu;
  final void Function(HomeDrag dragged, HomeItemView before) onBefore;
  final void Function(HomeDrag dragged, HomeItemView target) onInto;
  final void Function(HomeDrag dragged, HomeItemView target) onCombine;

  /// Drops something at the end of this run, which for the last run in a
  /// collection is the end of the collection.
  final void Function(HomeDrag dragged) onAfterLast;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        childAspectRatio: 0.78,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
      ),
      // One extra cell while dragging, so the position *after* the last item
      // is reachable -- every other target means "before this one", which
      // leaves the end of a run with nothing to aim at.
      itemCount: items.length + (dragging && !readOnly ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == items.length) {
          return Center(
            child: HomeDropEnd(
              enabled: true,
              axis: Axis.horizontal,
              onDrop: onAfterLast,
            ),
          );
        }
        final child = items[index];
        return HomeDraggable(
          item: child,
          sectionId: collection.sectionId,
          // Live regardless of anything: a drag arriving from the library has
          // to be able to land in here. Except among a search's own answers,
          // which are not rows anybody placed.
          enabled: !readOnly,
          axis: Axis.horizontal,
          preview: HomeDragPreview(title: child.displayTitle),
          onMenu: (at) => showItemMenu(context, at, onOpenMenu(child)),
          onBefore: (dragged) => onBefore(dragged, child),
          onInto: (dragged) => onInto(dragged, child),
          onCombine: (dragged) => onCombine(dragged, child),
          child: Builder(
            builder: (tileContext) => HomeTile(
              item: child,
              onOpen: () => actions.open(tileContext, child),
              onPlay: () => actions.play(child),
              onMenu: (at) => showItemMenu(context, at, onOpenMenu(child)),
            ),
          ),
        );
      },
    );
  }
}

/// A search, headed by its rule and filled with what it currently finds.
///
/// Shaped after a section on the home page, and for the same reason: it is a
/// run of things with a title that says where they came from, and it has to
/// be movable among its neighbours. Holding the header picks the whole block
/// up; right-clicking it offers the things a rule can have done to it.
///
/// A search is shown this way, as a section of its own, or as a tile that opens
/// into what it finds -- and dragging it among the tiles of a run is what turns
/// the first into the second, as dragging a tile out to a line of its own turns
/// it back.
class _SearchBlock extends ConsumerStatefulWidget {
  const _SearchBlock({
    required this.search,
    required this.results,
    required this.actions,
    required this.onEdit,
    required this.onRemove,
    required this.onShowAsTile,
    required this.onDropBefore,
    required this.onToggleCollapsed,
  });

  final HomeItemView search;
  final List<HomeItemView> results;
  final HomeActions actions;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final VoidCallback onShowAsTile;
  final void Function(HomeDrag dragged) onDropBefore;
  final VoidCallback onToggleCollapsed;

  @override
  ConsumerState<_SearchBlock> createState() => _SearchBlockState();
}

class _SearchBlockState extends ConsumerState<_SearchBlock> {
  var _dragOver = false;
  final _hold = HomeHold();

  List<MenuAction> get _menu => [
        MenuAction(
          label: tr('Play what it found'),
          icon: Icons.play_arrow,
          onSelected: () => widget.actions.play(widget.search),
        ),
        const MenuAction.separator(),
        MenuAction(
          label: tr('Edit the search'),
          icon: Icons.edit_outlined,
          onSelected: widget.onEdit,
        ),
        MenuAction(
          label: tr('Rename'),
          icon: Icons.drive_file_rename_outline,
          onSelected: () => renameHomeItem(context, ref, widget.search),
        ),
        MenuAction(
          label: tr('Show as a tile'),
          icon: Icons.grid_view_outlined,
          onSelected: widget.onShowAsTile,
        ),
        MenuAction(
          label: tr('Move to...'),
          icon: Icons.drive_file_move_outlined,
          onSelected: () => moveHomeItemTo(context, ref, widget.search),
        ),
        MenuAction(
          label: tr('Remove the search'),
          icon: Icons.close,
          isDestructive: true,
          onSelected: widget.onRemove,
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final search = widget.search;
    final payload = HomeMove(item: search, sectionId: search.sectionId);

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // An insertion bar above the header, so a drag can be aimed at the
          // gap before this block rather than only at a tile inside one.
          DragTarget<HomeDrag>(
            onWillAcceptWithDetails: (_) {
              setState(() => _dragOver = true);
              return true;
            },
            onLeave: (_) => setState(() => _dragOver = false),
            onAcceptWithDetails: (details) {
              setState(() => _dragOver = false);
              widget.onDropBefore(details.data);
            },
            builder: (context, candidate, rejected) => AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: _dragOver ? 6 : 3,
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: _dragOver ? scheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          LongPressDraggable<HomeDrag>(
            data: payload,
            delay: const Duration(milliseconds: 220),
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: HomeDragPreview(
              title: search.displayTitle,
              icon: Icons.search,
            ),
            // Announced, like every other draggable on the page. Without it
            // nothing that depends on "something is in flight" existed while
            // a search block was being moved: no trailing slot on the run
            // below it, no gaps between sections, and no edge scrolling --
            // which is three symptoms of one omission.
            onDragStarted: () {
              _hold.start();
              ref.read(homeDragProvider.notifier).start(payload);
            },
            onDragUpdate: _hold.update,
            onDragEnd: (details) {
              ref.read(homeDragProvider.notifier).stop();
              if (details.wasAccepted || !_hold.still || !mounted) return;
              showItemMenu(context, _hold.at ?? Offset.zero, _menu);
            },
            onDraggableCanceled: (_, _) =>
                ref.read(homeDragProvider.notifier).stop(),
            child: Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                // The whole row, like a section's title bar on the page:
                // hitting the few characters of a rule is a worse target
                // than the line it sits on.
                onTap: widget.onToggleCollapsed,
                onSecondaryTapUp: (details) =>
                    showItemMenu(context, details.globalPosition, _menu),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        search.collapsed
                            ? Icons.chevron_right
                            : Icons.expand_more,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.search,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      // Expanded, not a Flexible beside a Spacer: those two
                      // split the row evenly, which cut a rule off at half the
                      // width with room to spare. Now that a rule can also say
                      // how it is grouped and that it leaves out duplicates,
                      // its sentence is long enough for that to show.
                      Expanded(
                        child: Text(
                          // Its own name when it has one, otherwise the rule
                          // -- which is the only honest thing to call a
                          // search nobody has named.
                          search.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      if (isTouch)
                        Builder(
                          builder: (context) => IconButton(
                            tooltip: tr('More'),
                            onPressed: () {
                              final box =
                                  context.findRenderObject()! as RenderBox;
                              showItemMenu(
                                context,
                                box.localToGlobal(
                                    box.size.center(Offset.zero)),
                                _menu,
                              );
                            },
                            icon: const Icon(Icons.more_vert),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (search.collapsed)
            const SizedBox.shrink()
          else if (widget.results.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                tr('Nothing matches it right now.'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            )
          else
            SearchResults(
              search: search,
              results: widget.results,
              actions: widget.actions,
            ),
        ],
      ),
    );
  }
}
