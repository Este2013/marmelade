import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/selection.dart';
import 'arrange_home.dart';
import 'collection_picture.dart';
import 'edit_search.dart';
import 'home_actions.dart';
import 'home_places.dart';
import '../../l10n/tr.dart';

/// The right-click menu on one tile or row, wherever it is shown.
///
/// Shared by the page's grid and list, by the tiles inside a collection's
/// panel and by what a search found there. They stand for exactly the same
/// things, and a menu that differed between them would be a difference with no
/// meaning behind it -- which is what two near-identical copies of it had
/// started to become.
///
/// What is on offer depends on what the tile is:
///
///  * **Play** -- always.
///  * **Edit** -- everything except a collection, which is arranged from its
///    own panel rather than edited. See [HomeActions.canEdit].
///  * **Rename** -- a collection or a search, the two that carry a name of
///    their own. Everything else is called what the library calls it.
///  * **Change picture** -- a collection or a search has one to decide, since
///    neither has a cover of its own to inherit; everything else shows whatever
///    the library already has for it, and overriding that here would be editing
///    the album from the wrong place. Not a group a search made up, which has
///    no row to keep a picture in.
///  * **Show as a section / a tile** -- a search in a collection, to turn it
///    between listing what it finds where it stands and opening into it.
///    [inCollection] says whether that is a choice: at the top of a section a
///    search is always a tile, there being nowhere there to list one.
///  * **Turn into a search tile** -- a collection holding nothing but one
///    search, which the search's own tile now does without the wrapping.
///  * **Move to** -- something a person put there, to another section or into a
///    collection picked by name.
///  * **Arrange what is inside** -- a collection, by touch, where dragging among
///    its tiles is the harder way.
///  * **Remove from home** -- only something a person put there. A tile in a
///    computed section, or one a search found, is not a row anybody placed and
///    has nothing to remove; it goes when its section or its rule does.
List<MenuAction> homeItemMenu(
  BuildContext context,
  WidgetRef ref,
  HomeActions actions,
  HomeItemView item, {
  bool inCollection = false,
}) =>
    [
      MenuAction(
        label: tr('Play'),
        icon: Icons.play_arrow,
        onSelected: () => actions.play(item),
      ),
      if (actions.canEdit(item))
        MenuAction(
          label: _editLabel(item.kind),
          icon: Icons.edit_outlined,
          // A search is edited in the dialog it was written in; everything
          // else goes to whichever editor the shell handed down.
          onSelected: () => item.kind == HomeItemKind.query
              ? editHomeSearch(context, ref, item)
              : actions.edit(item),
        ),
      if ((item.isCollection || item.isSearch) && !item.isComputed) ...[
        const MenuAction.separator(),
        MenuAction(
          label: tr('Rename'),
          icon: Icons.drive_file_rename_outline,
          onSelected: () => renameHomeItem(context, ref, item),
        ),
        MenuAction(
          label: tr('Change picture'),
          icon: Icons.image_outlined,
          onSelected: () => pickCollectionPicture(context, ref, item),
        ),
        if (item.isSearch && inCollection)
          MenuAction(
            label: item.queryAsTile ? tr('Show as a section') : tr('Show as a tile'),
            icon: item.queryAsTile
                ? Icons.view_agenda_outlined
                : Icons.grid_view_outlined,
            onSelected: () => ref
                .read(homeRepositoryProvider)
                .setQueryAsTile(item.id, !item.queryAsTile),
          ),
        // A collection made only to give one search somewhere to open into: the
        // search is a tile that opens into what it finds, so the collection
        // around it has nothing left to do. Offered only for exactly that.
        if (item.isCollection &&
            item.children.length == 1 &&
            item.children.single.isSearch)
          MenuAction(
            label: tr('Turn into a search tile'),
            icon: Icons.manage_search,
            onSelected: () =>
                ref.read(homeRepositoryProvider).unwrapSearch(item.id),
          ),
      ],
      if (!item.isComputed) ...[
        const MenuAction.separator(),
        if (item.isCollection && isTouch)
          MenuAction(
            label: tr('Arrange what is inside'),
            icon: Icons.swap_vert,
            onSelected: () => showArrangeHome(context, collectionId: item.id),
          ),
        MenuAction(
          label: tr('Move to...'),
          icon: Icons.drive_file_move_outlined,
          onSelected: () => moveHomeItemTo(context, ref, item),
        ),
        MenuAction(
          label: tr('Remove from home'),
          icon: Icons.close,
          isDestructive: true,
          onSelected: () =>
              ref.read(homeRepositoryProvider).removeItem(item.id),
        ),
      ],
    ];

/// What the menu entry says, matching the wording the rest of the app uses:
/// "Edit track" in every list of songs, "Edit the search" on a search's own
/// block.
String _editLabel(HomeItemKind kind) => switch (kind) {
      HomeItemKind.album => tr('Edit album'),
      HomeItemKind.artist => tr('Edit artist'),
      HomeItemKind.copyright => tr('Edit copyright'),
      HomeItemKind.track => tr('Edit track'),
      HomeItemKind.playlist => tr('Edit playlist'),
      HomeItemKind.query => tr('Edit the search'),
      HomeItemKind.collection => tr('Edit'),
    };
