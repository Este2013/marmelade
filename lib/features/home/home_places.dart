import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/read_once.dart';
import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../l10n/tr.dart';
import '../../widgets/selection.dart';
import '../../widgets/text_prompt.dart';
import '../tags/category_icons.dart';

/// Somewhere on the home page a tile can be: a section, or a collection in one.
typedef HomePlace = ({int sectionId, int? parentId, String title});

/// Something in the library that can be a tile.
typedef HomeRef = ({HomeItemKind kind, int refId});

/// Asks where on the home page to put something, by name.
///
/// The way to move a tile further than a finger can comfortably drag it, and
/// into a collection without having to aim at one.
///
/// [moving] is the tile being moved: it cannot go inside itself, nor to where
/// it already is. Null when something new is being put on the page.
///
/// Answers null when dismissed. A new section is made on the way, named after
/// [name] unless something else is typed.
Future<HomePlace?> chooseHomePlace(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String name,
  HomeItemView? moving,
}) async {
  // Read first: what asked may be gone by the time there is an answer.
  final repository = ref.read(homeRepositoryProvider);
  final page = await readOnce(ref, homeProvider);
  if (!context.mounted) return null;

  final chosen = await showDialog<_Place>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      contentPadding: const EdgeInsets.symmetric(vertical: 16),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final place in _placesOn(page, moving))
              ListTile(
                contentPadding: EdgeInsetsDirectional.only(
                  start: 24 + 24.0 * place.depth,
                  end: 24,
                ),
                leading: Icon(place.icon),
                title: Text(
                  place.at.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: place.here ? const Icon(Icons.check) : null,
                enabled: !place.here,
                onTap: () => Navigator.of(context).pop(place),
              ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.add),
              title: Text(tr('New section')),
              onTap: () => Navigator.of(context).pop(_newSection),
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
  if (chosen == null) return null;
  if (chosen != _newSection) return chosen.at;

  if (!context.mounted) return null;
  final typed = await askForText(
    context,
    title: tr('New section'),
    label: tr('Name'),
    initial: name,
    confirm: tr('Create'),
  );
  if (typed == null) return null;
  final called = typed.trim().isEmpty ? name : typed.trim();
  final id = await repository.addSection(title: called);
  return (sectionId: id, parentId: null, title: called);
}

typedef _Place = ({HomePlace at, int depth, IconData icon, bool here});

const _Place _newSection = (
  at: (sectionId: 0, parentId: null, title: ''),
  depth: 0,
  icon: Icons.add,
  here: false,
);

/// Every section somebody fills by hand, each followed by the collections in it.
Iterable<_Place> _placesOn(
  List<HomeSectionView> page,
  HomeItemView? moving,
) sync* {
  bool holds(List<HomeItemView> items) =>
      moving != null && items.any((item) => item.id == moving.id);

  Iterable<_Place> inside(List<HomeItemView> items, int depth) sync* {
    if (depth > 8) return;
    for (final item in items) {
      if (!item.isCollection || item.id == moving?.id) continue;
      yield (
        at: (sectionId: item.sectionId, parentId: item.id, title: item.title),
        depth: depth,
        icon: Icons.grid_view_outlined,
        here: holds(item.children),
      );
      yield* inside(item.children, depth + 1);
    }
  }

  for (final section in page) {
    if (!section.source.isCurated) continue;
    yield (
      at: (sectionId: section.id, parentId: null, title: section.title),
      depth: 0,
      icon: section.icon == null
          ? Icons.view_agenda_outlined
          : tagCategoryIcon(section.icon),
      here: holds(section.items),
    );
    yield* inside(section.items, 1);
  }
}

/// Moves a tile to the end of a place picked by name.
Future<void> moveHomeItemTo(
  BuildContext context,
  WidgetRef ref,
  HomeItemView item,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final repository = ref.read(homeRepositoryProvider);
  final place = await chooseHomePlace(
    context,
    ref,
    title: tr('Move "{0}" to', [item.displayTitle]),
    name: item.displayTitle,
    moving: item,
  );
  if (place == null) return;
  await repository.moveItem(
    item.id,
    sectionId: place.sectionId,
    newParentId: place.parentId,
  );
  messenger?.showSnackBar(
    SnackBar(content: Text(tr('Moved to "{0}"', [place.title]))),
  );
}

/// The library's own way onto the home page: an entry in the menu of anything
/// that can be a tile. With a mouse it can be dragged there as well; a finger
/// has only this.
///
/// [name] is what a section made for it is called unless another is typed.
MenuAction addToHomeAction(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  required List<HomeRef> items,
}) =>
    MenuAction(
      label: tr('Add to Home'),
      icon: Icons.add_home_outlined,
      onSelected: () => addToHome(context, ref, name: name, items: items),
    );

/// Asks where, and puts [items] there.
Future<void> addToHome(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  required List<HomeRef> items,
}) async {
  if (items.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final repository = ref.read(homeRepositoryProvider);
  final place = await chooseHomePlace(
    context,
    ref,
    title: tr('Add to Home'),
    name: name,
  );
  if (place == null) return;
  for (final item in items) {
    await repository.addItem(
      sectionId: place.sectionId,
      parentId: place.parentId,
      kind: item.kind,
      refId: item.refId,
    );
  }
  messenger?.showSnackBar(
    SnackBar(content: Text(tr('Added to "{0}"', [place.title]))),
  );
}

/// Gives a collection or a search another name.
///
/// A collection has to be called something, so an empty answer changes nothing.
/// A search does not: without a name it goes back to showing its rule, which
/// the empty field says.
Future<void> renameHomeItem(
  BuildContext context,
  WidgetRef ref,
  HomeItemView item,
) async {
  final repository = ref.read(homeRepositoryProvider);
  final typed = await askForText(
    context,
    title: item.isSearch ? tr('Rename the search') : tr('Rename the collection'),
    label: tr('Name'),
    hint: item.querySentence,
    initial: item.isSearch ? item.label ?? '' : item.title,
    confirm: tr('Rename'),
  );
  if (typed == null) return;
  final name = typed.trim();
  if (name.isEmpty && !item.isSearch) return;
  await repository.renameItem(item.id, name.isEmpty ? null : name);
}
