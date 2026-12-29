import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/database.dart' show SearchEntity;
import '../../data/db/enums.dart';
import '../../domain/models/library_views.dart';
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

/// Asks what to put on the home page.
///
/// One dialog for all seven kinds rather than seven entry points, because the
/// question somebody actually has is "I want this thing here", and which of
/// the seven it happens to be is an answer, not a prior decision. The kind
/// chooser is right at the top and the rest of the dialog follows it.
///
/// Returns null when dismissed.
///
/// [inCollection] is whether what is added goes into a collection, which is the
/// only place a search has a choice to make about how it shows: a collection
/// lists one in place unless it is asked to be a tile, whereas at the top of a
/// section it is a tile and the choice is not offered.
Future<NewHomeItem?> addHomeItem(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  bool inCollection = false,
}) {
  return showDialog<NewHomeItem>(
    context: context,
    builder: (context) => _AddHomeItemDialog(title: title, ref: ref, inCollection: inCollection),
  );
}

class _AddHomeItemDialog extends StatefulWidget {
  const _AddHomeItemDialog({required this.title, required this.ref, required this.inCollection});

  final String title;
  final WidgetRef ref;
  final bool inCollection;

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
    final results = await widget.ref.read(searchRepositoryProvider).search(text, perKind: 24, kinds: {_entityFor(_kind)});
    if (!mounted) return;
    setState(() {
      _albums = results.albums;
      _artists = results.artists;
      _copyrights = results.copyrights;
      _playlists = results.playlists;
      _tracks = results.tracks;
      _searching = false;
    });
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

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 528,
        height: 480,
        child: Column(
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final kind in HomeItemKind.values)
                  ChoiceChip(
                    label: Text(kind.label),
                    // Seven kinds no longer fit on one line, and a chip's default
                    // 48px touch target makes each extra line cost the form below
                    // a good deal of room -- at the smallest window, enough to
                    // push a search's last field off the bottom. This is a
                    // desktop dialog, so the chip's own 32px is the target.
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                      if (_search.text.isNotEmpty) _run(_search.text);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(child: _body(theme)),
          ],
        ),
      ),
      // A search has a decision to make about the page it lands on, and that
      // decision sits at the left of the footer with the buttons at the right.
      // Every other kind is just Cancel, or Cancel and Add for a collection,
      // which is where the end-aligned default is right.
      actionsAlignment: _kind == HomeItemKind.query ? queryDialogActionsAlignment : null,
      actions: _kind == HomeItemKind.query
          ? queryDialogActions(
              excludeDuplicates: _excludeDuplicates,
              onExcludeDuplicatesChanged: (chosen) => setState(() => _excludeDuplicates = chosen),
              // Only where there is a choice -- see [addHomeItem].
              asTile: widget.inCollection ? _asTile : null,
              onAsTileChanged: widget.inCollection ? (chosen) => setState(() => _asTile = chosen) : null,
              onCancel: () => Navigator.of(context).pop(),
              onConfirm: _commit,
              confirmLabel: tr('Add'),
            )
          : [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
              if (!_picksFromLibrary) FilledButton(onPressed: _commit, child: Text(tr('Add'))),
            ],
    );
  }

  Widget _body(ThemeData theme) {
    switch (_kind) {
      case HomeItemKind.collection:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name', hintText: 'Late night, Soundtracks, Stuff I keep forgetting', border: OutlineInputBorder()),
              onSubmitted: (_) => _commit(),
            ),
            const SizedBox(height: 12),
            Text(
              'A collection is an empty tile you drop other things into. Open '
              'it after adding it and use "Add items" inside -- a search '
              'can go in there too, alongside hand-picked things.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        );

      case HomeItemKind.query:
        // A form taller than the room it has -- the smallest window, a larger
        // system font, one more line of kinds above it -- scrolls rather than
        // being cut off at the bottom with its last field out of reach.
        return SingleChildScrollView(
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
              autofocus: true,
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
          _search.text.trim().isEmpty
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
          dense: true,
          leading: Artwork(storedPath: row.image, size: 36, borderRadius: _kind.isRound ? 999 : 6, fallbackSeed: row.title),
          title: Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: row.subtitle == null ? null : Text(row.subtitle!),
          onTap: () => Navigator.of(context).pop(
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
        Navigator.of(context).pop(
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
        Navigator.of(context).pop(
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
