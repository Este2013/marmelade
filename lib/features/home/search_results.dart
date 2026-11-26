import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../widgets/selection.dart';
import '../../widgets/time_text.dart' show pluralize;
import 'home_actions.dart';
import 'home_tile.dart';
import 'item_menu.dart';

/// The tiles a search is shown as.
///
/// What it found, as it came -- or, when the search gathers its answers, one tile
/// per heading. A heading is a tile that opens, the way a collection does, into
/// what is under it: the album's cover and name for songs gathered by album, a
/// mosaic of the covers for the rest. That is a made-up collection rather than
/// a new kind of tile, which is exactly why it can be opened, played and
/// right-clicked like one without any of that being written twice.
///
/// Its number is negative, so it reads as what it is -- something nobody placed,
/// with no row to rearrange or remove -- and a panel opened from it knows to
/// show it as it is rather than looking it up on the page.
///
/// The provider has already gathered the answers, so each heading's items are
/// adjacent and one pass that starts a new run whenever the heading changes
/// finds exactly one run per heading.
List<HomeItemView> searchTiles(
  HomeItemView search,
  List<HomeItemView> results,
) {
  if (!results.any((found) => found.group != null)) return results;

  final runs = <({String label, List<HomeItemView> items})>[];
  for (final found in results) {
    final label = found.group ?? '';
    if (runs.isNotEmpty && runs.last.label == label) {
      runs.last.items.add(found);
    } else {
      runs.add((label: label, items: [found]));
    }
  }

  // Only an album has a cover of its own to stand for the songs found on it; a
  // run of songs by one artist, or from one year, has no picture that is
  // honestly *its* picture, so it gets the few that are in it.
  final byAlbum = search.queryGroup == HomeQueryGroup.album;
  return [
    for (var i = 0; i < runs.length; i++)
      HomeItemView(
        id: -(i + 1),
        kind: HomeItemKind.collection,
        sectionId: search.sectionId,
        title: runs[i].label,
        subtitle: pluralize(
          runs[i].items.length,
          runs[i].items.first.kind == HomeItemKind.album ? 'album' : 'song',
        ),
        children: runs[i].items,
        imagePath: byAlbum
            ? runs[i].items
                .map((found) => found.imagePath)
                .whereType<String>()
                .firstOrNull
            : null,
        artworkMode:
            byAlbum ? HomeArtworkMode.single : HomeArtworkMode.quadrant,
      ),
  ];
}

/// What a search found, as the grid it is shown in.
///
/// Shared by the block a search gets inside a collection and by the panel a
/// search tile opens, because they show the same answer and it should look the
/// same in both.
///
/// Not draggable: these are not rows anybody placed, they are what the rule
/// currently says, and moving one would be undone the next time it ran. They
/// can still be played and edited, which are about the thing itself rather than
/// about where it sits.
class SearchResults extends ConsumerWidget {
  const SearchResults({
    super.key,
    required this.search,
    required this.results,
    required this.actions,
  });

  final HomeItemView search;
  final List<HomeItemView> results;
  final HomeActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = searchTiles(search, results);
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
      itemCount: tiles.length,
      itemBuilder: (context, index) {
        final tile = tiles[index];
        return Builder(
          builder: (tileContext) => HomeTile(
            item: tile,
            onOpen: () => actions.open(tileContext, tile),
            onPlay: () => actions.play(tile),
            onMenu: (at) => showItemMenu(
              context,
              at,
              homeItemMenu(context, ref, actions, tile),
            ),
          ),
        );
      },
    );
  }
}
