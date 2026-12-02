import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show QueueSource;
import '../../domain/models/copyright_parts.dart';
import '../../domain/models/versions.dart';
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
          data: (items) {
            // Under its parts when it has any and that is the view chosen;
            // the plain list otherwise -- and while the parts are loading,
            // rather than a spinner over a list that is already there.
            final chapters =
                ref.watch(copyrightChaptersProvider(copyrightId)).value ??
                    Chapters.empty;
            final grid =
                ref.watch(copyrightVersionGridProvider(copyrightId)).value ??
                    VersionGrid.empty;
            final release =
                ref.watch(copyrightChapterTracksProvider(copyrightId)).value ??
                    items;
            final versions = versionChapters(grid, release);
            // The view chosen, when this franchise has it to offer.
            final view = switch (ref.watch(copyrightTrackViewProvider)) {
              CopyrightTrackView.chapters when !chapters.isEmpty =>
                CopyrightTrackView.chapters,
              CopyrightTrackView.versions when !versions.isEmpty =>
                CopyrightTrackView.versions,
              _ => CopyrightTrackView.tracks,
            };
            final shown = switch (view) {
              CopyrightTrackView.chapters => chapters,
              CopyrightTrackView.versions => versions,
              CopyrightTrackView.tracks => null,
            };
            final listed = shown?.tracks ?? items;
            return Stack(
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
                    tracks: listed,
                    headings: shown?.headings,
                    roles: switch (view) {
                      CopyrightTrackView.chapters => [
                          for (final r in chapters.roles)
                            r == null ? null : partKindLabel(r),
                        ],
                      // Versions are named as written: "A_Rival", "earthtown
                      // Remix".
                      CopyrightTrackView.versions => versions.roles,
                      CopyrightTrackView.tracks => null,
                    },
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
                    // Headed by release, which is also the play order: the
                    // list is what gets queued.
                    groupByAlbum: shown == null &&
                        ref.watch(copyrightTrackSortProvider) ==
                            LibrarySort.albumThenTrack,
                    queueSource: QueueSource.copyright,
                    queueSourceId: copyrightId,
                    header: _Header(
                      copyright: card,
                      tracks: items,
                      queued: listed,
                      views: [
                        if (!chapters.isEmpty) CopyrightTrackView.chapters,
                        if (!versions.isEmpty) CopyrightTrackView.versions,
                      ],
                      view: view,
                      versionColumns: view != CopyrightTrackView.versions
                          ? const []
                          : [
                              for (final column in grid.columns)
                                (
                                  column ?? originalLabel,
                                  versionColumn(grid, column,
                                      [for (final t in release) t.id]),
                                ),
                            ],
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
            );
          },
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
    required this.queued,
    this.views = const [],
    this.view = CopyrightTrackView.tracks,
    this.versionColumns = const [],
    required this.onOpenArtist,
    required this.onOpenAlbum,
    this.onEdit,
    this.topInset = 0,
  });

  final CopyrightCard copyright;
  final List<TrackRow> tracks;

  /// What Play queues: the list as shown, which in Chapters is in the parts'
  /// order (and has a song in two parts twice).
  final List<TrackRow> queued;

  /// The ways of listing the songs on offer besides the plain list: Chapters
  /// when the franchise has parts, Versions when its songs have versions.
  final List<CopyrightTrackView> views;

  /// The one in use.
  final CopyrightTrackView view;

  /// In Versions, each kind of version and the songs in it, row by row: a
  /// button each plays one.
  final List<(String, List<int>)> versionColumns;
  final VoidCallback? onEdit;
  final void Function(int artistId) onOpenArtist;
  final void Function(int albumId) onOpenAlbum;
  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final player = ref.read(playerProvider.notifier);
    final trackIds = queued.map((t) => t.id).toList();

    final characters =
        ref.watch(copyrightCharactersProvider(copyright.id)).value ??
            const <CharacterRef>[];
    final people = ref.watch(copyrightPeopleProvider(copyright.id)).value ??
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
          if (people.isNotEmpty)
            _PeopleRow(
              people: people,
              characters: characters,
              onOpenArtist: onOpenArtist,
            ),
          if (albums.isNotEmpty)
            _Row(
              title: Text('Albums', style: theme.textTheme.titleMedium),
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
              if (views.isNotEmpty) ...[
                _ViewSwitch(
                  views: views,
                  view: view,
                  onChanged: (view) =>
                      ref.read(copyrightTrackViewProvider.notifier).set(view),
                ),
                const SizedBox(width: 4),
              ],
              // Chapters and versions keep their own order; sorting is the
              // list's.
              if (view == CopyrightTrackView.tracks)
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
          if (versionColumns.where((c) => c.$2.length > 1).length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, ids) in versionColumns)
                  if (ids.length > 1)
                    ActionChip(
                      avatar: const Icon(Icons.play_arrow, size: 18),
                      label: Text('$label  ${ids.length}'),
                      tooltip: label == originalLabel
                          ? 'Play every original, in order'
                          : 'Play every $label version, in order',
                      onPressed: () => player.playAll(
                        ids,
                        source: QueueSource.copyright,
                        sourceRefId: copyright.id,
                      ),
                    ),
              ],
            ),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// Chapters, Versions or the plain list, beside the All tracks heading.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({
    required this.views,
    required this.view,
    required this.onChanged,
  });

  /// What is on offer besides the list.
  final List<CopyrightTrackView> views;
  final CopyrightTrackView view;
  final ValueChanged<CopyrightTrackView> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<CopyrightTrackView>(
      key: const Key('track-view'),
      showSelectedIcon: false,
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      segments: [
        if (views.contains(CopyrightTrackView.chapters))
          const ButtonSegment(
            value: CopyrightTrackView.chapters,
            icon: Icon(Icons.account_tree_outlined, size: 18),
            label: Text('Chapters'),
            tooltip: 'Under its games, seasons and parts',
          ),
        if (views.contains(CopyrightTrackView.versions))
          const ButtonSegment(
            value: CopyrightTrackView.versions,
            icon: Icon(Icons.layers_outlined, size: 18),
            label: Text('Versions'),
            tooltip: 'Each song with its other versions',
          ),
        const ButtonSegment(
          value: CopyrightTrackView.tracks,
          icon: Icon(Icons.view_list_outlined, size: 18),
          label: Text('List'),
          tooltip: 'One list, sorted as you choose',
        ),
      ],
      selected: {view},
      onSelectionChanged: (chosen) => onChanged(chosen.single),
    );
  }
}

/// Which of the "Artists & Characters" row is shown.
enum _People { everyone, artists, characters }

/// The franchise's characters and the artists on its songs, in one row, most
/// tracks first.
///
/// A voice actor known here only as a voice has no card: their name under
/// their character's is a link to them. The heading is the filter: when there
/// are both, "Artists" and "Characters" in it are words to click, coloured
/// while they narrow the row and back to plain on a second click. Quiet on
/// purpose: it reads as a heading like "Albums" and "All tracks" beside it, and
/// with the voices folded into their characters the row is short enough that
/// the filter is a convenience rather than a necessity.
class _PeopleRow extends StatefulWidget {
  const _PeopleRow({
    required this.people,
    required this.characters,
    required this.onOpenArtist,
  });

  final List<ArtistCard> people;

  /// The franchise's characters, for who plays each.
  final List<CharacterRef> characters;
  final void Function(int artistId) onOpenArtist;

  @override
  State<_PeopleRow> createState() => _PeopleRowState();
}

class _PeopleRowState extends State<_PeopleRow> {
  var _showing = _People.everyone;

  void _toggle(_People only) =>
      setState(() => _showing = _showing == only ? _People.everyone : only);

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium;
    final byId = {for (final c in widget.characters) c.id: c};
    final hasCharacters = widget.people.any((p) => p.isCharacter);
    final hasArtists = widget.people.any((p) => !p.isCharacter);

    final shown = [
      for (final person in widget.people)
        if (switch (_showing) {
          _People.everyone => true,
          _People.artists => !person.isCharacter,
          _People.characters => person.isCharacter,
        })
          person,
    ];

    final Widget title = hasCharacters && hasArtists
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _FilterWord(
                key: const Key('people-artists'),
                word: 'Artists',
                tooltip: _showing == _People.artists
                    ? 'Show the characters too'
                    : 'Show only artists',
                active: _showing == _People.artists,
                onTap: () => _toggle(_People.artists),
              ),
              Text(' & ', style: style),
              _FilterWord(
                key: const Key('people-characters'),
                word: 'Characters',
                tooltip: _showing == _People.characters
                    ? 'Show the artists too'
                    : 'Show only characters',
                active: _showing == _People.characters,
                onTap: () => _toggle(_People.characters),
              ),
            ],
          )
        : Text(hasCharacters ? 'Characters' : 'Artists', style: style);

    return _Row(
      title: title,
      children: [
        for (final person in shown)
          if (person.isCharacter)
            CharacterSquare(
              key: ValueKey('character-${person.id}'),
              character: byId[person.id] ??
                  CharacterRef(
                    id: person.id,
                    name: person.name,
                    imagePath: person.imagePath,
                  ),
              onTap: () => widget.onOpenArtist(person.id),
              onOpenVoice: widget.onOpenArtist,
            )
          else
            ArtistSquare(
              key: ValueKey('artist-${person.id}'),
              artist: person,
              onTap: () => widget.onOpenArtist(person.id),
            ),
      ],
    );
  }
}

/// A word of a heading that narrows what is under it: plain until clicked,
/// coloured while it is in force, underlined under the pointer so it can be
/// found at all.
class _FilterWord extends StatefulWidget {
  const _FilterWord({
    super.key,
    required this.word,
    required this.tooltip,
    required this.active,
    required this.onTap,
  });

  final String word;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_FilterWord> createState() => _FilterWordState();
}

class _FilterWordState extends State<_FilterWord> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        toggled: widget.active,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (over) => setState(() => _hovering = over),
          borderRadius: BorderRadius.circular(4),
          child: Text(
            widget.word,
            style: theme.textTheme.titleMedium?.copyWith(
              color: widget.active ? scheme.primary : null,
              fontWeight: widget.active ? FontWeight.w600 : null,
              decoration: _hovering ? TextDecoration.underline : null,
              decorationColor: widget.active ? scheme.primary : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled horizontal row of squares, absent when there is nothing in it.
class _Row extends StatelessWidget {
  const _Row({required this.title, required this.children});

  final Widget title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 28),
        title,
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
