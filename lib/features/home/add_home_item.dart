import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/read_once.dart';
import '../../data/db/database.dart' show SearchEntity;
import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../domain/models/library_views.dart';
import '../../app/screen_size.dart';
import '../../widgets/mouse_scrolls_sideways.dart';
import '../../widgets/artwork.dart';
import '../../widgets/time_text.dart' show pluralize;
import 'query_fields.dart';
import '../../l10n/tr.dart';

/// What the dialog decided to add.
typedef NewHomeItem = ({
  HomeItemKind kind,
  int? refId,
  String? label,
  String? query,
  HomeQueryType queryType,
  HomeQuerySort querySort,
  bool queryInverted,
  HomeQueryGroup queryGroup,
  bool queryExcludeDuplicates,
  bool queryAsTile,
});

/// Puts things in a section, or in the collection [parentId] in it, one after
/// another until the person is done.
///
/// One dialog for all seven kinds rather than seven entry points, because the
/// question somebody actually has is "I want this thing here", and which of
/// the seven it happens to be is an answer, not a prior decision. The kind
/// chooser is right at the top and the rest of the dialog follows it.
///
/// It comes back after each thing added: somebody opening this has a handful
/// of things in mind, and making them reopen it for each is the difference
/// between arranging a home page and giving up on it. On a phone it fills the
/// screen and stays: a tap puts something on the page and another takes it off
/// again, and there is a list to tap in before a word has been typed.
///
/// [parentId] is also what gives a search a choice to make about how it shows:
/// a collection lists one in place unless it is asked to be a tile, whereas at
/// the top of a section it is a tile and the choice is not offered.
Future<void> addHomeItems(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required int sectionId,
  int? parentId,
}) async {
  final repository = ref.read(homeRepositoryProvider);
  Future<int> add(NewHomeItem chosen) => repository.addItem(
        sectionId: sectionId,
        parentId: parentId,
        kind: chosen.kind,
        refId: chosen.refId,
        label: chosen.label,
        query: chosen.query,
        queryType: chosen.queryType,
        querySort: chosen.querySort,
        queryInverted: chosen.queryInverted,
        queryGroup: chosen.queryGroup,
        queryExcludeDuplicates: chosen.queryExcludeDuplicates,
        queryAsTile: chosen.queryAsTile,
      );

  // A low window as well: the title, the kinds and the buttons of the dialog
  // leave no room there for what is being looked for.
  if (isCompact(context) || _isLow(context)) {
    final page = ref.read(homeProvider).value ?? const [];
    final there = parentId == null
        ? page.where((section) => section.id == sectionId).firstOrNull?.items
        : page.itemById(parentId)?.children;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        child: _AddHomeItemDialog(
          title: tr('Add to "{0}"', [title]),
          ref: ref,
          inCollection: parentId != null,
          onAdd: add,
          onRemove: repository.removeItem,
          there: {
            for (final item in there ?? const <HomeItemView>[])
              if (item.refId case final id?) (item.kind, id): item.id,
          },
        ),
      ),
    );
    return;
  }

  while (true) {
    if (!context.mounted) return;
    final chosen = await showDialog<NewHomeItem>(
      context: context,
      builder: (context) => _AddHomeItemDialog(
        title: tr('Add to "{0}"', [title]),
        ref: ref,
        inCollection: parentId != null,
      ),
    );
    if (chosen == null) return;
    await add(chosen);
  }
}

bool _isLow(BuildContext context) => MediaQuery.sizeOf(context).height < 500;

class _AddHomeItemDialog extends StatefulWidget {
  const _AddHomeItemDialog({
    required this.title,
    required this.ref,
    required this.inCollection,
    this.onAdd,
    this.onRemove,
    this.there = const {},
  });

  final String title;
  final WidgetRef ref;
  final bool inCollection;

  /// Adds something without closing, and answers its row. Given on a phone,
  /// where this is a page of its own; without it the dialog answers with what
  /// was chosen.
  final Future<int> Function(NewHomeItem chosen)? onAdd;
  final Future<void> Function(int itemId)? onRemove;

  /// The rows of what is in the place already, by what they point at.
  final Map<(HomeItemKind, int), int> there;

  @override
  State<_AddHomeItemDialog> createState() => _AddHomeItemDialogState();
}

class _AddHomeItemDialogState extends State<_AddHomeItemDialog> {
  final _search = TextEditingController();
  final _name = TextEditingController();
  final _query = TextEditingController();

  var _kind = HomeItemKind.album;
  var _queryType = HomeQueryType.album;
  var _querySort = HomeQuerySort.matched;
  var _queryInverted = false;
  var _queryGroup = HomeQueryGroup.none;
  var _excludeDuplicates = false;
  var _asTile = false;
  var _searching = false;

  late final _there = {...widget.there};

  /// Being added or removed right now, so a second tap waits for the first.
  final _busy = <(HomeItemKind, int)>{};

  bool get _isPage => widget.onAdd != null;

  @override
  void initState() {
    super.initState();
    if (_isPage) _run('');
  }

  List<AlbumCard> _albums = const [];
  List<ArtistCard> _artists = const [];
  List<CopyrightCard> _copyrights = const [];
  List<PlaylistCard> _playlists = const [];
  List<TrackRow> _tracks = const [];

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    _query.dispose();
    super.dispose();
  }

  /// True for the kinds that are chosen by finding something in the library.
  bool get _picksFromLibrary => _kind != HomeItemKind.collection && _kind != HomeItemKind.query;

  Future<void> _run(String text) async {
    if (!_picksFromLibrary) return;
    setState(() => _searching = true);
    if (_isPage && text.trim().isEmpty) return _listAll();
    final kind = _kind;
    final results = await widget.ref.read(searchRepositoryProvider).search(text, perKind: 24, kinds: {_entityFor(_kind)});
    // An answer to a question since asked differently.
    if (!mounted || kind != _kind || text != _search.text) return;
    setState(() {
      _albums = results.albums;
      _artists = results.artists;
      _copyrights = results.copyrights;
      _playlists = results.playlists;
      _tracks = results.tracks;
      _searching = false;
    });
  }

  /// Everything of the kind, in the order its own tab shows it.
  Future<void> _listAll() async {
    final kind = _kind;
    final ref = widget.ref;
    final albums = kind == HomeItemKind.album ? await readOnce(ref, albumsProvider) : null;
    final artists = kind == HomeItemKind.artist ? await readOnce(ref, artistsProvider) : null;
    final copyrights = kind == HomeItemKind.copyright ? await readOnce(ref, copyrightsProvider) : null;
    final playlists = kind == HomeItemKind.playlist ? await readOnce(ref, playlistsProvider) : null;
    final tracks = kind == HomeItemKind.track ? await readOnce(ref, allTracksProvider) : null;
    if (!mounted || kind != _kind || _search.text.trim().isNotEmpty) return;
    setState(() {
      // A single is a song dressed as an album there, with no album to add.
      _albums = [for (final a in albums ?? const <AlbumCard>[]) if (a.id > 0) a];
      _artists = artists ?? const [];
      _copyrights = copyrights ?? const [];
      _playlists = playlists ?? const [];
      _tracks = tracks ?? const [];
      _searching = false;
    });
  }

  /// Hands over what was chosen: to the dialog's caller, or straight to the
  /// page it goes on.
  Future<void> _choose(NewHomeItem chosen) async {
    final add = widget.onAdd;
    final navigator = Navigator.of(context);
    if (add == null) return navigator.pop(chosen);

    final refId = chosen.refId;
    if (refId == null) {
      // A new collection or search is written once and then looked at.
      navigator.pop();
      await add(chosen);
      return;
    }
    final key = (chosen.kind, refId);
    if (!_busy.add(key)) return;
    try {
      final there = _there[key];
      if (there == null) {
        _there[key] = await add(chosen);
      } else {
        await widget.onRemove!(there);
        _there.remove(key);
      }
    } finally {
      _busy.remove(key);
      if (mounted) setState(() {});
    }
  }

  static SearchEntity _entityFor(HomeItemKind kind) => switch (kind) {
    HomeItemKind.album => SearchEntity.album,
    HomeItemKind.artist => SearchEntity.artist,
    HomeItemKind.copyright => SearchEntity.copyright,
    HomeItemKind.playlist => SearchEntity.playlist,
    _ => SearchEntity.track,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final chips = [
      for (final kind in HomeItemKind.values)
        ChoiceChip(
          label: Text(kind.label),
          // Seven kinds no longer fit on one line, and a chip's default 48px
          // touch target makes each extra line cost the form below a good deal
          // of room -- at the smallest window, enough to push a search's last
          // field off the bottom. With a mouse the chip's own 32px will do; on
          // a phone they are one line to be pushed along, at full height.
          materialTapTargetSize: _isPage ? null : MaterialTapTargetSize.shrinkWrap,
          selected: _kind == kind,
          onSelected: (_) {
            setState(() {
              _kind = kind;
              _albums = const [];
              _artists = const [];
              _copyrights = const [];
              _playlists = const [];
              _tracks = const [];
            });
            if (_isPage || _search.text.isNotEmpty) _run(_search.text);
          },
        ),
    ];
    // A search has a decision to make about the page it lands on, and that
    // decision sits at the left of the footer with the buttons at the right.
    // Every other kind is just Cancel, or Cancel and Add for a collection,
    // which is where the end-aligned default is right.
    final actions = _kind == HomeItemKind.query
        ? queryDialogActions(
            excludeDuplicates: _excludeDuplicates,
            onExcludeDuplicatesChanged: (chosen) => setState(() => _excludeDuplicates = chosen),
            // Only where there is a choice -- see [addHomeItems].
            asTile: widget.inCollection ? _asTile : null,
            onAsTileChanged: widget.inCollection ? (chosen) => setState(() => _asTile = chosen) : null,
            onCancel: () => Navigator.of(context).pop(),
            onConfirm: _commit,
            confirmLabel: tr('Add'),
          )
        : [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
            if (!_picksFromLibrary) FilledButton(onPressed: _commit, child: Text(tr('Add'))),
          ];

    if (_isPage) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(tooltip: tr('Close'), onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close)),
          title: Text(widget.title),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Done')))],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MouseScrollsSideways(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(spacing: 8, children: chips),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _body(theme))),
              if (!_picksFromLibrary)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: OverflowBar(
                    alignment: _kind == HomeItemKind.query ? queryDialogActionsAlignment : MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    children: actions,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return AlertDialog(
      insetPadding: _isLow(context) ? const EdgeInsets.all(8) : null,
      title: Text(widget.title),
      content: SizedBox(
        width: 528,
        height: 480,
        child: Column(
          children: [
            // One line of them once the window has been made low: what is
            // being looked for needs the room more.
            if (_isLow(context))
              MouseScrollsSideways(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: chips),
                ),
              )
            else
              Wrap(spacing: 8, runSpacing: 8, children: chips),
            SizedBox(height: _isLow(context) ? 8 : 16),
            Expanded(child: _body(theme)),
          ],
        ),
      ),
      actionsAlignment: _kind == HomeItemKind.query ? queryDialogActionsAlignment : null,
      actions: actions,
    );
  }

  Widget _body(ThemeData theme) {
    switch (_kind) {
      case HomeItemKind.collection:
        return ListView(
          padding: const EdgeInsets.only(top: 8),
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('Name'), hintText: tr('Late night, Soundtracks, Stuff I keep forgetting'), border: const OutlineInputBorder()),
              onSubmitted: (_) => _commit(),
            ),
            const SizedBox(height: 12),
            Text(
              tr('A tile that holds others. Open it once it is there to add things to it, searches included.'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        );

      case HomeItemKind.query:
        // A form taller than the room it has -- the smallest window, a larger
        // system font, one more line of kinds above it -- scrolls rather than
        // being cut off at the bottom with its last field out of reach.
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QueryFields(
                controller: _query,
                titleController: _name,
                type: _queryType,
                sort: _querySort,
                onTypeChanged: (type) => setState(() => _queryType = type),
                onSortChanged: (sort) => setState(() => _querySort = sort),
                inverted: _queryInverted,
                onInvertedChanged: (value) =>
                    setState(() => _queryInverted = value),
                group: _queryGroup,
                onGroupChanged: (value) => setState(() => _queryGroup = value),
                onSubmitted: _commit,
              ),
            ],
          ),
        );

      default:
        return Column(
          children: [
            TextField(
              controller: _search,
              // A phone has a list to choose from already, which a keyboard
              // would cover half of.
              autofocus: !_isPage,
              onChanged: _run,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Find a {0}', [_kind.label.toLowerCase()]), border: const OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 12),
            Expanded(child: _results(theme)),
          ],
        );
    }
  }

  Widget _results(ThemeData theme) {
    final rows = switch (_kind) {
      HomeItemKind.album => [for (final a in _albums) (id: a.id, title: a.title, subtitle: a.artistName, image: a.imagePath)],
      HomeItemKind.artist => [for (final a in _artists) (id: a.id, title: a.name, subtitle: pluralizeTracks(a.trackCount), image: a.imagePath)],
      // Said the way the Copyrights grid says it, so the franchise picked here is
      // the one that was looked for there.
      HomeItemKind.copyright => [
        for (final c in _copyrights)
          (
            id: c.id,
            title: c.name,
            subtitle: [if (c.characterCount > 0) pluralize(c.characterCount, 'character'), pluralize(c.trackCount, 'track')].join(' · '),
            image: c.imagePath,
          ),
      ],
      HomeItemKind.playlist => [for (final p in _playlists) (id: p.id, title: p.name, subtitle: pluralizeTracks(p.trackCount), image: p.imagePath)],
      _ => [for (final t in _tracks) (id: t.id, title: t.title, subtitle: t.credits.isEmpty ? null : t.credits.first.name, image: t.imagePath)],
    };

    if (rows.isEmpty) {
      return Center(
        child: Text(
          _isPage && _searching
              ? tr('Searching...')
              : _isPage && _search.text.trim().isEmpty
              ? tr('There are none yet.')
              : _search.text.trim().isEmpty
              ? tr('Start typing to find one.')
              : _searching
              ? tr('Searching...')
              : tr('Nothing matches that.'),
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }

    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        return ListTile(
          dense: !_isPage,
          contentPadding: _isPage ? EdgeInsets.zero : null,
          selected: _there.containsKey((_kind, row.id)),
          trailing: !_isPage
              ? null
              : Icon(
                  _there.containsKey((_kind, row.id)) ? Icons.check_circle : Icons.add_circle_outline,
                  semanticLabel: _there.containsKey((_kind, row.id)) ? tr('Added') : tr('Add'),
                ),
          leading: Artwork(storedPath: row.image, size: _isPage ? 44 : 36, borderRadius: _kind.isRound ? 999 : 6, fallbackSeed: row.title),
          title: Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: row.subtitle == null ? null : Text(row.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () => _choose(
            (
              kind: _kind,
              refId: row.id,
              label: null,
              query: null,
              queryType: _queryType,
              querySort: _querySort,
              queryInverted: _queryInverted,
              // A tile picked from the library has no rule to group or to
              // leave duplicates out of, whatever the search tab last said.
              queryGroup: HomeQueryGroup.none,
              queryExcludeDuplicates: false,
              queryAsTile: false,
            ),
          ),
        );
      },
    );
  }

  void _commit() {
    final name = _name.text.trim();
    switch (_kind) {
      case HomeItemKind.collection:
        if (name.isEmpty) return;
        _choose(
          (
            kind: _kind,
            refId: null,
            label: name,
            query: null,
            queryType: _queryType,
            querySort: _querySort,
            queryInverted: _queryInverted,
            queryGroup: HomeQueryGroup.none,
            queryExcludeDuplicates: false,
            queryAsTile: false,
          ),
        );
      case HomeItemKind.query:
        final query = _query.text.trim();
        if (query.isEmpty) return;
        _choose(
          (
            kind: _kind,
            refId: null,
            // Left null when nothing was typed: a search with no name of
            // its own prints its rule, and storing the rule as a name would
            // freeze today's wording into a label that stops following it.
            label: name.isEmpty ? null : name,
            query: query,
            queryType: _queryType,
            querySort: _querySort,
            queryInverted: _queryInverted,
            queryGroup: _queryGroup,
            queryExcludeDuplicates: _excludeDuplicates,
            queryAsTile: widget.inCollection && _asTile,
          ),
        );
      default:
        return;
    }
  }
}

/// "12 tracks", for the picker's second line.
String pluralizeTracks(int count) => pluralize(count, 'track');
