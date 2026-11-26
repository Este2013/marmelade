import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/database.dart' show SearchEntity;
import '../../data/repositories/empty_albums_repository.dart';
import '../../widgets/artwork.dart';
import '../../widgets/time_text.dart' show pluralize;
import 'handle_warnings_section.dart' show describeCarried;

/// Asks which album an empty one should be folded into, and does it.
///
/// Returns the title of the album it was folded into, or null if nobody went
/// through with it. The folding happens in here, on the button, rather than
/// being handed back to do afterwards: if it fails, the person is still looking
/// at the choice they made and can pick another, instead of finding out from a
/// message that arrives after the dialog has gone.
Future<String?> showCombineAlbumDialog(
  BuildContext context,
  WidgetRef ref,
  EmptyAlbum album,
) {
  return showDialog<String>(
    context: context,
    builder: (context) => _CombineAlbumDialog(album: album),
  );
}

/// One album that could be the answer, from the suggestions or from a search.
typedef _Option = ({
  int id,
  String title,
  String? artist,
  int? year,
  int songs,
  String? image,
});

class _CombineAlbumDialog extends ConsumerStatefulWidget {
  const _CombineAlbumDialog({required this.album});

  final EmptyAlbum album;

  @override
  ConsumerState<_CombineAlbumDialog> createState() =>
      _CombineAlbumDialogState();
}

class _CombineAlbumDialogState extends ConsumerState<_CombineAlbumDialog> {
  /// A suggestion has to be at least this alike to be called the best match,
  /// rather than merely the first of a list of poor ones.
  static const _strong = 0.5;

  final _search = TextEditingController();

  /// The albums that look most like it, best first. Null until they are found.
  List<_Option>? _suggested;
  double _bestScore = 0;

  /// What a typed search found.
  List<_Option> _typed = const [];
  var _searching = false;

  /// Which search is the latest, so one that finishes late cannot replace the
  /// results of the one typed after it.
  var _sequence = 0;

  _Option? _chosen;
  var _working = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _suggest();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _suggest() async {
    final matches = await ref
        .read(emptyAlbumsRepositoryProvider)
        .suggestMerges(widget.album.id);
    if (!mounted) return;
    setState(() {
      _bestScore = matches.isEmpty ? 0 : matches.first.score;
      _suggested = [
        for (final match in matches)
          (
            id: match.id,
            title: match.title,
            artist: match.artistName,
            year: match.releaseYear,
            songs: match.trackCount,
            image: match.imagePath,
          ),
      ];
    });
  }

  Future<void> _find(String text) async {
    final mine = ++_sequence;
    final typed = text.trim();
    if (typed.isEmpty) {
      setState(() {
        _typed = const [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);

    final results = await ref
        .read(searchRepositoryProvider)
        .search(typed, perKind: 24, kinds: {SearchEntity.album});
    if (!mounted || mine != _sequence) return;
    setState(() {
      _typed = [
        // Not itself, not a single (a negative id: the card stands in for a
        // song), and only albums with something on them -- folding into
        // another empty album would leave an empty album.
        for (final found in results.albums)
          if (found.id > 0 && found.id != widget.album.id && found.trackCount > 0)
            (
              id: found.id,
              title: found.title,
              artist: found.artistName,
              year: found.releaseYear,
              songs: found.trackCount,
              image: found.imagePath,
            ),
      ];
      _searching = false;
    });
  }

  Future<void> _combine() async {
    final chosen = _chosen;
    if (chosen == null || _working) return;
    setState(() {
      _working = true;
      _failure = null;
    });
    try {
      final merged = await ref
          .read(editRepositoryProvider)
          .mergeAlbums(fromId: widget.album.id, intoId: chosen.id);
      if (!mounted) return;
      if (merged) {
        Navigator.of(context).pop(chosen.title);
        return;
      }
      setState(() {
        _working = false;
        _failure = 'That did not work: one of the two albums is not there any '
            'more.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _failure = 'That did not work: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final album = widget.album;
    final carried = describeCarried(album);

    return AlertDialog(
      title: Text(
        'Combine "${album.title}" into…',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      content: SizedBox(
        width: 540,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              carried == null
                  ? 'It has nothing of its own to move, but its title becomes '
                      'another title of the album you pick, so searching for it '
                      'still finds that album. This empty album is then removed.'
                  : 'Everything it carries -- $carried -- moves onto the album '
                      'you pick, and its title becomes another title of that '
                      'album, so searching for it still finds it. This empty '
                      'album is then removed. Nothing the album you pick '
                      'already has is replaced.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              onChanged: _find,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Find another album',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(child: _results(theme)),
            if (_failure != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _failure!,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _chosen == null || _working ? null : _combine,
          child: Text(_working ? 'Combining…' : 'Combine'),
        ),
      ],
    );
  }

  Widget _results(ThemeData theme) {
    final typing = _search.text.trim().isNotEmpty;
    final options = typing ? _typed : (_suggested ?? const <_Option>[]);
    final heading = typing
        ? (_searching
            ? 'Searching…'
            : options.isEmpty
                ? 'No album with songs in it matches that.'
                : 'Results')
        : (_suggested == null
            ? 'Looking for the best match…'
            : options.isEmpty
                ? 'No album looks much like this one. Search for it above.'
                : 'Best matches by name');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          heading,
          style: theme.textTheme.labelMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: ListView.builder(
            itemCount: options.length,
            itemBuilder: (context, index) {
              final option = options[index];
              final selected = _chosen?.id == option.id;
              final best = !typing && index == 0 && _bestScore >= _strong;
              return ListTile(
                dense: true,
                selected: selected,
                selectedTileColor:
                    theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
                leading: Artwork(
                  storedPath: option.image,
                  size: 40,
                  borderRadius: 6,
                  fallbackSeed: option.title,
                ),
                title: Text(
                  option.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    if (option.artist != null) option.artist!,
                    if (option.year != null) '${option.year}',
                    pluralize(option.songs, 'song'),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: selected
                    ? const Icon(Icons.check_circle)
                    : best
                        ? Chip(
                            label: const Text('Best match'),
                            visualDensity: VisualDensity.compact,
                            backgroundColor: theme.colorScheme.tertiaryContainer,
                          )
                        : null,
                onTap: _working ? null : () => setState(() => _chosen = option),
              );
            },
          ),
        ),
      ],
    );
  }
}
