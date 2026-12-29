import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../widgets/time_text.dart' show pluralize;
import 'collection_picture.dart';
import 'detail_overlay.dart';
import 'edit_search.dart';
import 'editable_picture.dart';
import 'home_actions.dart';
import 'home_overlay.dart';
import 'search_results.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// Expands a search that is a tile into a panel of what it finds.
///
/// Grows out of the tile that was clicked, the way a collection does: to the
/// person clicking it a search tile is the same kind of thing -- a tile that
/// opens into more tiles -- and the only difference is where the tiles in it
/// come from. Anything inside that opens a page opens on top of this panel
/// rather than behind it, and a group a search made opens another panel on top
/// of that; closing them walks back out the way they came in.
Future<void> showHomeSearch(
  BuildContext from,
  HomeItemView search,
  HomeActions actions,
) {
  return showHomeOverlay<void>(
    from,
    label: tr('Close {0}', [search.displayTitle]),
    builder: (context) => _SearchPanel(search: search, actions: actions),
  );
}

/// The expanded results of one search.
class _SearchPanel extends ConsumerStatefulWidget {
  const _SearchPanel({required this.search, required this.actions});

  final HomeItemView search;
  final HomeActions actions;

  @override
  ConsumerState<_SearchPanel> createState() => _SearchPanelState();
}

class _SearchPanelState extends ConsumerState<_SearchPanel> {
  /// The grid is held back until the zoom has finished, for the reason the
  /// collection panel holds its own back: a scale transition rewrites the
  /// semantics geometry of everything inside it on every frame, and a grid of
  /// tiles with play buttons inside one is the shape that floods the Windows
  /// accessibility bridge.
  var _settled = false;

  /// What the search finds, or null while it has not been asked yet.
  List<HomeItemView>? _results;

  /// What [_results] were found *for*, so rewriting the rule -- or putting
  /// something beside a search that leaves out duplicates -- runs it again
  /// rather than showing what the old one found.
  String? _resolvedFor;

  var _running = false;

  /// Set when the page changed while a resolve was already running, so the
  /// loop takes another pass instead of dropping that change.
  var _again = false;

  final _scroll = ScrollController();

  HomeActions get _actions => overlayActions(context, widget.actions);

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 330), () {
      if (mounted) setState(() => _settled = true);
    });

    // fireImmediately, because the page almost certainly has its data by the
    // time this opens: waiting for a *change* would mean a search nobody
    // edits never ran at all.
    ref.listenManual(
      homeProvider,
      (_, _) => _sync(),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The search as it is now, rather than as it was when the panel opened.
  ///
  /// The panel is a dialog route: nothing rebuilds it when the page behind
  /// changes, so a rule rewritten from in here would otherwise be saved and
  /// never shown. Computed rows are never found -- see
  /// [HomePageLookup.itemById] -- so a search handed in from somewhere that is
  /// not the page simply keeps what it was handed.
  HomeItemView _current(List<HomeSectionView>? page) =>
      page?.itemById(widget.search.id) ?? widget.search;

  /// Runs the search when its results are missing or were found for an older
  /// version of it.
  ///
  /// Loops rather than returning early when one is already running: two edits
  /// in quick succession would otherwise see the second arrive mid-resolve and
  /// be dropped, leaving results that are right for a rule nobody has any more.
  Future<void> _sync() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    do {
      _again = false;
      // Re-read every pass: the whole point of looping is that it changed.
      final page = ref.read(homeProvider).value;
      final search = _current(page);
      final key = search.keyAmong(page?.siblingsOf(search.id) ?? const []);
      if (_resolvedFor != key) {
        final found = await ref.read(homeQueryItemsProvider)(search);
        if (!mounted) break;
        _results = found;
        _resolvedFor = key;
      }
    } while (_again && mounted);
    _running = false;
    if (mounted) setState(() {});
  }

  /// "12 songs", for the second line of the header: how many of whatever the
  /// search is looking for it found.
  static String _countLabel(HomeItemView search, int count) =>
      switch (search.queryType) {
        HomeQueryType.track => pluralize(count, 'song'),
        HomeQueryType.album => pluralize(count, 'album'),
        HomeQueryType.artist => pluralize(count, 'artist'),
        HomeQueryType.playlist => pluralize(count, 'playlist'),
        HomeQueryType.any => pluralize(count, 'result'),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final search = _current(ref.watch(homeProvider).value);
    final results = _results;

    return HomeOverlayCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(
            search: search,
            // What it found, once it has been asked. Said after the rule when
            // the search has a name of its own, since then the rule is not the
            // line above it and would otherwise be nowhere on show.
            subtitle: [
              if (search.displaySubtitle != null) search.displaySubtitle!,
              if (results != null) _countLabel(search, results.length),
            ].join(' · '),
            onEdit: () => editHomeSearch(context, ref, search),
            onPlay: () => _actions.play(search),
            onPickPicture: () => pickCollectionPicture(context, ref, search),
          ),
          const Divider(height: 1),
          Flexible(child: _body(theme, search, results)),
        ],
      ),
    );
  }

  /// What is under the header: the answers, or a word about why there are none
  /// yet -- always in the same scrolling box, so the panel is the same size
  /// whether it is still asking, found nothing or found a hundred things and
  /// does not jump when the answer arrives part-way through its zoom.
  Widget _body(ThemeData theme, HomeItemView search, List<HomeItemView>? results) {
    return AnimatedOpacity(
      opacity: _settled ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      alwaysIncludeSemantics: true,
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(20),
        children: [
          if (results == null)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (results.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                tr('Nothing matches it right now.'),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            )
          else
            SearchResults(search: search, results: results, actions: _actions),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.search,
    required this.subtitle,
    required this.onEdit,
    required this.onPlay,
    required this.onPickPicture,
  });

  final HomeItemView search;
  final String subtitle;
  final VoidCallback onEdit;
  final VoidCallback onPlay;
  final VoidCallback onPickPicture;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      child: Row(
        children: [
          EditablePicture(item: search, onPressed: onPickPicture),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  // Its own name, or -- for a search nobody named -- the rule,
                  // which is the only honest thing to call it.
                  search.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          // Icons alone on a phone, which leaves the name room to be read.
          if (isCompact(context)) ...[
            IconButton(
              tooltip: tr('Edit the search'),
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton.filled(
              tooltip: tr('Play all'),
              onPressed: onPlay,
              icon: const Icon(Icons.play_arrow),
            ),
          ] else ...[
            OutlinedButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
              label: Text(tr('Edit the search')),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: onPlay,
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
