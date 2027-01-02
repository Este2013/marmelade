import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show QueueSource;
import '../../domain/models/copyright_map.dart';
import '../../domain/models/copyright_parts.dart';
import '../../domain/models/versions.dart';
import '../../widgets/mouse_scrolls_sideways.dart';
import '../../widgets/play_versions_button.dart';
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../widgets/collapsing_header.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/expandable_artwork.dart';
import '../../widgets/map_board.dart' show MapBoardMemory;
import '../../widgets/path_steps.dart' show PathBoardMemory;
import '../../widgets/selection.dart' show MenuAction;
import '../../core/logging/app_log.dart';
import '../edit/picture_section.dart' show imageFilePickerProvider;
import '../../widgets/time_text.dart';
import '../../widgets/title_with_actions.dart';
import '../../widgets/track_list.dart';
import 'bulk_actions.dart';
import 'collection_squares.dart';
import '../../widgets/detail_header_row.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// One franchise: its picture, its characters, the real artists in it, its albums
/// and every song that belongs to it.
///
/// "Belongs to it" is read, not stored per song -- see `v_track_copyrights`: the
/// song's own filing, its album's, or a character credited on it. So the list at
/// the bottom is the whole of it however it got there, and agrees with the count
/// on the grid.
class CopyrightDetailView extends ConsumerStatefulWidget {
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
  ConsumerState<CopyrightDetailView> createState() =>
      _CopyrightDetailViewState();
}

class _CopyrightDetailViewState extends ConsumerState<CopyrightDetailView> {
  /// The stop of the board that is open -- a part of the Path or the Seasons,
  /// a character of the Cast -- by id; null for the board.
  int? _openStop;

  /// Where the page was scrolled to when a stop was opened, to go back to.
  double _boardOffset = 0;
  final _scroll = ScrollController();
  final _board = PathBoardMemory();
  final _map = MapBoardMemory();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _openBoardStop(int id) {
    _boardOffset = _scroll.hasClients ? _scroll.offset : 0;
    setState(() => _openStop = id);
  }

  void _closeBoardStop() {
    if (_openStop == null) return;
    setState(() => _openStop = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_boardOffset.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  /// A stop's right-click menu: open it, play it, and for a part, choose
  /// its picture; for a character, go to their page.
  List<MenuAction> _stopMenu(
    BoardLayout board,
    int id,
    void Function(int index) play,
  ) {
    final cells = board.cellsOf(id) ?? const <int>[];
    final (String? picture, String what) = switch (board) {
      final PathLayout path => (path.node(id)?.imagePath, 'of the place'),
      final SeasonsLayout seasons => (seasons.card(id)?.imagePath, ''),
      final MapLayout map => (
          map.regionOf(id)?.imagePath ?? map.levelOf(id)?.imagePath,
          'of the place',
        ),
      _ => (null, ''),
    };
    final isPart = board is! CastLayout && id != PathLayout.restId;
    final named = what.isEmpty ? '' : ' $what';
    return [
      MenuAction(
        label: tr('Open'),
        icon: Icons.open_in_full,
        onSelected: () => _openBoardStop(id),
      ),
      if (cells.isNotEmpty)
        MenuAction(
          label: board is CastLayout ? tr('Play their songs') : tr('Play from here'),
          icon: Icons.play_arrow,
          onSelected: () => play(cells.first),
        ),
      if (board is CastLayout) ...[
        const MenuAction.separator(),
        MenuAction(
          label: tr('Go to their page'),
          icon: Icons.person_outline,
          onSelected: () => widget.onOpenArtist(id),
        ),
      ],
      if (isPart) ...[
        const MenuAction.separator(),
        MenuAction(
          label: picture == null
              ? tr('Choose a picture{0}...', [named])
              : tr('Change the picture{0}...', [named]),
          icon: Icons.image_outlined,
          onSelected: () => _choosePicture(id),
        ),
        if (picture != null)
          MenuAction(
            label: tr('Remove the picture'),
            icon: Icons.hide_image_outlined,
            onSelected: () =>
                ref.read(editRepositoryProvider).clearPartPicture(id),
          ),
      ],
    ];
  }

  /// A part's picture is kept as it is, wide: no square to choose.
  Future<void> _choosePicture(int partId) async {
    final pickFile = ref.read(imageFilePickerProvider);
    final edits = ref.read(editRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final file = await pickFile();
    if (file == null) return;
    final ok = await edits.setPartPicture(partId, file);
    AppLog.instance.info('place picture set', fields: {
      'part': partId,
      'accepted': ok,
    });
    if (!ok) {
      messenger?.showSnackBar(
        SnackBar(content: Text(tr('That file could not be read as an image.'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Another view chosen closes the stop, so the Path opens on its board.
    ref.listen(copyrightTrackViewProvider, (_, _) {
      if (_openStop != null) setState(() => _openStop = null);
    });
    final copyright = ref.watch(copyrightProvider(widget.copyrightId));

    return copyright.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: tr('Could not load that copyright'),
        message: '$error',
      ),
      data: (card) {
        if (card == null) {
          return EmptyState(
            icon: Icons.copyright_outlined,
            title: tr('That copyright is gone'),
            message: tr('It was deleted. Its characters, albums and songs are still in the library.'),
            action: FilledButton(onPressed: widget.onBack, child: Text(tr('Back'))),
          );
        }
        final tracks = ref.watch(copyrightTracksProvider(widget.copyrightId));
        return tracks.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => EmptyState(
            icon: Icons.error_outline,
            title: tr('Could not load that copyright'),
            message: '$error',
          ),
          data: (items) {
            // Under its parts when it has any and that is the view chosen;
            // the plain list otherwise -- and while the parts are loading,
            // rather than a spinner over a list that is already there.
            final chapters =
                ref.watch(copyrightChaptersProvider(widget.copyrightId)).value ??
                    Chapters.empty;
            // In release order: what Versions and Threads lay out, and the
            // order their songs play in.
            final release =
                ref.watch(copyrightChapterTracksProvider(widget.copyrightId)).value ??
                    items;
            final (groups, members) =
                ref.watch(copyrightVersionsProvider(widget.copyrightId)).value ??
                    (const <VersionGroupRow>[], const <VersionMemberRow>[]);
            final versions = layOutVersions(
              tracks: release,
              groups: groups,
              members: members,
            );
            final threads = threadChapters(
              tracks: release,
              groups: groups,
              members: members,
            );
            final path =
                ref.watch(copyrightPathProvider(widget.copyrightId)).value ??
                    PathLayout.empty;
            final seasons =
                ref.watch(copyrightSeasonsProvider(widget.copyrightId)).value ??
                    SeasonsLayout.empty;
            final cast =
                ref.watch(copyrightCastProvider(widget.copyrightId)).value ??
                    CastLayout.empty;
            final map =
                ref.watch(copyrightMapProvider(widget.copyrightId)).value ??
                    MapLayout.empty;
            // The view chosen, when this franchise has it to offer.
            final view = switch (ref.watch(copyrightTrackViewProvider)) {
              CopyrightTrackView.chapters when !chapters.isEmpty =>
                CopyrightTrackView.chapters,
              CopyrightTrackView.versions when versions.hasVersions =>
                CopyrightTrackView.versions,
              CopyrightTrackView.threads when !threads.isEmpty =>
                CopyrightTrackView.threads,
              CopyrightTrackView.path when !path.isEmpty =>
                CopyrightTrackView.path,
              CopyrightTrackView.seasons when !seasons.isEmpty =>
                CopyrightTrackView.seasons,
              CopyrightTrackView.cast when !cast.isEmpty =>
                CopyrightTrackView.cast,
              CopyrightTrackView.map when !map.isEmpty =>
                CopyrightTrackView.map,
              _ => CopyrightTrackView.tracks,
            };
            final BoardLayout? board = switch (view) {
              CopyrightTrackView.path => path,
              CopyrightTrackView.seasons => seasons,
              CopyrightTrackView.cast => cast,
              CopyrightTrackView.map => map,
              _ => null,
            };
            final shown = switch (view) {
              CopyrightTrackView.chapters => chapters,
              CopyrightTrackView.threads => threads,
              _ => null,
            };
            final listed = switch (view) {
              CopyrightTrackView.versions => release,
              _ when board != null => board.tracks,
              _ => shown?.tracks ?? items,
            };
            // A stop that is no longer on the board leaves the board showing.
            final openStop = board != null &&
                    _openStop != null &&
                    board.cellsOf(_openStop!) != null
                ? _openStop
                : null;
            void playOnBoard(int index) {
              final queue = board!.queueFor(index);
              ref.read(playerProvider.notifier).playAll(
                    [for (final i in queue) board.tracks[i].id],
                    startIndex: queue.indexOf(index),
                    source: QueueSource.copyright,
                    sourceRefId: widget.copyrightId,
                  );
            }
            Widget page = CollapsingHeader(
                  child: TrackList(
                    controller: _scroll,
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
                      CopyrightTrackView.threads => threads.roles,
                      CopyrightTrackView.path ||
                      CopyrightTrackView.seasons ||
                      CopyrightTrackView.cast ||
                      CopyrightTrackView.map =>
                        [
                          for (final r in board!.roles)
                            r == null ? null : partKindLabel(r),
                        ],
                      CopyrightTrackView.tracks => null,
                    },
                    board: board,
                    openStop: openStop,
                    onOpenStop: _openBoardStop,
                    onCloseStop: _closeBoardStop,
                    stopMenuFor: board == null
                        ? null
                        : (id) => _stopMenu(board, id, playOnBoard),
                    pathMemory: _board,
                    mapMemory: _map,
                    versionRows: view == CopyrightTrackView.versions
                        ? versions
                        : null,
                    versionLooks: view == CopyrightTrackView.versions
                        ? ref.watch(versionLooksProvider).value ?? const {}
                        : const {},
                    onOpenAlbum: widget.onOpenAlbum,
                    onOpenArtist: widget.onOpenArtist,
                    onEditTrack: widget.onEditTrack,
                    menuFor: (track) => trackContextMenu(
                      context,
                      ref,
                      track,
                      onOpenAlbum: widget.onOpenAlbum,
                      onOpenArtist: widget.onOpenArtist,
                      onEditTrack: widget.onEditTrack,
                    ),
                    // Headed by release, which is also the play order: the
                    // list is what gets queued.
                    groupByAlbum: view == CopyrightTrackView.tracks &&
                        ref.watch(copyrightTrackSortProvider) ==
                            LibrarySort.albumThenTrack,
                    queueSource: QueueSource.copyright,
                    queueSourceId: widget.copyrightId,
                    header: _Header(
                      copyright: card,
                      tracks: items,
                      queued: listed,
                      views: [
                        if (!chapters.isEmpty) CopyrightTrackView.chapters,
                        if (!seasons.isEmpty) CopyrightTrackView.seasons,
                        if (!cast.isEmpty) CopyrightTrackView.cast,
                        if (versions.hasVersions) CopyrightTrackView.versions,
                        if (!threads.isEmpty) CopyrightTrackView.threads,
                        if (!path.isEmpty) CopyrightTrackView.path,
                        if (!map.isEmpty) CopyrightTrackView.map,
                      ],
                      view: view,
                      choices: versionChoices(release, versions),
                      onEdit: widget.onEditCopyright == null
                          ? null
                          : () => widget.onEditCopyright!(widget.copyrightId),
                      onOpenArtist: widget.onOpenArtist,
                      onOpenAlbum: widget.onOpenAlbum,
                      topInset: widget.topInset,
                    ),
                  ),
                );
            if (openStop != null) {
              // An open stop is a page of its own as far as going back goes:
              // Escape, or the mouse's back button, returns to the board.
              page = Listener(
                onPointerDown: (event) {
                  if (event.buttons & kBackMouseButton != 0) _closeBoardStop();
                },
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape):
                        _closeBoardStop,
                  },
                  child: Focus(autofocus: true, child: page),
                ),
              );
            }
            return Stack(
              children: [
                Positioned.fill(
                  child: ArtworkBackdrop(
                    storedPath: card.imagePath,
                    blur: 90,
                    overlayOpacity: 0.88,
                  ),
                ),
                page,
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
          tooltip: tr('Back'),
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
                    tooltip: tr('Edit this copyright'),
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
    this.choices = const [],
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

  /// What the Play button's chevron offers when the songs have versions:
  /// the originals, or every song in one version.
  final List<VersionChoice> choices;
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
          DetailHeaderRow(
              picture: ExpandableArtwork(
                storedPath: copyright.imagePath,
                size: 168,
                borderRadius: 14,
                owner: PictureOwner.copyright,
                id: copyright.id,
                title: copyright.name,
                fallbackIcon: Icons.copyright,
                heroTag: 'copyright-art-${copyright.id}',
              ),
              details: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TitleWithActions(
                    title: Text(
                      copyright.name,
                      style: detailTitleStyle(context),
                    ),
                    actions: [
                      if (onEdit != null)
                        IconButton(
                          tooltip: tr('Edit this copyright'),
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
                      tr('Also known as {0}', [copyright.aliases.join(', ')]),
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
                      PlayVersionsButton(
                        trackIds: trackIds,
                        choices: choices,
                        source: QueueSource.copyright,
                        sourceRefId: copyright.id,
                      ),
                      OutlinedButton.icon(
                        onPressed: trackIds.isEmpty
                            ? null
                            : () async {
                                await player.playAll(
                                  trackIds,
                                  source: QueueSource.copyright,
                                  sourceRefId: copyright.id,
                                  shuffled: true,
                                );
                              },
                        icon: const Icon(Icons.shuffle),
                        label: Text(tr('Shuffle')),
                      ),
                    ],
                  ),
                ],
              ),
          ),
          if (people.isNotEmpty)
            _PeopleRow(
              people: people,
              characters: characters,
              onOpenArtist: onOpenArtist,
            ),
          if (albums.isNotEmpty)
            _Row(
              title: Text(tr('Albums'), style: theme.textTheme.titleMedium),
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
          LayoutBuilder(
            builder: (context, box) {
              // The heading, the gap after it and the sort button.
              final headingText = TextPainter(
                text: TextSpan(
                  text: tr('All tracks'),
                  style: theme.textTheme.titleMedium,
                ),
                textDirection: TextDirection.ltr,
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              final room = box.maxWidth - headingText.width - 24 -
                  (view == CopyrightTrackView.tracks ? 48 : 0);
              headingText.dispose();
              // A phone has no room for the switch beside the heading, even as
              // icons once there are a few: it goes under it, names and all,
              // and scrolls sideways when it is wider than the screen.
              final phone = isCompact(context);
              final viewSwitch = views.isEmpty
                  ? null
                  : _ViewSwitch(
                      views: views,
                      view: view,
                      compact: !phone &&
                          _ViewSwitch.labelledWidth(context, views) > room,
                      onChanged: (view) => ref
                          .read(copyrightTrackViewProvider.notifier)
                          .set(view),
                    );
              final heading = Row(
            children: [
              Text(tr('All tracks'), style: theme.textTheme.titleMedium),
              const Spacer(),
              if (viewSwitch != null && !phone) ...[
                viewSwitch,
                const SizedBox(width: 4),
              ],
              // Chapters and versions keep their own order; sorting is the
              // list's.
              if (view == CopyrightTrackView.tracks)
                PopupMenuButton<LibrarySort>(
                  tooltip: tr('Sort tracks'),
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
              );
              if (viewSwitch == null || !phone) return heading;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading,
                  const SizedBox(height: 8),
                  MouseScrollsSideways(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: viewSwitch,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// Chapters, Path, Versions, Threads or the plain list, beside the All
/// tracks heading.
///
/// Where the window has no room for their names, the choices are icons only,
/// each still saying what it is in its tooltip.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({
    required this.views,
    required this.view,
    required this.onChanged,
    this.compact = false,
  });

  /// What is on offer besides the list.
  final List<CopyrightTrackView> views;
  final CopyrightTrackView view;
  final ValueChanged<CopyrightTrackView> onChanged;
  final bool compact;

  /// Each view's icon, name and what it does, in the order offered.
  static List<(CopyrightTrackView, IconData, String, String)> get _choices => [
    (CopyrightTrackView.chapters, Icons.account_tree_outlined, tr('Chapters'),
        tr('Under its games, seasons and parts')),
    (CopyrightTrackView.seasons, Icons.live_tv_outlined, tr('Seasons'),
        tr('A card per season and film, its opening and ending first')),
    (CopyrightTrackView.cast, Icons.groups_outlined, tr('Cast'),
        tr('Each character with the songs they sing and the songs about them')),
    (CopyrightTrackView.path, Icons.route_outlined, tr('Path'),
        tr('Along its climb or descent, its forks and side paths')),
    (CopyrightTrackView.map, Icons.map_outlined, tr('Map'),
        tr('Its places on a map, each opening onto the places inside it')),
    (CopyrightTrackView.versions, Icons.layers_outlined, tr('Versions'),
        tr('Each song with its other versions')),
    (CopyrightTrackView.threads, Icons.timeline, tr('Threads'),
        tr('The themes heard through the soundtrack')),
    (CopyrightTrackView.tracks, Icons.view_list_outlined, tr('List'),
        tr('One list, sorted as you choose')),
  ];

  /// How wide the switch is with its names on: icon, gap, name and padding
  /// per choice, as the font in use sets them.
  static double labelledWidth(BuildContext context, List<CopyrightTrackView> views) {
    final style = Theme.of(context).textTheme.labelLarge;
    final scaler = MediaQuery.textScalerOf(context);
    var width = 2.0;
    for (final (value, _, label, _) in _choices) {
      if (value != CopyrightTrackView.tracks && !views.contains(value)) continue;
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      width += painter.width + 18 + 8 + 32;
      painter.dispose();
    }
    return width;
  }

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
        for (final (value, icon, label, tooltip) in _choices)
          if (value == CopyrightTrackView.tracks || views.contains(value))
            ButtonSegment(
              value: value,
              icon: Icon(icon, size: 18, semanticLabel: compact ? label : null),
              label: compact ? null : Text(label),
              tooltip: compact ? '$label: $tooltip' : tooltip,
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
                word: tr('Artists'),
                tooltip: _showing == _People.artists
                    ? tr('Show the characters too')
                    : tr('Show only artists'),
                active: _showing == _People.artists,
                onTap: () => _toggle(_People.artists),
              ),
              Text(' & ', style: style),
              _FilterWord(
                key: const Key('people-characters'),
                word: tr('Characters'),
                tooltip: _showing == _People.characters
                    ? tr('Show the artists too')
                    : tr('Show only characters'),
                active: _showing == _People.characters,
                onTap: () => _toggle(_People.characters),
              ),
            ],
          )
        : Text(hasCharacters ? tr('Characters') : tr('Artists'), style: style);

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
