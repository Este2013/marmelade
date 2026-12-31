import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../data/repositories/home_repository.dart';
import '../../domain/models/home_views.dart';
import '../../widgets/selection.dart';
import '../tags/category_icons.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/long_press_menu.dart';
import '../../widgets/text_prompt.dart';
import '../../l10n/tr.dart';
import 'arrange_home.dart';

/// A section's title bar, and everywhere its settings live.
///
/// This replaced an arranging mode. Everything that mode used to reveal is
/// now attached to the thing it acts on: the icon collapses, hovering offers
/// a plus, right-clicking offers the rest, and a long press picks the whole
/// section up. Nothing has to be switched on first, and nothing is on screen
/// until it is wanted -- which is what the mode was trying to achieve by
/// hiding everything behind a toggle.
class SectionHeader extends ConsumerStatefulWidget {
  const SectionHeader({super.key, required this.section, required this.onViewAll, required this.onAddItems});

  final HomeSectionView section;
  final VoidCallback onViewAll;
  final VoidCallback onAddItems;

  @override
  ConsumerState<SectionHeader> createState() => _SectionHeaderState();
}

class _SectionHeaderState extends ConsumerState<SectionHeader> {
  var _hovering = false;

  /// The edit button's menu is open, which keeps the button showing.
  var _editing = false;

  HomeRepository get _repository => ref.read(homeRepositoryProvider);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final section = widget.section;

    return Material(
      // Transparent, not a surface of its own: the ink has to land on
      // something, but the header is not a card and should not read as one.
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(10),
      child: LongPressMenu(
      onMenu: (at) => showItemMenu(context, at, _menu(context)),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        // The whole bar is one target. The Spacer below stretches the row the
        // full width, so the empty space to the right of a short title
        // behaves exactly as the title does -- hitting the few characters of a
        // word is a worse target than the row it sits in.
        onTap: () =>
            _repository.setSectionCollapsed(section.id, !section.collapsed),
        onSecondaryTapUp: (details) =>
            showItemMenu(context, details.globalPosition, _menu(context)),
        // InkWell's own hover rather than a MouseRegion around it: one source
        // of truth for "the pointer is on this bar", which is what the plus
        // fades in on.
        onHover: (over) => setState(() => _hovering = over),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            spacing: 8,
            children: [
              // Still a real button, even though the whole bar now does the
              // same thing: an InkWell is not focusable on its own here, so
              // dropping it would leave collapsing reachable by mouse only.
              // It simply absorbs the tap within its own few pixels.
              _CollapseButton(
                collapsed: section.collapsed,
                icon: section.icon,
                onTap: () => _repository.setSectionCollapsed(
                  section.id,
                  !section.collapsed,
                ),
              ),

              // The title and what goes with it, packed to the left; the
              // Expanded is what stretches the bar the full width, so the
              // empty space is a target too, and pushes the edit button to
              // the far end. (A Spacer beside the Flexible title would split
              // the free space with it and leave the button mid-bar.)
              Expanded(
                child: Row(
                  spacing: 8,
                  children: [
                    Flexible(
                      child: Text(
                        section.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),

                    // Only ever an icon. A chip wide enough to read "Add items to
                    // Pinned" is a chip that moves the title every time the pointer
                    // crosses the row, and the plus says the same thing in a corner
                    // of the space.
                    if (section.source.isCurated)
                      AnimatedOpacity(
                        opacity: _hovering || isTouch ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        // Kept in the tree at every opacity: toggling a button in
                        // and out rewrites its semantics node rather than updating
                        // it, which is what floods the Windows accessibility bridge.
                        alwaysIncludeSemantics: true,
                        child: IconButton(
                          tooltip: tr('Add items to "{0}"', [section.title]),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onAddItems,
                          iconSize: 20,
                          icon: const Icon(Icons.add),
                        ),
                      ),

                    if (section.hasMore && !section.collapsed)
                      TextButton(
                        onPressed: widget.onViewAll,
                        child: Text(tr('View all {0}', [section.items.length])),
                      ),
                  ],
                ),
              ),

              // The section's settings, the layout first, at the far end of
              // the bar. The layout used to be a right-click item that swapped
              // grid for list; with three to choose from, flipping through them
              // one menu at a time was the wrong control, and a picker that
              // shows all three at once wants a button of its own.
              //
              // Revealed with the plus, and held while its menu is open (the
              // pointer leaves the bar for the menu). Kept in the tree at
              // every opacity, for the same reason as the plus.
              AnimatedOpacity(
                opacity: _hovering || _editing || isTouch ? 1 : 0,
                duration: const Duration(milliseconds: 140),
                alwaysIncludeSemantics: true,
                child: PopupMenuButton<VoidCallback>(
                  key: const Key('section-edit'),
                  tooltip: tr('Edit "{0}"', [section.title]),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  position: PopupMenuPosition.under,
                  // Wider than a menu's own limit, for three labelled layouts
                  // side by side.
                  constraints: const BoxConstraints(minWidth: 200, maxWidth: 360),
                  onOpened: () => setState(() => _editing = true),
                  onCanceled: () => setState(() => _editing = false),
                  onSelected: (action) {
                    setState(() => _editing = false);
                    action();
                  },
                  itemBuilder: (context) => [
                    _LayoutPicker(
                      current: section.layout,
                      onChanged: (layout) => _repository.setSectionLayout(section.id, layout),
                    ),
                    const PopupMenuDivider(),
                    for (final action in _settings(context))
                      if (action.isSeparator)
                        const PopupMenuDivider()
                      else
                        PopupMenuItem<VoidCallback>(
                          value: action.onSelected,
                          child: MenuActionRow(action: action),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  /// The right-click menu. The layout is not in it: that is the edit button's,
  /// where all three can be seen at once.
  List<MenuAction> _menu(BuildContext context) {
    final section = widget.section;
    return [
      MenuAction(
        label: section.collapsed ? tr('Expand') : tr('Collapse'),
        icon: section.collapsed ? Icons.unfold_more : Icons.unfold_less,
        onSelected: () => _repository.setSectionCollapsed(section.id, !section.collapsed),
      ),
      const MenuAction.separator(),
      ..._settings(context),
    ];
  }

  List<MenuAction> _settings(BuildContext context) => [
        ...sectionSettings(context, ref, widget.section, onAddItems: widget.onAddItems),
        // Where sections are put in order by touch: holding this bar opens its
        // menu there, so it cannot pick the section up as well.
        if (isTouch) ...[
          const MenuAction.separator(),
          MenuAction(label: tr('Arrange Home'), icon: Icons.swap_vert, onSelected: () => showArrangeHome(context)),
        ],
      ];
}

/// What a section's menus offer: naming, the icon, adding and removing.
///
/// Shared by its title bar and the list the page is arranged in.
List<MenuAction> sectionSettings(BuildContext context, WidgetRef ref, HomeSectionView section, {required VoidCallback onAddItems}) {
  return [
    MenuAction(label: tr('Rename'), icon: Icons.edit_outlined, onSelected: () => _renameSection(context, ref, section)),
    MenuAction(label: section.icon == null ? tr('Give it an icon') : tr('Change its icon'), icon: Icons.emoji_symbols_outlined, onSelected: () => _pickIcon(context, ref, section)),
    if (section.source.isCurated) MenuAction(label: tr('Add items'), icon: Icons.add, onSelected: onAddItems),
    const MenuAction.separator(),
    MenuAction(label: tr('Remove section'), icon: Icons.delete_outline, isDestructive: true, onSelected: () => _confirmRemove(context, ref, section)),
  ];
}

Future<void> _renameSection(BuildContext context, WidgetRef ref, HomeSectionView section) async {
  // Read first: the bar that asked may be gone by the time there is an answer.
  final repository = ref.read(homeRepositoryProvider);
  final name = await askForText(context, title: tr('Rename section'), label: tr('Name'), initial: section.title, confirm: tr('Rename'));
  if (name == null || name.trim().isEmpty) return;
  await repository.renameSection(section.id, name.trim());
}

Future<void> _pickIcon(BuildContext context, WidgetRef ref, HomeSectionView section) async {
  final repository = ref.read(homeRepositoryProvider);
  final chosen = await showDialog<int?>(
    context: context,
    builder: (context) => _IconPicker(current: section.icon),
  );
  // A dismissed dialog and "no icon" are different answers, and only the
  // second should write. The sentinel is the code point of the clear
  // option, which no real icon uses.
  if (chosen == null) return;
  await repository.setSectionIcon(section.id, chosen == _IconPicker.none ? null : chosen);
}

Future<void> _confirmRemove(BuildContext context, WidgetRef ref, HomeSectionView section) async {
  final repository = ref.read(homeRepositoryProvider);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Remove "{0}"?', [section.title])),
      content: Text(
        section.source.isCurated
            ? tr('The items in it are only removed from the home page. Nothing is deleted from your library.')
            : tr('It can be added again from "New section".'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Keep'))),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Remove'))),
      ],
    ),
  );
  if (confirmed != true) return;
  await repository.removeSection(section.id);
}

/// The three layouts side by side at the top of the edit menu, the one in use
/// marked. Choosing one sets it and closes the menu.
///
/// One control rather than three menu items: the choice is one of three, and a
/// segmented button says so where three rows with a tick on one only imply it.
class _LayoutPicker extends PopupMenuEntry<VoidCallback> {
  const _LayoutPicker({required this.current, required this.onChanged});

  final HomeLayout current;
  final void Function(HomeLayout layout) onChanged;

  @override
  double get height => 64;

  @override
  bool represents(VoidCallback? value) => false;

  @override
  State<_LayoutPicker> createState() => _LayoutPickerState();
}

class _LayoutPickerState extends State<_LayoutPicker> {
  static IconData _icon(HomeLayout layout) => switch (layout) {
        HomeLayout.grid => Icons.grid_view,
        HomeLayout.columns => Icons.view_column_outlined,
        HomeLayout.list => Icons.view_list,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('Layout'),
            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          SegmentedButton<HomeLayout>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              // Widest to narrowest: tiles, rows in columns, one column.
              for (final layout in const [HomeLayout.grid, HomeLayout.columns, HomeLayout.list])
                ButtonSegment(value: layout, icon: Icon(_icon(layout), size: 16), label: Text(layout.label)),
            ],
            selected: {widget.current},
            onSelectionChanged: (chosen) {
              Navigator.of(context).pop();
              if (chosen.first != widget.current) widget.onChanged(chosen.first);
            },
          ),
        ],
      ),
    );
  }
}

/// The section's icon, which is also how it rolls up.
///
/// One control doing both jobs rather than an icon beside a chevron: a
/// section that has been given a mark should show that mark, and the place
/// the chevron was is exactly where somebody reaches to fold the thing away.
/// Hovering swaps in the chevron so the second job stays discoverable.
class _CollapseButton extends StatefulWidget {
  const _CollapseButton({required this.collapsed, required this.icon, required this.onTap});

  final bool collapsed;
  final int? icon;
  final VoidCallback onTap;

  @override
  State<_CollapseButton> createState() => _CollapseButtonState();
}

class _CollapseButtonState extends State<_CollapseButton> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasIcon = widget.icon != null;
    final showChevron = !hasIcon || _hovering;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: IconButton(
        tooltip: widget.collapsed ? tr('Expand') : tr('Collapse'),
        visualDensity: VisualDensity.compact,
        onPressed: widget.onTap,
        icon: Icon(showChevron ? (widget.collapsed ? Icons.chevron_right : Icons.expand_more) : tagCategoryIcon(widget.icon), color: hasIcon && !_hovering ? scheme.primary : null),
      ),
    );
  }
}

/// Picks one of the fixed icons a section can wear.
///
/// The same list tag categories use, and for the same reason: a code point
/// handed to `IconData` at runtime defeats icon-font tree-shaking, so the
/// stored number is only ever looked up in a list the compiler can see.
class _IconPicker extends StatelessWidget {
  const _IconPicker({required this.current});

  final int? current;

  /// Returned for "no icon". Zero is not a code point any glyph here uses.
  static const none = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('Section icon')),
      content: SizedBox(
        width: 400,
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final entry in tagCategoryIcons)
              IconButton(
                tooltip: entry.name,
                isSelected: current == entry.icon.codePoint,
                onPressed: () => Navigator.of(context).pop(entry.icon.codePoint),
                icon: Icon(entry.icon, color: current == entry.icon.codePoint ? scheme.primary : null),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
        if (current != null) TextButton(onPressed: () => Navigator.of(context).pop(none), child: Text(tr('No icon'))),
      ],
    );
  }
}
