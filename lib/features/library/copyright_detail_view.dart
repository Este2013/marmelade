import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show QueueSource;
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../widgets/collapsing_header.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/expandable_artwork.dart';
import '../../widgets/time_text.dart';
import '../../widgets/title_with_actions.dart';
import '../../widgets/track_list.dart';
import 'bulk_actions.dart';
import 'collection_squares.dart';

/// One franchise: its picture, its characters, the real artists in it, its albums
/// and every song that belongs to it.
///
/// "Belongs to it" is read, not stored per song -- see `v_track_copyrights`: the
/// song's own filing, its album's, or a character credited on it. So the list at
/// the bottom is the whole of it however it got there, and agrees with the count
/// on the grid.
class CopyrightDetailView extends ConsumerWidget {
  const CopyrightDetailView({
    super.key,
    required this.copyrightId,
    required this.onBack,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    this.onEditCopyright,
    this.onEditTrack,
    this.topInset = 0,
  });

  final int copyrightId;
  final VoidCallback onBack;
  final void Function(int artistId) onOpenArtist;
  final void Function(int albumId) onOpenAlbum;
  final void Function(int copyrightId)? onEditCopyright;
  final void Function(int trackId)? onEditTrack;

  /// Space to leave clear at the top for the window's caption strip: the blurred
  /// backdrop bleeds behind it, like the artist's and the album's do.
  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copyright = ref.watch(copyrightProvider(copyrightId));

    return copyright.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: 'Could not load that copyright',
        message: '$error',
      ),
      data: (card) {
        if (card == null) {
          return EmptyState(
            icon: Icons.copyright_outlined,
            title: 'That copyright is gone',
            message: 'It was deleted. Its characters, albums and songs are '
                'still in the library.',
            action: FilledButton(onPressed: onBack, child: const Text('Back')),
          );
        }
        final tracks = ref.watch(copyrightTracksProvider(copyrightId));
        return tracks.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load that copyright',
            message: '$error',
          ),
          data: (items) => Stack(
            children: [
              Positioned.fill(
                child: ArtworkBackdrop(
                  storedPath: card.imagePath,
                  blur: 90,
                  overlayOpacity: 0.88,
                ),
              ),
              CollapsingHeader(
                child: TrackList(
                  tracks: items,
                  onOpenAlbum: onOpenAlbum,
                  onOpenArtist: onOpenArtist,
                  onEditTrack: onEditTrack,
                  menuFor: (track) => trackContextMenu(
                    context,
                    ref,
                    track,
                    onOpenAlbum: onOpenAlbum,
                    onOpenArtist: onOpenArtist,
                    onEditTrack: onEditTrack,
                  ),
                  // Headed by release, which is also the play order: the list is
                  // what gets queued.
                  groupByAlbum: ref.watch(copyrightTrackSortProvider) ==
                      LibrarySort.albumThenTrack,
                  queueSource: QueueSource.copyright,
                  queueSourceId: copyrightId,
                  header: _Header(
                    copyright: card,
                    tracks: items,
                    onEdit: onEditCopyright == null
                        ? null
                        : () => onEditCopyright!(copyrightId),
                    onOpenArtist: onOpenArtist,
                    onOpenAlbum: onOpenAlbum,
                    topInset: topInset,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A copyright page's way back, in the window's title bar -- and, once its own
/// header has scrolled away, the franchise's name and the play controls.
class CopyrightDetailChrome extends ConsumerWidget {
  const CopyrightDetailChrome({
    super.key,
    required this.copyrightId,
    required this.onBack,
    this.onEdit,
  });

  final int copyrightId;
  final VoidCallback onBack;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copyright = ref.watch(copyrightProvider(copyrightId)).value;
    final collapsed =
        ref.watch(detailHeaderCollapsedProvider) && copyright != null;

    return Row(
      children: [
        IconButton(
          tooltip: 'Back',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        if (collapsed) ...[
          Expanded(
            child: CollapsedTitle(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Artwork(
                  storedPath: copyright.imagePath,
                  size: 26,
                  borderRadius: 6,
                  fallbackSeed: copyright.name,
                  fallbackIcon: Icons.copyright,
                ),
              ),
              title: copyright.name,
              actions: [
                if (onEdit != null)
                  IconButton(
                    tooltip: 'Edit this copyright',
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
          ),
          CollapsedTransport(
            trackIds: [
              for (final track
                  in ref.watch(copyrightTracksProvider(copyrightId)).value ??
                      const <TrackRow>[])
                track.id,
            ],
            source: QueueSource.copyright,
            sourceRefId: copyrightId,
          ),
          const SizedBox(width: 4),
        ],
      ],
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.copyright,
    required this.tracks,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    this.onEdit,
    this.topInset = 0,
  });

  final CopyrightCard copyright;
  final List<TrackRow> tracks;
  final VoidCallback? onEdit;
  final void Function(int artistId) onOpenArtist;
  final void Function(int albumId) onOpenAlbum;
  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final player = ref.read(playerProvider.notifier);
    final trackIds = tracks.map((t) => t.id).toList();

    final characters =
        ref.watch(copyrightCharactersProvider(copyright.id)).value ??
            const <CharacterRef>[];
    final artists = ref.watch(copyrightArtistsProvider(copyright.id)).value ??
        const <ArtistCard>[];
    final albums = ref.watch(copyrightAlbumsProvider(copyright.id)).value ??
        const <AlbumCard>[];
    final notes =
        ref.watch(copyrightEditProvider(copyright.id)).value?.description;

    return Padding(
      padding: EdgeInsets.only(top: topInset + 20, bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ExpandableArtwork(
                storedPath: copyright.imagePath,
                size: 168,
                borderRadius: 14,
                owner: PictureOwner.copyright,
                id: copyright.id,
                title: copyright.name,
                fallbackIcon: Icons.copyright,
                heroTag: 'copyright-art-${copyright.id}',
              ),
              const SizedBox(width: 28),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TitleWithActions(
                      title: Text(
                        copyright.name,
                        style: theme.textTheme.displaySmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      actions: [
                        if (onEdit != null)
                          IconButton(
                            tooltip: 'Edit this copyright',
                            onPressed: onEdit,
                            icon: const Icon(Icons.edit_outlined),
                            iconSize: 20,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        pluralize(characters.length, 'character'),
                        pluralize(albums.length, 'album'),
                        pluralize(tracks.length, 'track'),
                      ].join('  ·  '),
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (copyright.aliases.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Also known as ${copyright.aliases.join(', ')}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    if (notes != null && notes.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        notes,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      spacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: trackIds.isEmpty
                              ? null
                              : () => player.playAll(
                                    trackIds,
                                    source: QueueSource.copyright,
                                    sourceRefId: copyright.id,
                                  ),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Play'),
                        ),
                        OutlinedButton.icon(
                          onPressed: trackIds.isEmpty
                              ? null
                              : () async {
                                  await player.playAll(
                                    trackIds,
                                    source: QueueSource.copyright,
                                    sourceRefId: copyright.id,
                                  );
                                  await player.shuffleQueue();
                                  await player.playAt(0);
                                },
                          icon: const Icon(Icons.shuffle),
                          label: const Text('Shuffle'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (characters.isNotEmpty)
            _Row(
              title: 'Characters',
              children: [
                for (final character in characters)
                  CharacterSquare(
                    key: ValueKey('character-${character.id}'),
                    character: character,
                    onTap: () => onOpenArtist(character.id),
                  ),
              ],
            ),
          if (artists.isNotEmpty)
            _Row(
              title: 'Artists',
              children: [
                for (final artist in artists)
                  ArtistSquare(
                    key: ValueKey('artist-${artist.id}'),
                    artist: artist,
                    onTap: () => onOpenArtist(artist.id),
                  ),
              ],
            ),
          if (albums.isNotEmpty)
            _Row(
              title: 'Albums',
              children: [
                for (final album in albums)
                  AlbumSquare(
                    key: ValueKey('album-${album.id}'),
                    album: album,
                    onTap: () => onOpenAlbum(album.id),
                  ),
              ],
            ),
          const SizedBox(height: 24),
          Row(
            children: [
              Text('All tracks', style: theme.textTheme.titleMedium),
              const Spacer(),
              PopupMenuButton<LibrarySort>(
                tooltip: 'Sort tracks',
                initialValue: ref.watch(copyrightTrackSortProvider),
                onSelected: (value) =>
                    ref.read(copyrightTrackSortProvider.notifier).set(value),
                icon: const Icon(Icons.sort),
                itemBuilder: (context) => [
                  for (final option in const [
                    LibrarySort.albumThenTrack,
                    LibrarySort.nameAscending,
                    LibrarySort.releaseYear,
                    LibrarySort.mostPlayed,
                    LibrarySort.duration,
                  ])
                    PopupMenuItem(value: option, child: Text(option.label)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// A titled horizontal row of squares, absent when there is nothing in it.
class _Row extends StatelessWidget {
  const _Row({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 28),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        SizedBox(
          height: squareRowHeight,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: children,
          ),
        ),
      ],
    );
  }
}
