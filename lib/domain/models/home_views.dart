/// Read models for the home page.
///
/// Shaped like the rest of `library_views.dart`: one query per screen rather
/// than one per tile, and plain immutable data so the widget layer never has
/// to know how a home page is stored.
library;

import '../../data/db/enums.dart';
import '../../l10n/tr.dart';

/// One picture in a collection's mosaic, and whether it is of a person.
typedef HomeCover = ({String path, bool round});

/// One section, with its items already resolved and ordered.
class HomeSectionView {
  const HomeSectionView({
    required this.id,
    required this.title,
    required this.layout,
    required this.source,
    required this.items,
    this.itemLimit = defaultLimit,
    this.collapsed = false,
    this.icon,
  });

  /// How many a computed section shows unless told otherwise. The same number
  /// the column defaults to, so a section made without choosing one reads back
  /// as what the dialog would have offered.
  static const defaultLimit = 20;

  /// The counts a computed section can be set to show. A short list on
  /// purpose: a computed section is a glance, and the long end is for a
  /// favourites list that really is that long.
  static const limitChoices = [10, 20, 30, 50, 100, 200];

  final int id;
  final String title;
  final HomeLayout layout;
  final HomeSectionSource source;
  final int itemLimit;

  /// Rolled up to its header. Its contents are still loaded -- collapsing is
  /// about the screen, not about what the page knows.
  final bool collapsed;

  /// Material icon code point, or null for the plain collapse chevron.
  final int? icon;

  /// Top-level items. A collection's own contents hang off [HomeItemView.children].
  final List<HomeItemView> items;

  /// How many rows a list shows before handing over to "View all".
  ///
  /// Ten, per the brief. A list longer than that stops being a glance and
  /// starts being a page, and the home page is made of glances.
  static const listPreview = 10;

  bool get isEmpty => items.isEmpty;

  /// What a list actually renders, and whether anything was held back.
  List<HomeItemView> get preview =>
      layout == HomeLayout.list && items.length > listPreview
          ? items.sublist(0, listPreview)
          : items;

  bool get hasMore =>
      layout == HomeLayout.list && items.length > listPreview;
}

/// Questions about where an item sits on a page that has already been read.
extension HomePageLookup on List<HomeSectionView> {
  /// The items that share a container with the item whose id is [itemId], that
  /// item included and in the order they are shown -- or null when it is not
  /// on the page.
  ///
  /// The container is the collection the item is in, or the section when it
  /// sits at the top level. Only real rows are looked for: a computed section
  /// numbers its items -1, -2, and so on, so those ids repeat from one
  /// section to the next and name nothing in particular.
  List<HomeItemView>? siblingsOf(int itemId) {
    if (itemId <= 0) return null;

    List<HomeItemView>? within(List<HomeItemView> items, int depth) {
      if (depth > 8) return null;
      if (items.any((item) => item.id == itemId)) return items;
      for (final item in items) {
        final found = within(item.children, depth + 1);
        if (found != null) return found;
      }
      return null;
    }

    for (final section in this) {
      final found = within(section.items, 0);
      if (found != null) return found;
    }
    return null;
  }

  /// The item with the row id [itemId], wherever it sits on the page, or null
  /// when it is not on it.
  ///
  /// How a panel finds the item it was opened for *as it is now*: a dialog
  /// route is not rebuilt when the page behind it changes, so what it was
  /// handed goes stale the moment somebody edits it from inside. Computed rows
  /// are never found, for the reason [siblingsOf] gives.
  HomeItemView? itemById(int itemId) {
    if (itemId <= 0) return null;

    HomeItemView? within(List<HomeItemView> items, int depth) {
      if (depth > 8) return null;
      for (final item in items) {
        if (item.id == itemId) return item;
        final found = within(item.children, depth + 1);
        if (found != null) return found;
      }
      return null;
    }

    for (final section in this) {
      final found = within(section.items, 0);
      if (found != null) return found;
    }
    return null;
  }
}

/// What an "Exclude duplicates" search measures itself against: the identities
/// of everything placed by hand beside it, and the searches whose answers also
/// count.
typedef SearchNeighbours = ({Set<String> placed, List<HomeItemView> searches});

/// Works out what sits beside [search] among [siblings] -- the items that share
/// its container, itself included.
///
/// Placed by hand counts wherever it sits: above the search or below it, and
/// however deep inside a collection beside it, because a hand-picked album is
/// on the page whichever side of the rule it was put.
///
/// A search counts only when it is *above*, and that includes one inside a
/// collection above: a collection is its contents, searches among them. Counting
/// the ones below would have two rules each leaving out the other's answers and
/// finding nothing at all, and a collection below is no different from a search
/// below -- so what it holds by hand counts, and what it holds by rule does not.
///
/// Bounded like every other walk of this tree.
SearchNeighbours neighboursOf(
  HomeItemView search,
  List<HomeItemView> siblings,
) {
  final placed = <String>{};
  final searches = <HomeItemView>[];

  void visit(HomeItemView item, {required bool above, required int depth}) {
    if (depth > 8) return;
    if (item.isCollection) {
      for (final child in item.children) {
        visit(child, above: above, depth: depth + 1);
      }
    } else if (item.kind == HomeItemKind.query) {
      if (above) searches.add(item);
    } else if (item.refId != null) {
      placed.add(item.identity);
    }
  }

  var above = true;
  for (final sibling in siblings) {
    if (sibling.id == search.id) {
      above = false;
      continue;
    }
    visit(sibling, above: above, depth: 0);
  }
  return (placed: placed, searches: searches);
}

/// One tile or row.
class HomeItemView {
  const HomeItemView({
    required this.id,
    required this.kind,
    required this.title,
    this.label,
    this.sectionId = 0,
    this.refId,
    this.subtitle,
    this.query,
    this.queryType = HomeQueryType.album,
    this.querySort = HomeQuerySort.matched,
    this.queryInverted = false,
    this.queryGroup = HomeQueryGroup.none,
    this.queryExcludeDuplicates = false,
    this.queryAsTile = false,
    this.group,
    this.imagePath,
    this.children = const [],
    this.artworkCount = 4,
    this.artworkMode = HomeArtworkMode.quadrant,
    this.collapsed = false,
    this.quadrantPaths = const [],
    this.trackCount = 0,
  });

  /// Row id in `home_items`, which is what reordering and removal act on.
  /// Negative for an item the user never placed -- see [HomeItemView.computed].
  final int id;

  final HomeItemKind kind;

  /// The section this belongs to, carried on the item rather than looked up.
  ///
  /// A move is written against a section, and a nested item is handed to the
  /// overlay that expands it with no section in sight by then -- threading it
  /// down three levels of recursion is how it ends up null somewhere.
  final int sectionId;

  /// What the tile says: the user's own label when they set one, otherwise
  /// the name of whatever it points at.
  final String title;

  /// The user's own name for this item, or null when they never gave one.
  ///
  /// Kept apart from [title] so a search can tell "called nothing" from
  /// "called something": the first prints its rule, the second prints the
  /// name, and folding them together loses the difference.
  final String? label;

  /// A second line -- an album's artist, a collection's size. Null for none.
  final String? subtitle;

  /// The album, artist, playlist or track this points at.
  final int? refId;

  /// The smart query, for [HomeItemKind.query].
  final String? query;

  /// What that query is looking for. Meaningless on every other kind.
  final HomeQueryType queryType;

  /// How it orders what it found. Meaningless on every other kind.
  final HomeQuerySort querySort;

  /// Whether [querySort] runs backwards.
  final bool queryInverted;

  /// What the search gathers its answers under. Meaningless on every other
  /// kind, and on a type that has nothing to gather by -- see
  /// [HomeQueryGroup.forType].
  final HomeQueryGroup queryGroup;

  /// Whether the search leaves out what already sits beside it: placed there
  /// by hand, or found by a search above it. Meaningless on every other kind.
  final bool queryExcludeDuplicates;

  /// Whether the search is a tile that opens into what it finds, rather than a
  /// block listing it in place. Meaningless on every other kind -- and at the
  /// top of a section, where a search is always a tile; see [isSearchBlock].
  final bool queryAsTile;

  /// The heading a *result* sits under, when its search groups its answers.
  ///
  /// Carried on the result rather than computed where it is drawn, because
  /// the order the results are played in is the order they are gathered in --
  /// grouping is a fact about the list, not about how a panel lays it out.
  /// Null on everything a person placed, and on a search that does not group.
  final String? group;

  /// A copy of this under the heading [heading].
  HomeItemView withGroup(String heading) => HomeItemView(
        id: id,
        kind: kind,
        title: title,
        label: label,
        sectionId: sectionId,
        refId: refId,
        subtitle: subtitle,
        query: query,
        queryType: queryType,
        querySort: querySort,
        queryInverted: queryInverted,
        queryGroup: queryGroup,
        queryExcludeDuplicates: queryExcludeDuplicates,
        queryAsTile: queryAsTile,
        group: heading,
        imagePath: imagePath,
        children: children,
        artworkCount: artworkCount,
        artworkMode: artworkMode,
        collapsed: collapsed,
        quadrantPaths: quadrantPaths,
        trackCount: trackCount,
      );

  /// The sentence a search tile says it is: "Albums where tag:hardcore".
  ///
  /// Built here rather than in the widget so the tile, the chip inside a
  /// collection and the add dialog all read the same way -- three places
  /// phrasing the same rule differently is three chances to phrase one of
  /// them wrong.
  String? get querySentence {
    if (query == null || query!.trim().isEmpty) return null;
    var sentence = tr('{0} where {1}', [queryType.label, query!.trim()]);
    // The sort is only worth saying when it is not the default: "as found" is
    // what the rule already decided, so printing it adds a clause that tells
    // the reader nothing. Reversed, though, it is worth saying either way --
    // including on "as found", where the clause is the only sign that the
    // list is deliberately back to front rather than simply odd.
    final inverted = queryInverted && querySort.canInvert;
    if (querySort == HomeQuerySort.matched) {
      if (inverted) sentence = tr('{0}, last match first', [sentence]);
    } else {
      final order = querySort.label.toLowerCase();
      sentence = inverted
          ? tr('{0}, by {1}, reversed', [sentence, order])
          : tr('{0}, by {1}', [sentence, order]);
    }
    // Only said when it is on *and* the type can obey it: a grouping the
    // answer cannot be gathered by is ignored, and a sentence claiming it
    // was applied would be describing something that is not happening.
    final grouped = HomeQueryGroup.forType(queryType).contains(queryGroup) &&
        queryGroup != HomeQueryGroup.none;
    if (grouped) sentence = tr('{0}, grouped {1}', [sentence, queryGroup.phrase]);
    if (queryExcludeDuplicates) sentence = tr('{0}, without duplicates', [sentence]);
    return sentence;
  }

  /// What a tile prints as its name.
  ///
  /// A search with no title of its own is named by its rule, which is the
  /// only honest thing to call it -- and the moment somebody gives it one,
  /// that wins.
  String get displayTitle =>
      kind == HomeItemKind.query ? label ?? querySentence ?? title : title;

  /// The second line a tile actually prints.
  ///
  /// A search has no stored subtitle -- the sentence *is* its subtitle, and
  /// it depends on the type, so it is assembled here rather than written into
  /// the database where a later type change would leave it stale.
  /// Null for a titled search: its rule is already the line above, and
  /// printing it twice says nothing the second time.
  String? get displaySubtitle =>
      subtitle ?? (kind == HomeItemKind.query && label != null
          ? querySentence
          : null);

  /// A single cover, when this item has or inherits exactly one.
  ///
  /// Null on a collection that composes a mosaic instead; the covers for that come
  /// from [children], so a collection never needs artwork of its own to look like
  /// something.
  final String? imagePath;

  /// Contents of a collection, already ordered. Empty for every other kind.
  final List<HomeItemView> children;

  /// How many covers a collection composes when it has none of its own.
  final int artworkCount;

  /// Whether the tile quarters four pictures or shows one whole.
  final HomeArtworkMode artworkMode;

  /// Rolled up to its header, for a search heading a block in a collection.
  final bool collapsed;

  /// Pictures pinned to particular quarters, already resolved to paths.
  ///
  /// Four entries once populated, with null meaning "whatever would have
  /// gone there" -- an override is per slot, so pinning the third says
  /// nothing about the other three.
  final List<String?> quadrantPaths;

  /// How many tracks playing this item would queue, where that is known
  /// without resolving it. Zero means "not counted", not "nothing to play".
  final int trackCount;

  bool get isCollection => kind == HomeItemKind.collection;

  bool get isSearch => kind == HomeItemKind.query;

  /// A search that lists what it finds where it stands -- the block a
  /// collection's panel gives it -- as opposed to one that is a tile.
  bool get isSearchBlock => isSearch && !queryAsTile;

  /// Everything about the search itself that changes what it finds or how it
  /// shows it, as one string -- so a result can be remembered against the rule
  /// it was found for, and found again when the rule is rewritten.
  ///
  /// Every part of it, so changing the type, the order or the grouping re-runs
  /// the search too: the query text alone would call "albums where X" and
  /// "artists where X, by name" the same question.
  String get ruleKey =>
      '${queryType.name}/${querySort.name}/$queryInverted'
      '/${queryGroup.name}/$queryExcludeDuplicates:${query ?? ''}';

  /// [ruleKey], and -- when the search leaves out duplicates -- whatever sits
  /// beside it in [siblings], because that is part of the question. Putting an
  /// album in the collection by hand, or rewriting a search above, changes what
  /// this one should show without touching a word of its own rule.
  ///
  /// The searches that count are keyed by their rules rather than their
  /// results: what they find is a function of those, and keying on the results
  /// would mean resolving them here to find out whether to resolve them.
  String keyAmong(List<HomeItemView> siblings) {
    if (!queryExcludeDuplicates) return ruleKey;
    final beside = neighboursOf(this, siblings);
    return '$ruleKey|${beside.placed.join(',')}'
        '|${[for (final one in beside.searches) one.ruleKey].join(';')}';
  }

  /// What this item *is*, for telling two appearances of it apart from two
  /// different things: the kind and the row it points at.
  ///
  /// Two tiles are the same item when they point at the same album, however
  /// each came to be on the page -- placed by hand, or found by a search. An
  /// album and a song of that album are different items: neither stands in for
  /// the other, which is the line "duplicate" is drawn along.
  String get identity => '${kind.name}:$refId';

  /// The identities of everything placed by hand at or beneath this item.
  ///
  /// A collection is its contents, so it contributes what is inside it rather
  /// than itself. A search contributes nothing here: what it finds is not
  /// something anybody placed, and the results of the searches above another
  /// one are gathered separately, by whoever runs them.
  ///
  /// Bounded like every other walk of this tree: nothing in the editing
  /// surface can make a collection contain itself, and the bound is what keeps
  /// that from being a promise the page has to rely on.
  Set<String> handPickedIdentities({int depth = 0}) {
    if (depth > 8) return const {};
    if (isCollection) {
      return {
        for (final child in children)
          ...child.handPickedIdentities(depth: depth + 1),
      };
    }
    if (kind == HomeItemKind.query || refId == null) return const {};
    return {identity};
  }

  /// True for an item generated by a computed section, which exists only for
  /// as long as it is on screen and cannot be edited or reordered.
  bool get isComputed => id < 0;

  /// The covers a collection tile composes, in order, capped at what it
  /// shows.
  ///
  /// One for each item, in the order they sit: an album, artist, song or
  /// playlist lends its picture, and a collection or a search tile inside lends
  /// the one its own tile shows -- see [_lends]. An item is a cell. Pouring a
  /// nested collection's whole contents in instead let the first of several
  /// take every cell, and then whatever was chosen for the others, however it
  /// was changed, never showed.
  ///
  /// Each carries its own shape rather than only a path: a mosaic holding an
  /// artist has to draw that one cell round, because round means a person
  /// everywhere else in the app and a square portrait in a quartered tile
  /// would be the one place it did not.
  ///
  /// Reaches down through nested collections, since each one is asked what it
  /// shows, and that is itself composed from what it holds. Four deep is far
  /// past any arrangement anyone will build, and the bound is what keeps a
  /// collection that somehow contains itself from hanging the page.
  List<HomeCover> covers({int depth = 0}) {
    final found = <HomeCover>[];
    if (imagePath != null) {
      found.add((path: imagePath!, round: kind.isRound));
    }
    if (depth > 4) return found;
    for (final child in children) {
      if (found.length >= artworkCount) break;
      final lent = child._lends(depth + 1);
      if (lent != null && !found.any((one) => one.path == lent.path)) {
        found.add(lent);
      }
    }
    return found;
  }

  /// The one picture this item lends to a collection that composes its tile from
  /// what it holds, or null when it has none to lend.
  ///
  /// For a collection or a search tile it is the picture its own tile shows, so
  /// that choosing one for it is choosing what the collection around it shows:
  ///
  ///  * the picture chosen for the whole tile, in Picture mode;
  ///  * otherwise, one pinned to any of its quarters -- the first of them, wherever
  ///    it sits, since somebody chose it and what it found for itself they did not;
  ///  * otherwise the first it shows, which is whatever is first inside it.
  HomeCover? _lends(int depth) {
    if (!isCollection && !isSearch) {
      final path = imagePath;
      return path == null ? null : (path: path, round: kind.isRound);
    }
    if (artworkMode == HomeArtworkMode.quadrant) {
      for (final pinned in quadrantPaths) {
        if (pinned != null) {
          return (path: pinned, round: _roundFor(pinned, depth));
        }
      }
    }
    return paintedCovers(depth: depth).firstOrNull;
  }

  /// What a collection's tile actually paints, honouring its mode.
  ///
  /// One place, so the tile, the picker's preview and the panel header can
  /// never disagree about what a collection currently looks like -- three
  /// renderings of the same rule is three chances to get one wrong.
  ///
  /// In [HomeArtworkMode.single] this is exactly one cover: the chosen
  /// picture, or the first one it would otherwise have composed. That is the
  /// bug it fixes -- a picture chosen by hand used to become the first
  /// quarter, which is not what choosing a picture means.
  List<HomeCover> paintedCovers({int depth = 0}) {
    // A search that is a tile has a picture to decide, like a collection: it
    // has no cover of its own to inherit, and what it finds changes under it.
    if (!isCollection && !isSearch) return covers(depth: depth);

    if (artworkMode == HomeArtworkMode.single) {
      if (imagePath != null) {
        return [(path: imagePath!, round: false)];
      }
      final auto = covers(depth: depth);
      return auto.isEmpty ? const [] : [auto.first];
    }

    // Quarters: a pinned picture wins its slot, and the rest are filled from
    // the contents in order, skipping anything already pinned so the same
    // cover does not appear twice.
    final auto = covers(depth: depth)
        .where((c) => !quadrantPaths.contains(c.path))
        .toList();
    final out = <HomeCover>[];
    var next = 0;
    for (var slot = 0; slot < artworkCount; slot++) {
      final pinned = slot < quadrantPaths.length ? quadrantPaths[slot] : null;
      if (pinned != null) {
        out.add((path: pinned, round: _roundFor(pinned, depth)));
      } else if (next < auto.length) {
        out.add(auto[next++]);
      }
    }
    return out;
  }

  /// Whether a pinned path belongs to a person, so the quarter stays round.
  bool _roundFor(String path, int depth) {
    for (final cover in covers(depth: depth)) {
      if (cover.path == path) return cover.round;
    }
    return false;
  }
}
