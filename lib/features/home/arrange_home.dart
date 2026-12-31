import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/home_views.dart';
import '../../l10n/tr.dart';
import '../../widgets/selection.dart';
import '../../widgets/time_text.dart' show pluralize;
import '../tags/category_icons.dart';
import 'add_home_item.dart';
import 'edit_search.dart';
import 'collection_picture.dart';
import 'home_artwork.dart';
import 'home_places.dart';
import 'section_header.dart';

/// Opens the home page as a list to be put in order.
///
/// For a finger, which covers the tile it drags, sees two or three rows of
/// them at a time, and has to scroll and swipe with the same movement. Here
/// everything is one short row with a handle, and only the handle drags.
///
/// [collectionId] opens the inside of one collection instead.
Future<void> showArrangeHome(BuildContext context, {int? collectionId}) =>
    showDialog<void>(
      context: context,
      builder: (_) => Dialog.fullscreen(
        child: ArrangeHomeView(collectionId: collectionId),
      ),
    );

/// One line of the list: a section's title, or an item under it.
///
/// [section] is null inside a collection, which has no titles.
typedef ArrangeRow = ({
  int sectionId,
  HomeSectionView? section,
  HomeItemView? item,
});

/// The page as lines, leaving out the sections that fill themselves: there is
/// no order in them to change.
List<ArrangeRow> arrangeRows(List<HomeSectionView> page) => [
      for (final section in page)
        if (section.source.isCurated) ...[
          (sectionId: section.id, section: section, item: null),
          for (final item in section.items)
            (sectionId: section.id, section: null, item: item),
        ],
    ];

/// Where the item at [from] ends up when it is let go at [to]: under the title
/// above it, before the item below it, or last when a title or nothing follows.
///
/// [to] counts without the dragged line, as the list reports it. Let go above
/// the first title, it goes to the top of the first section.
({int sectionId, int? beforeId}) arrangeDrop(
  List<ArrangeRow> rows,
  int from,
  int to,
) {
  final rest = [...rows]..removeAt(from);
  final at = to == 0 && rest.firstOrNull?.section != null ? 1 : to;
  final next = at < rest.length ? rest[at].item : null;
  return (
    sectionId: at == 0 ? rows[from].sectionId : rest[at - 1].sectionId,
    beforeId: next?.id,
  );
}

class ArrangeHomeView extends ConsumerStatefulWidget {
  const ArrangeHomeView({super.key, this.collectionId});

  final int? collectionId;

  @override
  ConsumerState<ArrangeHomeView> createState() => _ArrangeHomeViewState();
}

class _ArrangeHomeViewState extends ConsumerState<ArrangeHomeView> {
  var _sectionsOnly = false;

  /// The order a drag just asked for, shown until the page says the same.
  /// Without it the line jumps back for as long as saving takes.
  List<ArrangeRow>? _held;
  List<HomeSectionView>? _heldSections;
  var _saving = 0;

  Future<void> _save(Future<void> Function() write) async {
    _saving++;
    try {
      await write();
    } finally {
      _saving--;
    }
  }

  void _moveItem(List<ArrangeRow> rows, int from, int to) {
    final place = arrangeDrop(rows, from, to);
    final moved = rows[from];
    final rest = [...rows]..removeAt(from);
    final at = to == 0 && rest.firstOrNull?.section != null ? 1 : to;
    setState(() {
      _held = rest
        ..insert(
          at,
          (sectionId: place.sectionId, section: null, item: moved.item),
        );
    });
    _save(() => ref.read(homeRepositoryProvider).moveItem(
          moved.item!.id,
          sectionId: place.sectionId,
          newParentId: widget.collectionId,
          beforeId: place.beforeId,
        ));
  }

  void _moveSection(List<HomeSectionView> sections, int from, int to) {
    final rest = [...sections]..removeAt(from);
    final beforeId = to < rest.length ? rest[to].id : null;
    setState(() => _heldSections = [...rest]..insert(to, sections[from]));
    _save(() => ref
        .read(homeRepositoryProvider)
        .moveSection(sections[from].id, beforeId: beforeId));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(homeProvider, (_, _) {
      if (_saving > 0) return;
      setState(() {
        _held = null;
        _heldSections = null;
      });
    });
    final page = ref.watch(homeProvider).value ?? const <HomeSectionView>[];
    final collectionId = widget.collectionId;
    final collection = collectionId == null ? null : page.itemById(collectionId);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: tr('Close'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        title: Text(collection?.title ?? tr('Arrange Home')),
        actions: [
          if (collection != null)
            IconButton(
              tooltip: tr('Add items'),
              onPressed: () => addHomeItems(
                context,
                ref,
                title: collection.title,
                sectionId: collection.sectionId,
                parentId: collection.id,
              ),
              icon: const Icon(Icons.add),
            ),
        ],
        bottom: collectionId != null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(56),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: false, label: Text(tr('Tiles'))),
                        ButtonSegment(value: true, label: Text(tr('Sections'))),
                      ],
                      selected: {_sectionsOnly},
                      onSelectionChanged: (chosen) =>
                          setState(() => _sectionsOnly = chosen.first),
                    ),
                  ),
                ),
              ),
      ),
      body: _sectionsOnly
          ? _sections(_heldSections ?? page)
          : _items(
              _held ??
                  (collectionId == null
                      ? arrangeRows(page)
                      : [
                          for (final child
                              in collection?.children ?? const <HomeItemView>[])
                            (
                              sectionId: child.sectionId,
                              section: null,
                              item: child,
                            ),
                        ]),
            ),
    );
  }

  Widget _sections(List<HomeSectionView> sections) =>
      ReorderableListView.builder(
        key: const ValueKey('sections'),
        padding: const EdgeInsets.only(bottom: 24),
        buildDefaultDragHandles: false,
        itemCount: sections.length,
        onReorderStart: (_) => HapticFeedback.mediumImpact(),
        onReorderItem: (from, to) => _moveSection(sections, from, to),
        itemBuilder: (context, index) => _Line(
          key: ValueKey(sections[index].id),
          index: index,
          leading: Icon(_iconOf(sections[index])),
          title: sections[index].title,
          subtitle: pluralize(sections[index].items.length, 'item'),
          menu: () => _sectionMenu(sections[index]),
        ),
      );

  Widget _items(List<ArrangeRow> rows) {
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(tr('Nothing in here yet.')),
        ),
      );
    }
    return ReorderableListView.builder(
      key: const ValueKey('items'),
      padding: const EdgeInsets.only(bottom: 24),
      buildDefaultDragHandles: false,
      itemCount: rows.length,
      onReorderStart: (_) => HapticFeedback.mediumImpact(),
      onReorderItem: (from, to) => _moveItem(rows, from, to),
      itemBuilder: (context, index) {
        final (:sectionId, :section, :item) = rows[index];
        if (section != null) {
          return _SectionTitle(
            key: ValueKey('section-$sectionId'),
            section: section,
            icon: _iconOf(section),
            menu: () => _sectionMenu(section),
            onAdd: () => _addTo(section),
          );
        }
        return _Line(
          key: ValueKey(item!.id),
          index: index,
          leading: HomeArtwork(item: item, size: 40, radius: 6),
          title: item.displayTitle,
          subtitle: item.displaySubtitle,
          menu: () => _itemMenu(item),
          onTap: item.isCollection
              ? () => showArrangeHome(context, collectionId: item.id)
              : null,
        );
      },
    );
  }

  static IconData _iconOf(HomeSectionView section) => section.icon == null
      ? Icons.view_agenda_outlined
      : tagCategoryIcon(section.icon);

  void _addTo(HomeSectionView section) => addHomeItems(
        context,
        ref,
        title: section.title,
        sectionId: section.id,
      );

  List<MenuAction> _sectionMenu(HomeSectionView section) => sectionSettings(
        context,
        ref,
        section,
        onAddItems: () => _addTo(section),
      );

  /// What can be done to a tile's place and name. Playing it and editing the
  /// album behind it are for the page itself.
  List<MenuAction> _itemMenu(HomeItemView item) => [
        if (item.isCollection)
          MenuAction(
            label: tr('Arrange what is inside'),
            icon: Icons.swap_vert,
            onSelected: () => showArrangeHome(context, collectionId: item.id),
          ),
        if (item.isSearch)
          MenuAction(
            label: tr('Edit the search'),
            icon: Icons.tune,
            onSelected: () => editHomeSearch(context, ref, item),
          ),
        if (item.isCollection || item.isSearch) ...[
          MenuAction(
            label: tr('Rename'),
            icon: Icons.edit_outlined,
            onSelected: () => renameHomeItem(context, ref, item),
          ),
          MenuAction(
            label: tr('Change picture'),
            icon: Icons.image_outlined,
            onSelected: () => pickCollectionPicture(context, ref, item),
          ),
        ],
        MenuAction(
          label: tr('Move to...'),
          icon: Icons.drive_file_move_outlined,
          onSelected: () => moveHomeItemTo(context, ref, item),
        ),
        const MenuAction.separator(),
        MenuAction(
          label: tr('Remove from home'),
          icon: Icons.close,
          isDestructive: true,
          onSelected: () => ref.read(homeRepositoryProvider).removeItem(item.id),
        ),
      ];
}

/// A line that can be dragged by its handle. A tap opens its menu, or
/// [onTap] when it has something better to do.
class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.index,
    required this.leading,
    required this.title,
    required this.menu,
    this.subtitle,
    this.onTap,
  });

  final int index;
  final Widget leading;
  final String title;
  final String? subtitle;
  final List<MenuAction> Function() menu;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    void open() {
      final box = context.findRenderObject()! as RenderBox;
      showItemMenu(
        context,
        box.localToGlobal(box.size.centerRight(Offset.zero)),
        menu(),
      );
    }

    return ListTile(
      contentPadding: const EdgeInsetsDirectional.only(start: 16),
      leading: leading,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap ?? open,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: tr('More'),
            onPressed: open,
            icon: const Icon(Icons.more_vert),
          ),
          ReorderableDragStartListener(
            index: index,
            child: Semantics(
              label: tr('Drag to move'),
              child: const SizedBox(
                width: 56,
                height: 56,
                child: Icon(Icons.drag_handle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    super.key,
    required this.section,
    required this.icon,
    required this.menu,
    required this.onAdd,
  });

  final HomeSectionView section;
  final IconData icon;
  final List<MenuAction> Function() menu;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceContainerHigh,
      padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              section.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
          ),
          IconButton(
            tooltip: tr('Add items to "{0}"', [section.title]),
            onPressed: onAdd,
            icon: const Icon(Icons.add),
          ),
          Builder(
            builder: (context) => IconButton(
              tooltip: tr('Edit "{0}"', [section.title]),
              onPressed: () {
                final box = context.findRenderObject()! as RenderBox;
                showItemMenu(
                  context,
                  box.localToGlobal(box.size.center(Offset.zero)),
                  menu(),
                );
              },
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}
