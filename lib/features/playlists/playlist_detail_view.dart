import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show QueueSource;
import '../../data/repositories/playlist_repository.dart';
import '../../data/repositories/smart_playlist_resolver.dart' show smartPlaylistSorts;
import '../../data/repositories/tag_repository.dart';
import '../tags/tag_line.dart';
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../widgets/collapsing_header.dart';
import '../../widgets/expandable_artwork.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/time_text.dart';
import 'playlist_pickers.dart';
import 'playlists_view.dart';
import 'playlist_tracks.dart';
import 'smart_query_field.dart';
import '../../widgets/detail_header_row.dart';
import '../../app/screen_size.dart';
import '../../app/read_once.dart';
import '../../l10n/tr.dart';

/// One playlist: its rows in order, and everything you can do to them.
///
/// Two lists in one, deliberately kept apart. The rows are what the playlist
/// *contains* -- tracks and other playlists, reorderable -- while the track
/// list underneath is what it *resolves to*, following the nesting. They differ
/// as soon as a playlist is included, and conflating them would make it
/// impossible to reorder the thing you actually added.
class PlaylistDetailView extends ConsumerWidget {
  const PlaylistDetailView({
    super.key,
    required this.playlistId,
    required this.onBack,
    required this.onOpenPlaylist,
    this.onOpenArtist,
    this.onOpenAlbum,
    this.onEditTrack,
    this.onOpenTag,
  });

  final int playlistId;
  final VoidCallback onBack;
  final void Function(int playlistId) onOpenPlaylist;
  final void Function(int artistId)? onOpenArtist;
  final void Function(int albumId)? onOpenAlbum;
  final void Function(int trackId)? onEditTrack;
  final void Function(int tagId)? onOpenTag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlist = ref.watch(playlistProvider(playlistId));
    final tracks = ref.watch(playlistTracksProvider(playlistId));
    final entries = ref.watch(playlistEntriesProvider(playlistId));

    return playlist.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: tr('Could not load that playlist'),
        message: '$error',
      ),
      data: (card) {
        if (card == null) {
          return EmptyState(
            icon: Icons.playlist_remove,
            title: tr('That playlist is gone'),
            message: tr('It was deleted, or the playlist holding it was.'),
            action:
                FilledButton(onPressed: onBack, child: Text(tr('Back'))),
          );
        }

        final items = tracks.value ?? const <TrackRow>[];
        return CollapsingHeader(
          child: PlaylistTracks(
            playlist: card,
            tracks: items,
            title: switch (card) {
              final p when p.isSmart => tr('Tracks matching this query'),
              final p when p.childCount > 0 =>
                tr('Every track, including the included playlists'),
              _ => tr('Tracks'),
            },
            onOpenArtist: onOpenArtist,
            onOpenAlbum: onOpenAlbum,
            onEditTrack: onEditTrack,
            // A query put these tracks here, so there is no row to delete. The
            // only way to drop one is to say it does not belong, which is what
            // an exclusion is.
            onRemoveTrack: !card.isSmart
                ? null
                : (trackId) => ref
                    .read(playlistRepositoryProvider)
                    .exclude(playlistId, trackId),
            removeTooltip: tr('Keep this track out of this playlist'),
            header: _Header(
              playlist: card,
              tracks: items,
              entries: entries.value ?? const [],
              onOpenPlaylist: onOpenPlaylist,
              onOpenTag: onOpenTag,
            ),
          ),
        );
      },
    );
  }
}

/// A playlist page's back and "add" controls, merged into the window's
/// title bar rather than sitting as the first row of the page itself.
///
/// A [ConsumerWidget] rather than taking the playlist's name as a parameter:
/// the chrome is built before the page's own data has necessarily loaded
/// (see [AppShell]), so it watches [playlistProvider] itself and simply
/// disables the "add" buttons until there is a playlist to add to.
class PlaylistDetailChrome extends ConsumerWidget {
  const PlaylistDetailChrome({
    super.key,
    required this.playlistId,
    required this.onBack,
  });

  final int playlistId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlist = ref.watch(playlistProvider(playlistId)).value;
    // Taken over from the page once its own title row has scrolled away.
    final collapsed =
        ref.watch(detailHeaderCollapsedProvider) && playlist != null;

    return Row(
      children: [
        IconButton(
          tooltip: tr('Back'),
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        if (collapsed) ...[
          Expanded(
            child: CollapsedTitle(
              leading: Artwork(
                storedPath: playlist.imagePath,
                size: 26,
                borderRadius: 4,
                fallbackSeed: playlist.name,
                fallbackIcon: Icons.queue_music,
              ),
              title: playlist.name,
            ),
          ),
          CollapsedTransport(
            trackIds: [
              for (final track
                  in ref.watch(playlistTracksProvider(playlistId)).value ??
                      const [])
                track.id,
            ],
            source: QueueSource.playlist,
            sourceRefId: playlistId,
          ),
          const SizedBox(width: 4),
        ] else
          const Spacer(),
        // Out of the way of the name in a small window, until the page is
        // back at its top.
        if (!collapsed || !isTitleBarTight(context)) ...[
          IconButton(
            tooltip: tr('Add songs'),
            onPressed: playlist == null
                ? null
                : () => showAddTracksToPlaylist(
                      context,
                      ref,
                      playlist.id,
                      playlistName: playlist.name,
                    ),
            icon: const Icon(Icons.music_note_outlined),
          ),
          IconButton(
            tooltip: tr('Add an album'),
            onPressed: playlist == null
                ? null
                : () => showAddAlbumToThisPlaylist(
                      context,
                      ref,
                      playlist.id,
                      playlistName: playlist.name,
                    ),
            icon: const Icon(Icons.album_outlined),
          ),
          IconButton(
            tooltip: tr('Add a playlist inside this one'),
            onPressed: playlist == null
                ? null
                : () => _includePlaylist(context, ref, playlist),
            icon: const Icon(Icons.playlist_add),
          ),
        ],
      ],
    );
  }

  Future<void> _includePlaylist(
    BuildContext context,
    WidgetRef ref,
    PlaylistCard playlist,
  ) async {
    final all = await readOnce(ref, playlistsProvider);
    if (!context.mounted) return;

    final candidates = all.where((p) => p.id != playlist.id).toList();
    if (candidates.isEmpty) {
      final created = await createPlaylist(context, ref);
      if (created == null) return;
      await ref
          .read(playlistRepositoryProvider)
          .addChildPlaylist(playlist.id, created);
      return;
    }

    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Include a playlist in {0}', [playlist.name])),
        children: [
          for (final candidate in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(candidate.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  '${candidate.name} · '
                  '${pluralize(candidate.trackCount, 'track')}',
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !context.mounted) return;

    final ok = await ref
        .read(playlistRepositoryProvider)
        .addChildPlaylist(playlist.id, chosen);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('That playlist already contains this one, so including it would make a loop.'),
          ),
        ),
      );
    }
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.playlist,
    required this.tracks,
    required this.entries,
    required this.onOpenPlaylist,
    this.onOpenTag,
  });

  final PlaylistCard playlist;
  final List<TrackRow> tracks;
  final List<PlaylistEntry> entries;
  final void Function(int playlistId) onOpenPlaylist;
  final void Function(int tagId)? onOpenTag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final player = ref.read(playerProvider.notifier);
    final repository = ref.read(playlistRepositoryProvider);
    final trackIds = tracks.map((t) => t.id).toList();
    // Distinct, and in the order the tracks carry them, so the picker offers
    // each cover once rather than once per track.
    final covers = {
      for (final track in tracks)
        if (track.imagePath != null) track.imagePath!,
    }.toList();
    // Only the playlists included in this one: the tracks are the list below.
    final included = [
      for (final entry in entries)
        if (entry.isChildPlaylist) entry,
    ];

    final total = tracks.fold(
      Duration.zero,
      (sum, track) => sum + track.duration,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DetailHeaderRow(
              gap: 24,
              picture: ExpandableArtwork(
                storedPath: playlist.imagePath,
                size: 160,
                borderRadius: 12,
                owner: PictureOwner.playlist,
                id: playlist.id,
                title: playlist.name,
                fallbackIcon: Icons.playlist_play,
                pickFromCovers: covers,
              ),
              details: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
                    style: detailTitleStyle(context),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [
                      pluralize(tracks.length, 'track'),
                      if (total > Duration.zero) formatDurationLong(total),
                      if (playlist.childCount > 0)
                        tr('{0} included', [pluralize(playlist.childCount, 'playlist')]),
                    ].join(' · '),
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  if (playlist.description != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      playlist.description!,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                  const SizedBox(height: 14),
                  TagLine(
                    target: TagTarget.playlist,
                    id: playlist.id,
                    onOpenTag: onOpenTag,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: trackIds.isEmpty
                            ? null
                            : () => player.playAll(
                                  trackIds,
                                  source: QueueSource.playlist,
                                  sourceRefId: playlist.id,
                                ),
                        icon: const Icon(Icons.play_arrow, size: 20),
                        label: Text(tr('Play')),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: trackIds.isEmpty
                            ? null
                            : () async {
                                await player.playAll(
                                  trackIds,
                                  source: QueueSource.playlist,
                                  sourceRefId: playlist.id,
                                  shuffled: true,
                                );
                              },
                        icon: const Icon(Icons.shuffle, size: 18),
                        label: Text(tr('Shuffle')),
                      ),
                    ],
                  ),
                ],
              ),
          ),
          if (playlist.isSmart) ...[
            const SizedBox(height: 24),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: _QuerySection(playlist: playlist),
            ),
          ],
          // Only the playlists included in this one. The tracks used to be
          // listed here too, which meant every track appeared twice on the
          // page -- once here and once in the list below. The list below can
          // order and group them; what it cannot show is that this playlist
          // contains another one, so that is all this section is for now.
          if (included.isNotEmpty) ...[
            const SizedBox(height: 28),
            Row(
              children: [
                Text(
                  tr('Included playlists'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    tr('Each contributes its own tracks, and follows any change to it. Drag to reorder.'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Bounded, because this sits inside the scrolling track list: an
            // unbounded reorderable list inside a scroll view has no height to
            // lay out against.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: included.length,
                onReorderItem: (oldIndex, newIndex) => repository.moveEntry(
                  playlist.id,
                  included[oldIndex].itemId,
                  newIndex,
                ),
                itemBuilder: (context, index) => _EntryRow(
                  key: ValueKey(included[index].itemId),
                  entry: included[index],
                  index: index,
                  onOpenPlaylist: onOpenPlaylist,
                  onRemove: () => repository.removeEntry(
                    included[index].itemId,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// One row of a playlist's contents: a track, or a playlist included whole.
class _EntryRow extends ConsumerWidget {
  const _EntryRow({
    super.key,
    required this.entry,
    required this.index,
    required this.onRemove,
    required this.onOpenPlaylist,
  });

  final PlaylistEntry entry;
  final int index;
  final VoidCallback onRemove;
  final void Function(int playlistId) onOpenPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final title = entry.isChildPlaylist
        ? entry.childPlaylistName ?? tr('A playlist')
        : ref.watch(trackRowProvider(entry.trackId!)).value?.title ?? '...';

    return Material(
      color: Colors.transparent,
      child: ListTile(
        dense: true,
        leading: Icon(
          entry.isChildPlaylist
              ? Icons.playlist_play
              : Icons.music_note_outlined,
          color: entry.isChildPlaylist ? scheme.primary : null,
        ),
        title: Text(title),
        subtitle: entry.isChildPlaylist
            ? Text(
                tr('Included playlist · {0}', [pluralize(entry.childTrackCount ?? 0, 'track')]),
              )
            : null,
        onTap: entry.isChildPlaylist
            ? () => onOpenPlaylist(entry.childPlaylistId!)
            : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: tr('Remove from this playlist'),
              onPressed: onRemove,
              icon: const Icon(Icons.close, size: 18),
            ),
            ReorderableDragStartListener(
              index: index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.drag_handle,
                      size: 18, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The query behind a smart playlist, editable in place.
///
/// On the playlist itself rather than behind a dialog: the query *is* the
/// playlist, and a smart playlist you cannot see the definition of is a list of
/// songs that changes for reasons you cannot inspect.
class _QuerySection extends ConsumerStatefulWidget {
  const _QuerySection({required this.playlist});

  final PlaylistCard playlist;

  @override
  ConsumerState<_QuerySection> createState() => _QuerySectionState();
}

class _QuerySectionState extends ConsumerState<_QuerySection> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.playlist.query ?? '');
  late String _sort = widget.playlist.querySort ?? '';
  var _saved = true;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final dirty = _controller.text != (widget.playlist.query ?? '');
      if (dirty == !_saved) return;
      setState(() => _saved = !dirty);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ref.read(playlistRepositoryProvider).saveQuery(
          widget.playlist.id,
          query: _controller.text,
          sort: _sort,
        );
    if (mounted) setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    final narrow = isCompact(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 18, color: scheme.primary),
              const SizedBox(width: 10),
              Text(tr('Follows a search'), style: theme.textTheme.titleMedium),
              const Spacer(),
              FilledButton.icon(
                onPressed: _saved ? null : _save,
                icon: const Icon(Icons.check, size: 18),
                label: Text(tr('Save')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr('Nothing is stored: the tracks below are this query and the library, right now. Add music that matches and it appears here.'),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          SmartQueryField(
            controller: _controller,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 16),
          Flex(
            // One under the other on a phone, where a list of names has no
            // room left beside the dropdown.
            direction: narrow ? Axis.vertical : Axis.horizontal,
            mainAxisSize: narrow ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: narrow
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: smartPlaylistSorts.containsKey(_sort)
                      ? _sort
                      : '',
                  decoration: InputDecoration(
                    labelText: tr('Order'),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final entry in smartPlaylistSorts.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _sort = value);
                    _save();
                  },
                ),
              ),
              const SizedBox(width: 16, height: 12),
              if (narrow)
                _Exclusions(playlistId: widget.playlist.id)
              else
                Expanded(
                  child: _Exclusions(playlistId: widget.playlist.id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What this playlist refuses to include, and a way to change its mind.
class _Exclusions extends ConsumerWidget {
  const _Exclusions({required this.playlistId});

  final int playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final excluded = ref.watch(playlistExclusionsProvider(playlistId));
    final rows = excluded.value ?? const <TrackRow>[];
    if (rows.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('{0} kept out', [pluralize(rows.length, 'track')]),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final track in rows)
              Chip(
                label: Text(track.title),
                avatar: const Icon(Icons.block_outlined, size: 16),
                onDeleted: () => ref
                    .read(playlistRepositoryProvider)
                    .unexclude(playlistId, track.id),
                deleteIcon: const Icon(Icons.undo, size: 16),
                deleteButtonTooltipMessage: tr('Let it back in'),
              ),
          ],
        ),
      ],
    );
  }
}
