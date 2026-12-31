import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/screen_size.dart';
import '../../domain/models/home_views.dart';
import 'query_fields.dart';
import '../../l10n/tr.dart';

/// Rewrites one search: what it looks for, what makes a match, how its answers
/// are ordered and gathered, and whether it leaves out what is already beside
/// it.
///
/// Out in the open rather than inside the collection panel it started in,
/// because a search is reached from two places -- the header of its block in a
/// collection, and its own tile when it sits at the top of a section -- and
/// "Edit" has to mean the same dialog from both.
///
/// Does nothing when the rule is emptied: a search with no rule has nothing to
/// find, and saving one would put a tile on the page that can never show
/// anything.
Future<void> editHomeSearch(
  BuildContext context,
  WidgetRef ref,
  HomeItemView search,
) async {
  final controller = TextEditingController(text: search.query ?? '');
  final titleController = TextEditingController(text: search.label ?? '');
  var type = search.queryType;
  var sort = search.querySort;
  var inverted = search.queryInverted;
  var group = search.queryGroup;
  var excludeDuplicates = search.queryExcludeDuplicates;

  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(tr('Edit the search')),
        content: SizedBox(
          width: 460,
          // Scrolls when a keyboard leaves it less room than it needs.
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8),
            child: QueryFields(
            controller: controller,
            titleController: titleController,
            type: type,
            sort: sort,
            onTypeChanged: (chosen) => setState(() => type = chosen),
            onSortChanged: (chosen) => setState(() => sort = chosen),
            inverted: inverted,
            onInvertedChanged: (chosen) => setState(() => inverted = chosen),
            group: group,
            onGroupChanged: (chosen) => setState(() => group = chosen),
            // Not on a phone, where the keyboard would hide most of the form.
            autofocus: !isCompact(context),
            onSubmitted: () => Navigator.of(context).pop(true),
            ),
          ),
        ),
        actionsAlignment: queryDialogActionsAlignment,
        actions: queryDialogActions(
          excludeDuplicates: excludeDuplicates,
          onExcludeDuplicatesChanged: (chosen) =>
              setState(() => excludeDuplicates = chosen),
          onCancel: () => Navigator.of(context).pop(false),
          onConfirm: () => Navigator.of(context).pop(true),
          confirmLabel: tr('Save'),
        ),
      ),
    ),
  );

  if (saved != true || controller.text.trim().isEmpty) return;
  final repository = ref.read(homeRepositoryProvider);
  await repository.setItemQuery(
    search.id,
    controller.text.trim(),
    type: type,
    sort: sort,
    inverted: inverted,
    group: group,
    excludeDuplicates: excludeDuplicates,
  );
  // Emptied means "go back to showing the rule", which is a different answer
  // from leaving it alone -- so it is written either way.
  final title = titleController.text.trim();
  await repository.renameItem(search.id, title.isEmpty ? null : title);
}
