import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/os/platform_support.dart';
import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../widgets/selection.dart';
import 'home_actions.dart';
import 'home_drag.dart';
import 'item_menu.dart';
import 'section_header.dart';
import 'home_tile.dart';
import '../../l10n/tr.dart';

/// One section of the home page, in whichever layout it is set to.
class HomeSectionBlock extends ConsumerWidget {
  const HomeSectionBlock({
    super.key,
    required this.section,
    required this.actions,
    required this.onViewAll,
    required this.onAddItems,
    required this.dragIndex,
  });

  final HomeSectionView section;
  final HomeActions actions;

  /// Opens the section's full contents, for a list that had to cut itself off.
  final void Function(HomeSectionView section) onViewAll;

  final void Function(HomeSectionView section) onAddItems;

  /// This section's position in the reorderable list.
  ///
  /// Needed here rather than in the page because only the *header* starts a
  /// section drag: wrapping the whole block would mean a long press on a
  /// tile raced the tile's own drag, and which one won would come down to
  /// whose delay was shorter.
  final int dragIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watched here, where a rebuild is cheap, and handed down: the end-drop
    // zones exist only while something is in flight, and the layouts below
    // are plain widgets with no provider access of their own.
    final dragging = ref.watch(homeDragProvider) != null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ReorderableDelayedDragStartListener(
            index: dragIndex,
            // A held finger opens the header's menu, which leads to the list
            // sections are moved in.
            enabled: !isTouch,
            child: SectionHeader(
              section: section,
              onViewAll: () => onViewAll(section),
              onAddItems: () => onAddItems(section),
            ),
          ),
          // AnimatedSize around a child that is genuinely absent when
          // collapsed, rather than an AnimatedCrossFade: that keeps both
          // children built, which would park a folded section's play buttons
          // at zero height -- and a zero-area interactive widget corrupts the
          // Windows accessibility bridge and eventually kills the process.
          // AnimatedSize is the one of the two that is safe here.
          AnimatedSize(
            alignment: Alignment.topCenter,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: section.collapsed
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: section.isEmpty
                        ? _EmptySection(section: section)
                        : switch (section.layout) {
                            HomeLayout.grid => _Grid(
                                section: section,
                                actions: actions,
                                dragging: dragging,
                                ref: ref,
                              ),
                            HomeLayout.columns => _Columns(
                                section: section,
                                actions: actions,
                                dragging: dragging,
                                ref: ref,
                              ),
                            HomeLayout.list => _List(
                                section: section,
                                actions: actions,
                                dragging: dragging,
                                ref: ref,
                              ),
                          },
                  ),
          ),
        ],
      ),
    );
  }
}

class _EmptySection extends StatelessWidget {
  const _EmptySection({required this.section});

  final HomeSectionView section;

  /// What an empty section says, which depends on what fills it: a hand-made
  /// one is waiting for somebody, a computed one is waiting for something to
  /// happen, and the second needs to say what.
  String get _message => switch (section.source) {
        HomeSectionSource.curated when isTouch =>
          tr('Empty. Use the + beside the title to put something here.'),
        HomeSectionSource.curated =>
          tr('Empty. Use the + beside the title, or drag something here from anywhere in the library.'),
        HomeSectionSource.recentlyPlayed =>
          tr('Nothing played yet. This fills itself in as you listen.'),
        HomeSectionSource.favouriteTracks =>
          tr('No favourite songs yet. Give one a heart and it shows up here.'),
        HomeSectionSource.favouriteAlbums =>
          tr('No favourite albums yet. Give one a heart and it shows up here.'),
        HomeSectionSource.favouriteArtists =>
          tr('No favourite artists yet. Give one a heart and it shows up here.'),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Text(
        _message,
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({
    required this.section,
    required this.actions,
    required this.dragging,
    required this.ref,
  });

  final HomeSectionView section;
  final HomeActions actions;

  /// Whether something is in flight, which is the only time the end-drop
  /// zone is worth the space it takes.
  final bool dragging;

  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final items = section.preview;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        childAspectRatio: 0.76,
        crossAxisSpacing: 18,
        mainAxisSpacing: 18,
      ),
      // One extra cell for the end target, so the last position is reachable.
      itemCount: items.length + (_showEnd ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == items.length) {
          return Center(
            child: HomeDropEnd(
              enabled: true,
              axis: Axis.horizontal,
              onDrop: (dragged) => _move(dragged, beforeId: null),
            ),
          );
        }
        final item = items[index];
        return HomeDraggable(
          item: item,
          sectionId: section.id,
          enabled: _rearrangeable,
          axis: Axis.horizontal,
          preview: HomeDragPreview(title: item.displayTitle),
          onMenu: (at) => showItemMenu(context, at, homeItemMenu(context, ref, actions, item)),
          onBefore: (dragged) => _move(dragged, beforeId: item.id),
          onInto: (dragged) => _move(dragged, parentId: item.id),
          onCombine: (dragged) => _combine(dragged, item),
          child: Builder(
            builder: (tileContext) => HomeTile(
              item: item,
              onOpen: () => actions.open(tileContext, item),
              onPlay: () => actions.play(item),
              // Computed tiles get one too: there is nothing on the page to
              // remove, but the album, artist or song is real and can be
              // edited.
              onMenu: (at) => showItemMenu(context, at, homeItemMenu(context, ref, actions, item)),
            ),
          ),
        );
      },
    );
  }

  /// Dragging does not wait for Arrange mode.
  ///
  /// It cannot: an album dragged in from the albums grid arrives at a page
  /// that is not in Arrange mode and has no way to be put into one mid-drag,
  /// so the drop targets have to be live regardless. Once they are, making
  /// the page's *own* tiles need a mode to be picked up would be an
  /// inconsistency with nothing behind it. Arrange mode still gates the
  /// structural controls -- removing, renaming, layouts, section handles.
  ///
  /// A computed section is still out: its order is a fact about what was
  /// played, and dragging it would promise something the next play undoes.
  bool get _rearrangeable => section.source.isCurated;

  bool get _showEnd => _rearrangeable && dragging;

  void _move(HomeDrag dragged, {int? beforeId, int? parentId}) {
    applyHomeDrop(
      ref.read(homeRepositoryProvider),
      dragged,
      sectionId: section.id,
      parentId: parentId,
      beforeId: beforeId,
    );
  }

  /// Wraps the drop target and the dropped thing in a new collection.
  Future<void> _combine(HomeDrag dragged, HomeItemView target) async {
    final repository = ref.read(homeRepositoryProvider);
    final collectionId = await repository.wrapInCollection(
      sectionId: section.id,
      targetId: target.id,
    );
    if (collectionId == null) return;
    await applyHomeDrop(
      repository,
      dragged,
      sectionId: section.id,
      parentId: collectionId,
    );
  }


}

/// List rows in columns: as many as the width holds, every column stretched
/// so the rows fill the line edge to edge.
///
/// The list's rows, read left to right then down, the way the grid reads --
/// so a drop lands where it would in a grid, and the order does not reshuffle
/// between columns when the window is resized.
class _Columns extends StatelessWidget {
  const _Columns({
    required this.section,
    required this.actions,
    required this.dragging,
    required this.ref,
  });

  final HomeSectionView section;
  final HomeActions actions;
  final bool dragging;
  final WidgetRef ref;

  /// The narrowest a column may get: a thumbnail, a name that can still be
  /// read, the play button and a chevron.
  static const minColumnWidth = 280.0;

  static const _columnGap = 16.0;

  /// How many columns [width] holds, and how wide each one then is.
  ///
  /// As many as fit at [minColumnWidth], then all of them widened alike to
  /// take up what is left over, so there is no ragged margin on the right.
  /// Floored to whole pixels, or rounding can leave the last column a hair too
  /// wide for its line and wrap it.
  static ({int count, double width}) columnsFor(double width) {
    final count = math.max(
      1,
      ((width + _columnGap) / (minColumnWidth + _columnGap)).floor(),
    );
    final each = ((width - _columnGap * (count - 1)) / count).floorToDouble();
    return (count: count, width: math.max(0, each));
  }

  @override
  Widget build(BuildContext context) {
    final items = section.preview;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = columnsFor(constraints.maxWidth);
        return Wrap(
          spacing: _columnGap,
          runSpacing: 4,
          children: [
            for (final item in items)
              SizedBox(
                width: columns.width,
                child: HomeDraggable(
                  item: item,
                  sectionId: section.id,
                  enabled: _rearrangeable,
                  // Read across, like the grid: what comes before a row is the
                  // one to its left.
                  axis: Axis.horizontal,
                  preview: HomeDragPreview(title: item.displayTitle),
          onMenu: (at) => showItemMenu(context, at, homeItemMenu(context, ref, actions, item)),
                  onBefore: (dragged) => _move(dragged, beforeId: item.id),
                  onInto: (dragged) => _move(dragged, parentId: item.id),
                  onCombine: (dragged) => _combine(dragged, item),
                  child: Builder(
                    builder: (rowContext) => HomeRow(
                      item: item,
                      onOpen: () => actions.open(rowContext, item),
                      onPlay: () => actions.play(item),
                      onMenu: (at) => showItemMenu(context, at, homeItemMenu(context, ref, actions, item)),
                    ),
                  ),
                ),
              ),
            if (_showEnd)
              SizedBox(
                width: columns.width,
                child: HomeDropEnd(
                  enabled: true,
                  axis: Axis.vertical,
                  onDrop: (dragged) => _move(dragged, beforeId: null),
                ),
              ),
          ],
        );
      },
    );
  }

  /// See the grid's own note: dragging is always live, computed sections
  /// never are.
  bool get _rearrangeable => section.source.isCurated;

  bool get _showEnd => _rearrangeable && dragging;

  void _move(HomeDrag dragged, {int? beforeId, int? parentId}) {
    applyHomeDrop(
      ref.read(homeRepositoryProvider),
      dragged,
      sectionId: section.id,
      parentId: parentId,
      beforeId: beforeId,
    );
  }

  /// Wraps the drop target and the dropped thing in a new collection.
  Future<void> _combine(HomeDrag dragged, HomeItemView target) async {
    final repository = ref.read(homeRepositoryProvider);
    final collectionId = await repository.wrapInCollection(
      sectionId: section.id,
      targetId: target.id,
    );
    if (collectionId == null) return;
    await applyHomeDrop(
      repository,
      dragged,
      sectionId: section.id,
      parentId: collectionId,
    );
  }
}

class _List extends StatelessWidget {
  const _List({
    required this.section,
    required this.actions,
    required this.dragging,
    required this.ref,
  });

  final HomeSectionView section;
  final HomeActions actions;

  /// Whether something is in flight, which is the only time the end-drop
  /// zone is worth the space it takes.
  final bool dragging;

  final WidgetRef ref;

  /// How wide a list is allowed to get.
  ///
  /// A row is a thumbnail, a name and a play button, and letting that stretch
  /// across a maximised window puts the button most of a screen away from the
  /// name it belongs to. A grid has the opposite need -- more width is more
  /// tiles -- which is why only this half is capped.
  static const _maxWidth = 720.0;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: Column(
        children: [
          for (final item in section.preview)
            HomeDraggable(
              item: item,
              sectionId: section.id,
              enabled: _rearrangeable,
              axis: Axis.vertical,
              preview: HomeDragPreview(title: item.displayTitle),
          onMenu: (at) => showItemMenu(context, at, homeItemMenu(context, ref, actions, item)),
              onBefore: (dragged) => _move(dragged, beforeId: item.id),
              onInto: (dragged) => _move(dragged, parentId: item.id),
              onCombine: (dragged) => _combine(dragged, item),
              child: Builder(
                builder: (rowContext) => HomeRow(
                  item: item,
                  onOpen: () => actions.open(rowContext, item),
                  onPlay: () => actions.play(item),
                  onMenu: (at) => showItemMenu(context, at, homeItemMenu(context, ref, actions, item)),
                ),
              ),
            ),
          if (_showEnd) ...[
            const SizedBox(height: 8),
            HomeDropEnd(
              enabled: true,
              axis: Axis.vertical,
              onDrop: (dragged) => _move(dragged, beforeId: null),
            ),
          ],
        ],
      ),
    );
  }

  /// See the grid's own note: dragging is always live, computed sections
  /// never are.
  bool get _rearrangeable => section.source.isCurated;

  bool get _showEnd => _rearrangeable && dragging;

  void _move(HomeDrag dragged, {int? beforeId, int? parentId}) {
    applyHomeDrop(
      ref.read(homeRepositoryProvider),
      dragged,
      sectionId: section.id,
      parentId: parentId,
      beforeId: beforeId,
    );
  }

  /// Wraps the drop target and the dropped thing in a new collection.
  Future<void> _combine(HomeDrag dragged, HomeItemView target) async {
    final repository = ref.read(homeRepositoryProvider);
    final collectionId = await repository.wrapInCollection(
      sectionId: section.id,
      targetId: target.id,
    );
    if (collectionId == null) return;
    await applyHomeDrop(
      repository,
      dragged,
      sectionId: section.id,
      parentId: collectionId,
    );
  }

}
