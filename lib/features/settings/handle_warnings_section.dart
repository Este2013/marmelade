import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/repositories/empty_albums_repository.dart';
import '../../data/repositories/library_warnings.dart';
import '../../widgets/artwork.dart';
import '../../widgets/time_text.dart' show pluralize;
import '../../widgets/info_button.dart';
import 'combine_album_dialog.dart';
import 'lost_songs_card.dart';
import 'missing_files_section.dart';
import '../../l10n/tr.dart';

/// What the check made when the app starts says, in one sentence.
///
/// "Your library has 3 empty albums and 12 songs missing their files." Built
/// from whatever is actually wrong, so a library with one kind of problem does
/// not get told about the other.
String describeWarnings(LibraryWarnings warnings) {
  final parts = [
    if (warnings.emptyAlbums.isNotEmpty)
      pluralize(warnings.emptyAlbums.length, 'empty album'),
    if (warnings.lost.isNotEmpty)
      tr('{0} {0:song|songs} to link again', [warnings.lost.length]),
    // The same songs, most of them: once linked, what is left is missing.
    if (warnings.missing.any && warnings.lost.isEmpty)
      tr('{0} {0:song|songs} missing {0:its file|their files}', [warnings.missing.tracks]),
  ];
  return tr('Your library has {0}.', [_joinNatural(parts)]);
}

/// What an empty album still carries, for the words around the choices -- or
/// null when it carries nothing at all.
///
/// "2 other titles, a tag and a picture". Only things somebody could have
/// chosen: the title, artist and year came from files that are no longer there.
String? describeCarried(EmptyAlbum album) {
  final parts = [
    if (album.aliases > 0) pluralize(album.aliases, 'other title'),
    if (album.tags > 0) pluralize(album.tags, 'tag'),
    if (album.imagePath != null) tr('a picture'),
    if (album.hasDescription) tr('a description'),
    if (album.isFavorite) tr('a heart'),
    if (album.homeTiles > 0)
      album.homeTiles == 1
          ? tr('a tile on the home page')
          : tr('{0} tiles on the home page', [album.homeTiles]),
  ];
  return parts.isEmpty ? null : _joinNatural(parts);
}

/// "a", "a and b", "a, b and c".
String _joinNatural(List<String> parts) => switch (parts.length) {
      0 => '',
      1 => parts.single,
      _ => tr('{0} and {1}', [parts.sublist(0, parts.length - 1).join(', '), parts.last]),
    };

/// The things in the library that want a decision, and what can be done about
/// each of them.
///
/// Where the warning at the top of the app sends you. Only here when there is
/// something to say -- a settings page that lists a problem nobody has is noise,
/// and the day it does have one it needs to be read -- and it goes by itself the
/// moment the last one is dealt with.
///
/// Each kind of warning is a card of its own with its own choices, because they
/// are not the same question: an empty album is a record with nothing behind it,
/// which can be put aside, deleted, or folded into the album it turned into; a
/// song whose file is gone is usually only unplugged, and the honest answers are
/// different.
class HandleWarningsSection extends ConsumerWidget {
  const HandleWarningsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final warnings = ref.watch(libraryWarningsProvider);
    // Ignored albums keep the section on screen in a quiet form: without it
    // there would be nowhere left to say "actually, tell me about those again".
    if (!warnings.any &&
        warnings.ignoredEmptyAlbums == 0 &&
        warnings.missing.ignored == 0) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Handle warnings'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          tr('Worth a look, but nothing is broken.'),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        if (!warnings.any)
          Card(
            margin: EdgeInsets.zero,
            color: theme.colorScheme.surfaceContainer,
            child: ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text(tr('Nothing needs your attention')),
            ),
          ),
        if (warnings.emptyAlbums.isNotEmpty)
          _EmptyAlbumsCard(albums: warnings.emptyAlbums),
        // Not beside the missing files, where "Delete all" would throw away what
        // this card brings back. Those show once this is dealt with.
        if (warnings.lost.isNotEmpty)
          LostSongsCard(songs: warnings.lost)
        else if (warnings.missing.any)
          const MissingFilesSection(),
        if (warnings.ignoredEmptyAlbums > 0)
          _IgnoredNote(
            text: tr('Ignoring {0} {0:empty album|empty albums}.', [warnings.ignoredEmptyAlbums]),
            onStop: () =>
                ref.read(emptyAlbumsRepositoryProvider).stopIgnoringAll(),
          ),
        if (warnings.missing.ignored > 0)
          _IgnoredNote(
            text: tr('Ignoring {0} {0:song|songs} missing {0:its file|their files}.', [warnings.missing.ignored]),
            onStop: () =>
                ref.read(missingFilesRepositoryProvider).stopIgnoringAll(),
          ),
      ],
    );
  }
}

/// "Ignoring 2 empty albums", and the way to stop.
class _IgnoredNote extends StatelessWidget {
  const _IgnoredNote({required this.text, required this.onStop});

  final String text;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(Icons.visibility_off_outlined,
              size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          TextButton(
            onPressed: onStop,
            child: Text(tr('Stop ignoring')),
          ),
        ],
      ),
    );
  }
}

enum _EmptyAlbumsAction { ignoreAll, deleteAll }

/// Albums with no songs in them, and the three things to do with each.
class _EmptyAlbumsCard extends ConsumerStatefulWidget {
  const _EmptyAlbumsCard({required this.albums});

  final List<EmptyAlbum> albums;

  @override
  ConsumerState<_EmptyAlbumsCard> createState() => _EmptyAlbumsCardState();
}

class _EmptyAlbumsCardState extends ConsumerState<_EmptyAlbumsCard> {
  /// How many are listed before "Show all". Enough to see what kind of thing
  /// this is, few enough that a library with two hundred of them does not push
  /// everything else off the page.
  static const _preview = 5;

  var _showAll = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final albums = widget.albums;
    final bare = albums.where((album) => !album.carriesData).toList();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(Icons.album_outlined, color: theme.colorScheme.tertiary),
            title: InfoTitle(
              pluralize(albums.length, 'empty album'),
              text: tr('What is left of an album once its songs were retagged, moved or removed. Some still carry things you added. Ignore one, delete it, or combine it into the album its songs are in now.'),
              scene: InfoScene.emptyAlbum,
            ),
            subtitle: Text(tr('Albums with no songs left in them.')),
            trailing: PopupMenuButton<_EmptyAlbumsAction>(
              tooltip: tr('All {0}', [pluralize(albums.length, 'empty album')]),
              onSelected: (action) => switch (action) {
                _EmptyAlbumsAction.ignoreAll => _ignoreAll(context, albums),
                _EmptyAlbumsAction.deleteAll => _confirmDeleteAll(context, albums),
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: _EmptyAlbumsAction.ignoreAll,
                  child: ListTile(
                    leading: Icon(Icons.visibility_off_outlined),
                    title: Text(tr('Ignore all')),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: _EmptyAlbumsAction.deleteAll,
                  child: ListTile(
                    leading: Icon(Icons.delete_sweep_outlined,
                        color: theme.colorScheme.error),
                    title: Text(tr('Delete all'),
                        style: TextStyle(color: theme.colorScheme.error)),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
          ),
          if (!_showAll)
            // The first few at their natural height: scrolling inside a page
            // that scrolls, to see five albums, is a bad trade.
            for (final album in albums.take(_preview)) _EmptyAlbumTile(album: album)
          else
            // All of them, which can be as long as the library -- so this one
            // scrolls on its own, rather than making the whole page that long.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 560),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: albums.length,
                itemBuilder: (context, index) => _EmptyAlbumTile(album: albums[index]),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (albums.length > _preview)
                  TextButton.icon(
                    onPressed: () => setState(() => _showAll = !_showAll),
                    icon: Icon(_showAll ? Icons.expand_less : Icons.expand_more),
                    label: Text(_showAll ? tr('Show fewer') : tr('Show all {0}', [albums.length])),
                  ),
                if (bare.length > 1)
                  TextButton.icon(
                    onPressed: () => _confirmDeleteBare(context, bare),
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: Text(tr('Delete the {0} with nothing in them', [bare.length])),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Puts every listed empty album aside, with one Undo for the whole batch.
  Future<void> _ignoreAll(BuildContext context, List<EmptyAlbum> albums) async {
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(emptyAlbumsRepositoryProvider);
    final ids = [for (final a in albums) a.id];
    await repository.ignoreAll(ids);
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Ignoring {0}.', [pluralize(ids.length, 'empty album')])),
      action: SnackBarAction(
        label: tr('Undo'),
        onPressed: () => repository.stopIgnoringMany(ids),
      ),
    ));
  }

  /// Deleting every listed empty album, including the ones that carry things.
  ///
  /// Unlike [_confirmDeleteBare] this does not spare albums with data of their
  /// own, so the dialog says how many of them there are and what goes with
  /// them -- the one fact that makes "delete all" more than tidying.
  Future<void> _confirmDeleteAll(BuildContext context, List<EmptyAlbum> albums) async {
    final messenger = ScaffoldMessenger.of(context);
    final edit = ref.read(editRepositoryProvider);
    final carrying = albums.where((a) => a.carriesData).toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete {0}?', [pluralize(albums.length, 'empty album')])),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('None of them has any songs in it.')),
              const SizedBox(height: 12),
              Text(
                carrying.isEmpty
                    ? tr('None carries anything you added, so nothing is lost but the empty records themselves.')
                    : tr('{0} of them {0:carries|carry} things you added, and those go for good. Combining an album into the one it turned into keeps them.', [carrying.length]),
              ),
              if (carrying.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  [
                    for (final album in carrying.take(6))
                      '${album.title} -- ${describeCarried(album)}',
                    if (carrying.length > 6) tr('and {0} more', [carrying.length - 6]),
                  ].join('\n'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Keep them')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Delete all {0}', [albums.length])),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final deleted = await edit.deleteEmptyAlbums([for (final a in albums) a.id]);
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Deleted {0}.', [pluralize(deleted, 'empty album')])),
    ));
  }

  /// Deleting every empty album that carries nothing of its own, in one go.
  ///
  /// Safe in the way that matters -- an album with songs is never deleted, and
  /// one that carries something is never swept up here -- and asked about anyway,
  /// because "delete 40 albums" is not something to do by accident.
  Future<void> _confirmDeleteBare(BuildContext context, List<EmptyAlbum> bare) async {
    final messenger = ScaffoldMessenger.of(context);
    final edit = ref.read(editRepositoryProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete {0}?', [pluralize(bare.length, 'empty album')])),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('None of them has any songs, and none carries anything you added -- no other titles, tags, picture or description. Nothing is lost but the empty records themselves.'),
              ),
              const SizedBox(height: 12),
              Text(
                [
                  for (final album in bare.take(6)) album.title,
                  if (bare.length > 6) tr('and {0} more', [bare.length - 6]),
                ].join('\n'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Keep them')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final deleted = await edit.deleteEmptyAlbums([for (final a in bare) a.id]);
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Deleted {0}.', [pluralize(deleted, 'empty album')])),
    ));
  }
}

/// One empty album, with what it carries and the three things to do about it.
class _EmptyAlbumTile extends ConsumerWidget {
  const _EmptyAlbumTile({required this.album});

  final EmptyAlbum album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final carried = describeCarried(album);
    final by = album.isVariousArtists ? tr('Various artists') : album.artistName;
    final line = [?by, if (album.releaseYear != null) '${album.releaseYear}']
        .join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Artwork(
            storedPath: album.imagePath,
            size: 48,
            borderRadius: 6,
            fallbackSeed: album.title,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(album.title, style: theme.textTheme.titleSmall),
                if (line.isNotEmpty)
                  Text(
                    line,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                // Said either way: "nothing of its own" is the reassurance that
                // deleting it costs nothing, and as much worth saying as a list.
                Text(
                  carried == null ? tr('Nothing of its own.') : tr('Carries {0}.', [carried]),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: carried == null
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.tertiary,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    TextButton.icon(
                      onPressed: () => _ignore(context, ref),
                      icon: const Icon(Icons.visibility_off_outlined, size: 18),
                      label: Text(tr('Ignore')),
                    ),
                    TextButton.icon(
                      onPressed: () => _combine(context, ref),
                      icon: const Icon(Icons.merge_type, size: 18),
                      label: Text(tr('Combine into another…')),
                    ),
                    TextButton.icon(
                      onPressed: () => _delete(context, ref),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text(tr('Delete')),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Puts it aside, and says how to take that back.
  ///
  /// The messenger and the repository are taken before anything is awaited: the
  /// moment this is ignored it leaves the list, and the tile that was showing it
  /// goes with it, so there is no context left to ask afterwards.
  Future<void> _ignore(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(emptyAlbumsRepositoryProvider);
    await repository.ignore(album.id);
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Ignoring "{0}".', [album.title])),
      action: SnackBarAction(
        label: tr('Undo'),
        onPressed: () => repository.stopIgnoring(album.id),
      ),
    ));
  }

  Future<void> _combine(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final into = await showCombineAlbumDialog(context, ref, album);
    if (into == null) return;
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Combined "{0}" into "{1}".', [album.title, into])),
    ));
  }

  /// Asks first, and says exactly what goes with it.
  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final edit = ref.read(editRepositoryProvider);
    final carried = describeCarried(album);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete "{0}"?', [album.title])),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('It has no songs in it.')),
              const SizedBox(height: 12),
              // The part worth knowing before pressing the button: what, if
              // anything, is lost -- and the other way out if it matters.
              Text(
                carried == null
                    ? tr('It carries nothing of its own either, so nothing is lost.')
                    : tr('It carries {0}, and that goes with it for good. If it turned into another album, combining it keeps all of that.', [carried]),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Keep it')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final deleted = await edit.deleteEmptyAlbums([album.id]);
    messenger.showSnackBar(SnackBar(
      content: Text(
        deleted == 0
            ? tr('"{0}" has songs in it now, so it was left alone.', [album.title])
            : tr('Deleted "{0}".', [album.title]),
      ),
    ));
  }
}
