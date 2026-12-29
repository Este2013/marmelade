import 'package:flutter/material.dart';

import '../../data/db/enums.dart';
import '../playlists/smart_query_field.dart';
import '../../l10n/tr.dart';

/// The icon a search type wears in its menu.
///
/// The home page's own vocabulary for the five things a search can come back
/// with -- the same marks a tile falls back to when it has no picture -- so
/// "Albums" is an album here as it is on the tile it will produce. "Any" is
/// the one with no tile of its own: it is all of them, hence the loop.
IconData homeQueryTypeIcon(HomeQueryType type) => switch (type) {
      HomeQueryType.any => Icons.all_inclusive,
      HomeQueryType.album => Icons.album_outlined,
      HomeQueryType.artist => Icons.person_outline,
      HomeQueryType.playlist => Icons.queue_music_outlined,
      HomeQueryType.track => Icons.music_note_outlined,
    };

/// The halves of a search: what to find and what to call it, what makes a
/// match, and how to order and gather the answers.
///
/// One widget rather than two copies, because the add dialog and the rule
/// editor inside a collection are asking the same question and any drift
/// between them would be a difference nobody meant.
///
/// What *not* to repeat -- [ExcludeDuplicatesCheck] -- is not in here: it sits
/// in the dialog's footer, which is the dialog's to lay out, and the two
/// dialogs share it through [queryDialogActions].
class QueryFields extends StatelessWidget {
  const QueryFields({
    super.key,
    required this.controller,
    required this.titleController,
    required this.type,
    required this.sort,
    required this.onTypeChanged,
    required this.onSortChanged,
    required this.inverted,
    required this.onInvertedChanged,
    this.group = HomeQueryGroup.none,
    this.onGroupChanged,
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// The search's own name. Optional: left empty, the tile and the block
  /// header print the rule instead, which is the only honest thing to call
  /// a search nobody has named.
  final TextEditingController titleController;
  final HomeQueryType type;
  final HomeQuerySort sort;
  final ValueChanged<HomeQueryType> onTypeChanged;
  final ValueChanged<HomeQuerySort> onSortChanged;

  /// Whether [sort] runs backwards.
  final bool inverted;
  final ValueChanged<bool> onInvertedChanged;

  /// What the answers are gathered under. Optional, so a place that has no use
  /// for it -- nothing yet does without -- can leave the menu inert.
  final HomeQueryGroup group;
  final ValueChanged<HomeQueryGroup>? onGroupChanged;
  final bool autofocus;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allowedSorts = HomeQuerySort.forType(type);
    final allowedGroups = HomeQueryGroup.forType(type);
    final reversed = inverted && sort.canInvert
        ? tr(' Reversed: {0}.', [sort.invertedLabel.toLowerCase()])
        : '';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // What to find, and what to call it, side by side and first: the type
        // is the first half of the sentence the fields make together --
        // "Albums where tag:hardcore" -- and the name is the one thing about a
        // search that has nothing to do with the rule below it, so it sits
        // with the question of what is being asked rather than after the
        // machinery.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DropdownMenu<HomeQueryType>(
                initialSelection: type,
                label: Text(tr('Find')),
                expandedInsets: EdgeInsets.zero,
                requestFocusOnTap: false,
                leadingIcon: Icon(homeQueryTypeIcon(type)),
                onSelected: (chosen) {
                  if (chosen == null) return;
                  onTypeChanged(chosen);
                  // What can be done to the answers depends on the type, so
                  // an order or a grouping the new type cannot obey falls
                  // back rather than being silently kept and silently
                  // ignored.
                  if (!HomeQuerySort.forType(chosen).contains(sort)) {
                    onSortChanged(HomeQuerySort.matched);
                  }
                  if (!HomeQueryGroup.forType(chosen).contains(group)) {
                    onGroupChanged?.call(HomeQueryGroup.none);
                  }
                },
                dropdownMenuEntries: [
                  for (final one in HomeQueryType.values)
                    DropdownMenuEntry(
                      value: one,
                      label: one.label,
                      leadingIcon: Icon(homeQueryTypeIcon(one)),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: titleController,
                decoration: InputDecoration(
                  labelText: tr('Query title'),
                  hintText: tr('Optional'),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SmartQueryField(
          controller: controller,
          autofocus: autofocus,
          onSubmitted: (_) => onSubmitted?.call(),
        ),
        const SizedBox(height: 12),
        // How to order the answers, and how to gather them. The direction sits
        // beside the order rather than inside it: every order has an
        // opposite, and spelling both into the menu would double its length
        // to say what one button says.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: DropdownMenu<HomeQuerySort>(
                // Keyed to the type: the entries change with it, and without
                // a key the menu keeps showing the label of an option it no
                // longer has.
                key: ValueKey('sort-$type'),
                initialSelection:
                    allowedSorts.contains(sort) ? sort : HomeQuerySort.matched,
                label: Text(tr('Sorted by')),
                expandedInsets: EdgeInsets.zero,
                requestFocusOnTap: false,
                onSelected: (chosen) =>
                    onSortChanged(chosen ?? HomeQuerySort.matched),
                dropdownMenuEntries: [
                  for (final one in allowedSorts)
                    DropdownMenuEntry(value: one, label: one.label),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _InvertButton(
              sort: sort,
              inverted: inverted,
              onChanged: onInvertedChanged,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownMenu<HomeQueryGroup>(
                key: ValueKey('group-$type'),
                initialSelection: allowedGroups.contains(group)
                    ? group
                    : HomeQueryGroup.none,
                label: Text(tr('Group by')),
                expandedInsets: EdgeInsets.zero,
                requestFocusOnTap: false,
                onSelected: (chosen) =>
                    onGroupChanged?.call(chosen ?? HomeQueryGroup.none),
                dropdownMenuEntries: [
                  for (final one in allowedGroups)
                    DropdownMenuEntry(value: one, label: one.label),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          tr('{0}{1} Without a title it shows the rule itself.', [_explain(type), reversed]),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  /// What the chosen type actually returns.
  ///
  /// Worth spelling out because the rule and the answer are different kinds of
  /// thing: every rule describes a song, and the type decides what that song
  /// stands for.
  static String _explain(HomeQueryType type) => switch (type) {
        HomeQueryType.track => tr('The songs that match.'),
        HomeQueryType.any =>
          tr('Everything the rule implies: the albums, then the artists, then the songs.'),
        _ => tr('The {0} holding a song that matches. The rule itself always describes a song -- this is what comes back.', [type.label.toLowerCase()]),
      };
}

/// The checkmark at the left of a search dialog's footer.
///
/// In the footer rather than among the fields because it is not part of the
/// rule: it says nothing about what to find, only whether to leave out what
/// is already on show beside it. That is a decision about the page the search
/// sits on, and the footer is where a dialog keeps decisions about what
/// happens when it closes.
class ExcludeDuplicatesCheck extends StatelessWidget {
  const ExcludeDuplicatesCheck({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => _FooterCheck(
        label: tr('Exclude duplicates'),
        // Spelled out because "duplicates" alone does not say of what: of
        // anything already in the same collection -- put there by hand, or
        // found by a search above this one, including from inside a collection
        // above.
        tooltip: tr('Leave out anything already here -- put there by hand, or found by a search above this one.'),
        value: value,
        onChanged: onChanged,
      );
}

/// The checkmark that makes a search a tile, beside [ExcludeDuplicatesCheck].
///
/// Only offered where there is a choice: a collection's panel lists a search in
/// place unless told otherwise, whereas at the top of a section there is nowhere
/// to list one and it is a tile whatever is said.
class ShowAsTileCheck extends StatelessWidget {
  const ShowAsTileCheck({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => _FooterCheck(
        label: tr('Show as a tile'),
        tooltip: tr('A tile that opens into what the search finds, instead of listing it here.'),
        value: value,
        onChanged: onChanged,
      );
}

/// One labelled checkmark for a dialog's footer.
class _FooterCheck extends StatelessWidget {
  const _FooterCheck({
    required this.label,
    required this.tooltip,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String tooltip;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: value,
                  onChanged: (checked) => onChanged(checked ?? false),
                ),
                Text(label, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How both search dialogs space their footer: the checkmark pushed to the
/// left edge and the buttons to the right.
const queryDialogActionsAlignment = MainAxisAlignment.spaceBetween;

/// The footer both search dialogs share.
///
/// Written once for the same reason [QueryFields] is: the dialog that adds a
/// search and the one that rewrites it are the same question asked at two
/// moments, and a footer that differed between them would be a difference
/// nobody chose.
///
/// [asTile] and [onAsTileChanged] add the second checkmark, for the dialog that
/// adds a search to a collection; left out, the footer is the one it has always
/// been.
List<Widget> queryDialogActions({
  required bool excludeDuplicates,
  required ValueChanged<bool> onExcludeDuplicatesChanged,
  required VoidCallback onCancel,
  required VoidCallback onConfirm,
  required String confirmLabel,
  bool? asTile,
  ValueChanged<bool>? onAsTileChanged,
}) =>
    [
      if (asTile == null || onAsTileChanged == null)
        ExcludeDuplicatesCheck(
          value: excludeDuplicates,
          onChanged: onExcludeDuplicatesChanged,
        )
      else
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeDuplicatesCheck(
              value: excludeDuplicates,
              onChanged: onExcludeDuplicatesChanged,
            ),
            ShowAsTileCheck(value: asTile, onChanged: onAsTileChanged),
          ],
        ),
      Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          TextButton(onPressed: onCancel, child: Text(tr('Cancel'))),
          FilledButton(onPressed: onConfirm, child: Text(confirmLabel)),
        ],
      ),
    ];

/// Turns the chosen order around.
///
/// Sized and boxed to line up with the field beside it: a `DropdownMenu` is
/// 56 high with its label above the line, and a bare `IconButton` next to one
/// floats in the middle of that instead of sitting on the same baseline.
class _InvertButton extends StatelessWidget {
  const _InvertButton({
    required this.sort,
    required this.inverted,
    required this.onChanged,
  });

  final HomeQuerySort sort;
  final bool inverted;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // Shuffled is the one order with no opposite, so the button says so
    // rather than offering to do nothing. Disabled by not being given a
    // callback would be the obvious way, but a toggle that flips between
    // enabled and disabled as the menu beside it changes is exactly the
    // thing Windows' accessibility bridge mishandles -- see the same note
    // on the rail buttons. It stays live and reports the reason instead.
    final can = sort.canInvert;
    final tooltip = can
        ? (inverted
            ? tr('Reversed: {0}', [sort.invertedLabel.toLowerCase()])
            : tr('Reverse the order'))
        : tr('A shuffle has no reverse');

    return SizedBox(
      height: 56,
      width: 56,
      child: Tooltip(
        message: tooltip,
        child: IconButton.filledTonal(
          isSelected: can && inverted,
          onPressed: () => onChanged(can && !inverted),
          icon: const Icon(Icons.swap_vert),
          style: can
              ? null
              : IconButton.styleFrom(
                  foregroundColor:
                      Theme.of(context).disabledColor,
                ),
        ),
      ),
    );
  }
}
