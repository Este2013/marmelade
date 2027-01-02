import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../data/repositories/library_repository.dart';
import '../data/db/enums.dart' show QueueSource;
import '../domain/models/copyright_map.dart';
import '../domain/models/copyright_parts.dart';
import '../domain/models/versions.dart';
import '../domain/models/library_views.dart';
import '../features/library/version_look_dialog.dart';
import '../features/playlists/playlists_view.dart';
import '../data/db/enums.dart' show HomeItemKind;
import '../features/home/library_draggable.dart';
import 'artwork.dart';
import 'path_steps.dart';
import 'map_board.dart';
import 'song_boards.dart';
import 'selection.dart';
import 'spectrum_bars.dart';
import 'time_text.dart';
import 'version_icons.dart';
import '../core/os/platform_support.dart';
import '../app/screen_size.dart';
import 'favourite_tap.dart';
import 'long_press_menu.dart';
import '../app/read_once.dart';
import '../l10n/tr.dart';

/// A list of tracks, used by the songs view, album pages and artist pages.
///
/// Every artist name in every row is its own tappable target rather than part
/// of a joined string. That is the visible half of the credits model: a track
/// credited to three people offers three links, and none of them is more than
/// one click from that artist's page.
class TrackList extends ConsumerWidget {
  const TrackList({
    super.key,
    required this.tracks,
    this.onOpenArtist,
    this.onOpenAlbum,
    this.showArtwork = true,
    this.showAlbum = true,
    this.showTrackNumbers = false,
    this.groupByAlbum = false,
    this.headings,
    this.roles,
    this.onEditTrack,
    this.padding = const EdgeInsets.fromLTRB(24, 0, 24, 24),
    this.header,
    this.queueSource = QueueSource.user,
    this.queueSourceId,
    this.onRemoveTrack,
    this.removeTooltip = 'Remove',
    this.selectionScope,
    this.menuFor,
    this.versionRows,
    this.versionLooks = const {},
    this.board,
    this.openStop,
    this.onOpenStop,
    this.onCloseStop,
    this.stopMenuFor,
    this.pathMemory,
    this.mapMemory,
    this.controller,
    this.evenRows = false,
  });

  final List<TrackRow> tracks;
  final void Function(int artistId)? onOpenArtist;
  final void Function(int albumId)? onOpenAlbum;
  final bool showArtwork;
  final bool showAlbum;
  final bool showTrackNumbers;

  /// Opens the track editor, when there is somewhere to open it.
  final void Function(int trackId)? onEditTrack;

  /// Breaks the list into a headed section per release.
  ///
  /// Only sensible when [tracks] is already ordered by album -- the headings
  /// mark where the album turns over, they do not sort anything. Pair it with
  /// [LibrarySort.albumThenTrack].
  final bool groupByAlbum;

  /// Headings to put above the tracks at given places -- a franchise's parts.
  /// Takes the place of [groupByAlbum]'s.
  final List<ChapterHeading>? headings;

  /// What each track is where it is listed ("Opening", "Boss", "Music
  /// Box"), aligned with [tracks], shown as given; null where nothing is
  /// said.
  final List<String?>? roles;

  final EdgeInsets padding;

  /// Rendered above the list and scrolled with it.
  final Widget? header;

  final QueueSource queueSource;
  final int? queueSourceId;

  /// Takes a track out of whatever list this is, when that means something.
  ///
  /// Set by a smart playlist, where there is no row to delete: the query put
  /// the track there, so the only way to remove one is to say so explicitly.
  final void Function(int trackId)? onRemoveTrack;

  /// What that removal is called here, since it differs by context.
  final String removeTooltip;

  /// Set to make rows selectable with Ctrl and Shift.
  ///
  /// Left null in a playlist or a queue, where a row's position is part of what
  /// it means and multi-select would need to answer questions -- which of two
  /// copies did you pick? -- that the lists it is used in do not have.
  final SelectionScope? selectionScope;

  /// The right-click menu for a row, built when it opens so it can read the
  /// selection as it is then.
  final List<MenuAction> Function(TrackRow track)? menuFor;

  /// Lays the list out a row per song, its versions beside it (see
  /// [layOutVersions]). [tracks] keep their order, which is still what plays;
  /// [roles] default to the versions' names. Takes the place of [headings]
  /// and [groupByAlbum].
  final VersionRows? versionRows;

  /// How each kind of version looks once folded to a square, by
  /// [versionLookKey].
  final Map<String, VersionLook> versionLooks;

  /// Lays the list out as a board of stops that open into their songs: a
  /// franchise's Path ([buildPath]), its Seasons ([buildSeasons]) or its Cast
  /// ([buildCast]). [tracks] must be the board's own
  /// ([BoardLayout.tracks]), and playing one queues what
  /// [BoardLayout.queueFor] says. Takes the place of [headings],
  /// [versionRows] and [groupByAlbum].
  final BoardLayout? board;

  /// The stop of [board] that is open -- its songs listed, in place of the
  /// board -- by its id (a part's, or a character's for the Cast; -1 for the
  /// songs on no stop); null for the board.
  final int? openStop;
  final void Function(int id)? onOpenStop;
  final VoidCallback? onCloseStop;

  /// A stop's right-click menu, by its id.
  final List<MenuAction> Function(int id)? stopMenuFor;

  /// Where the board was left, kept by the page while a stop is open.
  final PathBoardMemory? pathMemory;
  final MapBoardMemory? mapMemory;
  final ScrollController? controller;

  /// Makes every row as tall as the tallest can be, so that a long list can be
  /// jumped through without laying out all that is in between. For a plain list
  /// of songs only.
  final bool evenRows;

  /// The songs of the stop of [board] that is open, while it is still there.
  List<int>? get _openCells =>
      openStop == null ? null : board?.cellsOf(openStop!);

  /// What a stop shows: its own picture, or else the cover most of its songs
  /// share.
  String? _pictureOf(String? own, List<int> cells) =>
      own ?? commonCover(tracks, cells);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The ids in display order, so Shift-click means between these two rows on
    // screen rather than between by id.
    final order = board == null
        ? [for (final track in tracks) track.id]
        : [for (final i in _openCells ?? const <int>[]) tracks[i].id];
    final currentTrackId =
        ref.watch(playerProvider.select((s) => s.current?.trackId));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));

    final rows = _buildRows();
    final roles = this.roles ?? versionRows?.roles;
    String? roleOf(int index) =>
        roles == null || index >= roles.length ? null : roles[index];

    /// The row menu, and for a version, a way to choose how it looks folded.
    List<MenuAction> Function()? menuOf(int index) {
      final label = versionRows == null ? null : roleOf(index);
      if (menuFor == null && label == null) return null;
      return () => [
            ...?menuFor?.call(tracks[index]),
            if (label != null) ...[
              if (menuFor != null) const MenuAction.separator(),
              MenuAction(
                label: tr('How "{0}" looks when folded', [label]),
                icon: Icons.palette_outlined,
                onSelected: () => chooseVersionLook(context, ref, label),
              ),
            ],
          ];
    }

    Widget tile(int index, {bool alone = false, bool compact = false}) =>
        TrackTile(
          track: tracks[index],
          index: index,
          isCurrent: tracks[index].id == currentTrackId,
          isPlaying: isPlaying,
          // Every track under a heading carries the same cover, so a column
          // of identical thumbnails says nothing. The heading holds the
          // artwork and the rows get their track numbers, which is the
          // information actually missing from a grouped list.
          showArtwork: showArtwork && (!groupByAlbum || alone),
          showAlbum: !compact && showAlbum && (!groupByAlbum || alone),
          compact: compact,
          role: roleOf(index),
          showTrackNumber: showTrackNumbers || (groupByAlbum && !alone),
          onOpenArtist: onOpenArtist,
          onOpenAlbum: onOpenAlbum,
          onEditTrack: onEditTrack,
          onRemove: onRemoveTrack,
          removeTooltip: removeTooltip,
          onPlay: () => _playFrom(ref, index),
          selectionScope: selectionScope,
          order: order,
          menu: menuOf(index),
        );

    final narrow = isCompact(context);
    return ListView.builder(
      controller: controller,
      // Rows bring 10 of their own on each side; the header has to be given
      // it, to line up with them.
      padding: narrow ? padding.copyWith(left: 6, right: 6) : padding,
      // One extra slot for the header, so it scrolls with the content instead
      // of eating vertical space permanently.
      itemCount: rows.length + (header == null ? 0 : 1),
      // The scripts a title can be in are not all equally tall.
      prototypeItem: evenRows
          ? TrackTile(
              track: const TrackRow(id: -1, title: 'Ág漢あ한', credits: [], durationMs: 0),
              index: 0,
              isCurrent: false,
              isPlaying: false,
              onPlay: () {},
            )
          : null,
      itemBuilder: (context, index) {
        if (header != null) {
          if (index == 0) {
            return narrow
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: header,
                  )
                : header!;
          }
          index -= 1;
        }
        final row = rows[index];

        if (row is _PartHeadingRow) {
          return _PartHeading(heading: row.heading, isFirst: index == 0);
        }
        if (row is _BoardRow) {
          bool isCurrent(int index) => tracks[index].id == currentTrackId;
          void play(int index) => _playFrom(ref, index);
          return switch (board!) {
            final PathLayout path => _FadeIn(
                key: const Key('path-board'),
                child: PathBoard(
                  layout: path,
                  pictureOf: (node) => _pictureOf(node.imagePath, node.cells),
                  isCurrent: isCurrent,
                  onOpen: (node) => onOpenStop?.call(node.partId),
                  onPlay: play,
                  menuFor: stopMenuFor == null
                      ? null
                      : (node) => stopMenuFor!(node.partId),
                  memory: pathMemory,
                ),
              ),
            final SeasonsLayout seasons => _FadeIn(
                key: const Key('seasons-view'),
                child: SeasonsBoard(
                  layout: seasons,
                  pictureOf: (card) => _pictureOf(card.imagePath, card.cells),
                  isCurrent: isCurrent,
                  onOpen: (card) => onOpenStop?.call(card.partId),
                  onPlay: play,
                  menuFor: stopMenuFor == null
                      ? null
                      : (card) => stopMenuFor!(card.partId),
                ),
              ),
            final CastLayout cast => _FadeIn(
                key: const Key('cast-view'),
                child: CastBoard(
                  layout: cast,
                  isCurrent: isCurrent,
                  onOpen: (member) => onOpenStop?.call(member.artistId),
                  onPlay: play,
                  menuFor: stopMenuFor == null
                      ? null
                      : (member) => stopMenuFor!(member.artistId),
                ),
              ),
            final MapLayout map => _FadeIn(
                key: const Key('map-view'),
                child: MapBoard(
                  layout: map,
                  pictureOf: (region) => _pictureOf(region.imagePath, region.cells),
                  isCurrent: isCurrent,
                  onOpen: (id) => onOpenStop?.call(id),
                  onPlay: play,
                  menuFor: stopMenuFor == null
                      ? null
                      : (region) => stopMenuFor!(region.partId),
                  memory: mapMemory,
                ),
              ),
            _ => const SizedBox.shrink(),
          };
        }
        if (row is _StopRow) {
          final cells = row.cells;
          void Function()? playIt =
              cells.isEmpty ? null : () => _playFrom(ref, cells.first);
          final header = switch (board!) {
            final PathLayout path => PathStopHeader(
                node: path.node(row.id)!,
                picture: _pictureOf(path.node(row.id)!.imagePath, cells),
                trail: path.trailOf(row.id),
                onBack: () => onCloseStop?.call(),
                onPlay: playIt,
              ),
            final SeasonsLayout seasons => BoardStopHeader(
                backKey: const Key('board-back'),
                backTooltip: tr('Back to the seasons'),
                contextIcon: Icons.live_tv_outlined,
                contextLabel: tr('Seasons'),
                title: seasons.card(row.id)!.name,
                caption: seasonCaption(seasons.card(row.id)!),
                picture: _pictureOf(seasons.card(row.id)!.imagePath, cells),
                fallbackIcon: Icons.live_tv_outlined,
                onBack: () => onCloseStop?.call(),
                onPlay: playIt,
                playLabel: tr('Play'),
              ),
            final CastLayout cast => BoardStopHeader(
                backKey: const Key('board-back'),
                backTooltip: tr('Back to the cast'),
                contextIcon: Icons.groups_outlined,
                contextLabel: tr('Cast'),
                title: cast.member(row.id)!.person.name,
                caption: [
                  castVoices(cast.member(row.id)!),
                  castCounts(cast.member(row.id)!),
                ].where((l) => l.isNotEmpty).join('\n'),
                picture: cast.member(row.id)!.person.imagePath,
                fallbackIcon: Icons.person_outline,
                onBack: () => onCloseStop?.call(),
                onPlay: playIt,
                playLabel: tr('Play'),
                portrait: true,
              ),
            final MapLayout map => BoardStopHeader(
                backKey: const Key('board-back'),
                backTooltip: tr('Back to the map'),
                contextIcon: Icons.map_outlined,
                contextLabel: switch (map.mapHolding(row.id)) {
                  final level? when level.partId != null => tr('Map · {0}', [level.name]),
                  _ => tr('Map'),
                },
                title: row.id == MapLayout.restId
                    ? notOnMapTitle
                    : map.regionOf(row.id)?.name ?? map.levelOf(row.id)?.name ?? '',
                caption: pluralize(cells.length, 'song'),
                picture: _pictureOf(
                  map.regionOf(row.id)?.imagePath ?? map.levelOf(row.id)?.imagePath,
                  cells,
                ),
                fallbackIcon: Icons.map_outlined,
                onBack: () => onCloseStop?.call(),
                onPlay: playIt,
                playLabel: tr('Play'),
              ),
            _ => const SizedBox.shrink(),
          };
          return _FadeIn(
            key: ValueKey('board-open-${row.id}'),
            reveal: true,
            child: header,
          );
        }
        if (row is _HeadingRow) {
          return _AlbumHeading(
            title: row.title,
            albumId: row.albumId,
            trackCount: row.trackCount,
            imagePath: row.imagePath,
            isFirst: index == 0,
            onOpenAlbum: onOpenAlbum,
          );
        }

        if (row is _VersionRowSlot) {
          return VersionLine(
            key: ValueKey('version-row-${tracks[row.cells.first].id}'),
            cells: row.cells,
            tile: (index) => tile(index, compact: true),
            square: (index) {
              final label = roleOf(index) ?? originalLabel;
              return VersionSquare(
                track: tracks[index],
                label: label,
                look: versionLooks[versionLookKey(label)] ?? VersionLook.none,
                isCurrent: tracks[index].id == currentTrackId,
                isPlaying: isPlaying,
                onPlay: () => _playFrom(ref, index),
                menu: menuOf(index),
              );
            },
            more: (hidden) => _MoreVersions(
              entries: [
                for (final index in hidden)
                  MenuAction(
                    label: '${roleOf(index) ?? originalLabel}: ${tracks[index].title}',
                    icon: Icons.play_arrow,
                    onSelected: () => _playFrom(ref, index),
                  ),
              ],
            ),
          );
        }

        final trackRow = row as _TrackRowSlot;
        return tile(trackRow.trackIndex, alone: trackRow.alone);
      },
    );
  }

  /// Flattens the tracks into rows, inserting a heading where the album turns
  /// over.
  ///
  /// Each track slot keeps its index *within the tracks list*, not within the
  /// rows. That index is what play uses, and confusing the two would start
  /// playback on the wrong song by however many headings came before it.
  List<_Row> _buildRows() {
    if (board != null) {
      final cells = _openCells;
      if (cells == null) return const [_BoardRow()];
      return [
        _StopRow(openStop!, cells),
        for (final i in cells) _TrackRowSlot(tracks[i], i),
      ];
    }
    if (versionRows case final layout? when headings == null) {
      return [
        for (final cells in layout.rows)
          if (cells.length == 1)
            _TrackRowSlot(tracks[cells.single], cells.single)
          else
            _VersionRowSlot(cells),
      ];
    }
    if (headings != null) {
      final rows = <_Row>[];
      var next = 0;
      for (final heading in headings!) {
        while (next < heading.start && next < tracks.length) {
          rows.add(_TrackRowSlot(tracks[next], next));
          next++;
        }
        rows.add(_PartHeadingRow(heading));
      }
      for (; next < tracks.length; next++) {
        rows.add(_TrackRowSlot(tracks[next], next));
      }
      return rows;
    }
    if (!groupByAlbum) {
      return [
        for (var i = 0; i < tracks.length; i++) _TrackRowSlot(tracks[i], i),
      ];
    }

    final rows = <_Row>[];
    var start = 0;
    while (start < tracks.length) {
      final albumId = tracks[start].albumId;
      var end = start;
      while (end < tracks.length && tracks[end].albumId == albumId) {
        end += 1;
      }
      // A release with one track on it is a single, and a heading above a
      // single row says the same thing twice at four times the height. An
      // artist with a page full of singles was mostly headings.
      final alone = end - start == 1;
      if (!alone) {
        rows.add(_HeadingRow(
          title: tracks[start].albumTitle ?? tr('Not part of an album'),
          albumId: albumId,
          trackCount: end - start,
          imagePath: tracks[start].imagePath,
        ));
      }
      for (var i = start; i < end; i++) {
        rows.add(_TrackRowSlot(tracks[i], i, alone: alone));
      }
      start = end;
    }
    return rows;
  }

  /// Plays from [index], queueing the whole visible list.
  ///
  /// Queueing what is on screen matches the expectation that double-clicking a
  /// song in a list plays that list, not just that song.
  Future<void> _playFrom(WidgetRef ref, int index) async {
    // A board queues what it says: the whole Path from here, or only this
    // character's songs.
    final queue = board?.queueFor(index);
    await ref.read(playerProvider.notifier).playAll(
          queue == null
              ? tracks.map((t) => t.id).toList()
              : [for (final i in queue) tracks[i].id],
          startIndex: queue == null ? index : queue.indexOf(index),
          source: queueSource,
          sourceRefId: queueSourceId,
        );
  }
}

/// One slot in a [TrackList].
sealed class _Row {
  const _Row();
}

class _HeadingRow extends _Row {
  const _HeadingRow({
    required this.title,
    required this.trackCount,
    this.albumId,
    this.imagePath,
  });

  final String title;
  final int? albumId;
  final int trackCount;
  final String? imagePath;
}

class _PartHeadingRow extends _Row {
  const _PartHeadingRow(this.heading);

  final ChapterHeading heading;
}

/// The board: the Path's places, the Seasons' cards, the Cast.
class _BoardRow extends _Row {
  const _BoardRow();
}

/// The head of an open stop of the board; its songs follow.
class _StopRow extends _Row {
  const _StopRow(this.id, this.cells);

  final int id;
  final List<int> cells;
}

/// Fades its child in once, when it first appears: the Path's board and an
/// open stop taking each other's place. A fade only -- nothing that moves it
/// (see the accessibility-bridge notes on transforms).
class _FadeIn extends StatefulWidget {
  const _FadeIn({super.key, required this.child, this.reveal = false});

  final Widget child;

  /// Scrolls it into sight when it appears above the top of the list: an
  /// open stop's head, opened from far down the board.
  final bool reveal;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..forward();

  @override
  void initState() {
    super.initState();
    if (!widget.reveal) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _controller, child: widget.child);
}

/// A song and its versions, sharing one line.
class _VersionRowSlot extends _Row {
  const _VersionRowSlot(this.cells);

  /// Indexes into the tracks list, the original first.
  final List<int> cells;
}

class _TrackRowSlot extends _Row {
  const _TrackRowSlot(this.track, this.trackIndex, {this.alone = false});

  final TrackRow track;

  /// Index into the tracks list, which is what play uses.
  final int trackIndex;

  /// The only track of its release, so it has no heading above it.
  ///
  /// It carries what the heading would have: its own cover and the album name,
  /// rather than a track number that can only ever read "1".
  final bool alone;
}

/// Names the release a run of tracks belongs to.
class _AlbumHeading extends StatelessWidget {
  const _AlbumHeading({
    required this.title,
    required this.trackCount,
    required this.isFirst,
    this.albumId,
    this.imagePath,
    this.onOpenAlbum,
  });

  final String title;
  final int? albumId;
  final int trackCount;
  final String? imagePath;
  final bool isFirst;
  final void Function(int albumId)? onOpenAlbum;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tappable = albumId != null && onOpenAlbum != null;

    return Padding(
      padding: EdgeInsets.only(top: isFirst ? 8 : 28, bottom: 8),
      child: Row(
        children: [
          Artwork(
            storedPath: imagePath,
            size: 36,
            borderRadius: 5,
            fallbackSeed: title,
          ),
          const SizedBox(width: 12),
          Flexible(
            child: InkWell(
              onTap: tappable ? () => onOpenAlbum!(albumId!) : null,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: tappable ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            pluralize(trackCount, 'track'),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Divider(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// Names a part of a franchise -- a game, a season, an act -- over its songs.
///
/// The top level reads as a section; a part inside another is smaller and set
/// in, so the tree shows without drawing one.
class _PartHeading extends StatelessWidget {
  const _PartHeading({required this.heading, required this.isFirst});

  final ChapterHeading heading;
  final bool isFirst;

  static IconData iconFor(String? kind) =>
      _iconFor(kind?.trim().replaceAll(' ', '-'));

  static IconData _iconFor(String? kind) => switch (kind) {
        'game' => Icons.sports_esports_outlined,
        'dlc' => Icons.extension_outlined,
        'season' || 'series' => Icons.live_tv_outlined,
        'movie' || 'film' => Icons.movie_outlined,
        'act' || 'chapter' || 'campaign' => Icons.auto_stories_outlined,
        'region' || 'area' || 'sub-area' || 'zone' || 'realm' || 'hub' =>
          Icons.place_outlined,
        'floor' || 'level' || 'secret-floor' || 'tier' || 'chamber' =>
          Icons.stairs_outlined,
        'collection' || 'album' || 'volume' => Icons.library_music_outlined,
        'mode' => Icons.tune,
        threadHeadingKind => Icons.timeline,
        null => Icons.more_horiz,
        _ => Icons.bookmark_border,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final top = heading.depth == 0;
    final placed = heading.partId != null;
    final caption = [
      if (placed &&
          heading.kind != null &&
          heading.kind != 'part' &&
          heading.kind != threadHeadingKind)
        partKindLabel(heading.kind!),
      if (heading.releaseDate != null) heading.releaseDate!,
      pluralize(heading.trackCount, 'track'),
    ].join(' \u00b7 ');

    return Padding(
      padding: EdgeInsets.only(
        left: 16.0 * heading.depth,
        top: isFirst ? 8 : (top ? 32 : 16),
        bottom: 6,
      ),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Icon(
              iconFor(placed ? heading.kind : null),
              size: top ? 20 : 17,
              color: placed ? scheme.primary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                heading.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (top
                        ? theme.textTheme.titleMedium
                        : theme.textTheme.titleSmall)
                    ?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: placed ? null : scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              caption,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Divider(
                color: scheme.outlineVariant
                    .withValues(alpha: top ? 0.5 : 0.3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row in a [TrackList].
class TrackTile extends ConsumerStatefulWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.index,
    required this.isCurrent,
    required this.isPlaying,
    required this.onPlay,
    this.showArtwork = true,
    this.showAlbum = true,
    this.showTrackNumber = false,
    this.compact = false,
    this.role,
    this.onOpenArtist,
    this.onOpenAlbum,
    this.onEditTrack,
    this.onRemove,
    this.removeTooltip = 'Remove',
    this.selectionScope,
    this.order = const [],
    this.menu,
  });

  final TrackRow track;
  final int index;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback onPlay;
  final bool showArtwork;
  final bool showAlbum;
  final bool showTrackNumber;

  /// Sharing a line with its versions: no album column and no hover
  /// actions, which would leave a third of a line no room for the title.
  final bool compact;

  /// What the track is where it is listed: "opening", "boss". Shown as a
  /// label after the title.
  final String? role;
  final void Function(int artistId)? onOpenArtist;
  final void Function(int albumId)? onOpenAlbum;
  final void Function(int trackId)? onEditTrack;

  /// Takes this track out of the list it is in. See [TrackList.onRemoveTrack].
  final void Function(int trackId)? onRemove;
  final String removeTooltip;

  final SelectionScope? selectionScope;
  final List<int> order;
  final List<MenuAction> Function()? menu;

  @override
  ConsumerState<TrackTile> createState() => _TrackTileState();
}

class _TrackTileState extends ConsumerState<TrackTile> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final track = widget.track;

    final scope = widget.selectionScope;
    final selected = scope == null
        ? false
        : ref.watch(
            selectionProvider(scope).select((s) => s.contains(track.id)),
          );

    final menu = widget.menu;
    void openMenu(Offset at) => scope == null
        ? showItemMenu(context, at, menu!())
        : openSelectableMenu(context, ref, scope, track.id, at, menu!);
    final narrow = isCompact(context);
    // Row actions appear on hover, so a long list stays quiet. Nothing hovers
    // under a finger: the row's menu holds the same actions there, behind the
    // button at its end. So it does in a small window, where the room kept for
    // them would leave none for the title.
    final inMenu = menu != null && (isTouch || narrow);
    final rowActions =
        !widget.compact && !inMenu && (!isTouch || !narrow);

    void tap() {
      // Ctrl and Shift select; a plain click plays, as it always has.
      if (scope == null || applyClick(ref, scope, track.id, widget.order)) {
        if (track.isAway) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(tr('"{0}" is not on this device. Get it back from Nearby devices.', [track.title]))));
          return;
        }
        widget.onPlay();
      }
    }

    return LibraryDraggable(
      kind: HomeItemKind.track,
      refId: track.id,
      title: track.title,
      child: LongPressMenu(
      onMenu: menu == null ? null : openMenu,
      child: MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Material(
        // Selection outranks both the playing row and hover: it is the thing
        // the next action will act on, so it has to be the thing that stands
        // out.
        color: selected
            ? scheme.primary.withValues(alpha: 0.18)
            : widget.isCurrent
                ? scheme.primaryContainer.withValues(alpha: 0.35)
                : (_hovering
                    ? scheme.surfaceContainerHighest
                    : Colors.transparent),
        borderRadius: BorderRadius.circular(8),
        child: FavouriteTap(
          trackId: track.id,
          isFavourite: track.isFavorite,
          isCurrent: widget.isCurrent,
          coverWidth: _padding + _leadingWidth + _gap / 2,
          onTap: tap,
          enabled: scope == null
              ? null
              : () => ref.read(selectionProvider(scope)).isEmpty,
          builder: (onTapDown, onTap) => InkWell(
          borderRadius: BorderRadius.circular(8),
          onTapDown: onTapDown,
          onTap: onTap,
          onSecondaryTapUp: menu == null
              ? null
              : (details) => openMenu(details.globalPosition),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _padding, vertical: 7),
            child: Row(
              children: [
                _leading(scheme),
                const SizedBox(width: _gap),
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: widget.isCurrent
                                    ? scheme.primary
                                    : (track.isAway ? scheme.onSurfaceVariant : null),
                                fontWeight: widget.isCurrent
                                    ? FontWeight.w600
                                    : null,
                              ),
                            ),
                          ),
                          if (widget.role != null &&
                              widget.role!.trim().isNotEmpty) ...[
                            const SizedBox(width: 8),
                            _RoleLabel(role: widget.role!),
                          ],
                          if (track.lossless) ...[
                            const SizedBox(width: 8),
                            _Chip(label: 'FLAC', scheme: scheme),
                          ],
                          // With a mouse the heart is one of the row actions.
                          if ((isTouch || narrow) && !rowActions && track.isFavorite) ...[
                            const SizedBox(width: 8),
                            Icon(
                              Icons.favorite,
                              size: 14,
                              color: scheme.primary,
                              semanticLabel: tr('Favourited'),
                            ),
                          ],
                          if (track.isAway) ...[
                            const SizedBox(width: 8),
                            Tooltip(
                              message: tr('Not on this device'),
                              child: Icon(
                                Icons.devices_other,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                                semanticLabel: tr('Not on this device'),
                              ),
                            ),
                          ],
                          if (track.isMissing) ...[
                            const SizedBox(width: 8),
                            Tooltip(
                              message: tr('The file for this track is missing'),
                              child: Icon(
                                Icons.link_off,
                                size: 15,
                                color: scheme.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      _CreditLine(
                        track: track,
                        onOpenArtist: widget.onOpenArtist,
                      ),
                    ],
                  ),
                ),
                // A phone has room for the title and little else; the album is
                // in the menu.
                if (widget.showAlbum && track.albumTitle != null && !narrow)
                  Expanded(
                    flex: 3,
                    child: _LinkText(
                      text: track.albumTitle!,
                      onTap: track.albumId == null
                          ? null
                          : () => widget.onOpenAlbum?.call(track.albumId!),
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                const SizedBox(width: 12),
                if (rowActions) ...[
                  AnimatedOpacity(
                    opacity: _hovering || isTouch ? 1 : 0,
                    duration: const Duration(milliseconds: 120),
                    // See the note in albums_view: dropping semantics at zero
                    // opacity churns the accessibility tree on every hover.
                    alwaysIncludeSemantics: true,
                    child: _RowActions(
                      track: track,
                      onEdit: widget.onEditTrack,
                      onRemove: widget.onRemove,
                      removeTooltip: widget.removeTooltip,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  formatDuration(track.duration),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (inMenu && !widget.compact)
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: tr('More'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final box = context.findRenderObject()! as RenderBox;
                        openMenu(box.localToGlobal(box.size.center(Offset.zero)));
                      },
                      icon: Icon(
                        Icons.more_vert,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      ),
      ),
      ),
    );
  }

  static const _padding = 10.0;
  static const _gap = 12.0;
  double get _leadingWidth => widget.showArtwork ? 40 : 24;

  /// Artwork, a track number, or the playing indicator.
  Widget _leading(ColorScheme scheme) {
    if (widget.isCurrent) {
      return SizedBox(
        width: _leadingWidth,
        child: Center(
          child: PlayingIndicator(isPlaying: widget.isPlaying),
        ),
      );
    }
    if (widget.showArtwork) {
      return Artwork(
        storedPath: widget.track.imagePath,
        size: 40,
        borderRadius: 5,
        fallbackSeed: widget.track.albumTitle ?? widget.track.title,
        fallbackIcon: Icons.music_note_outlined,
      );
    }
    if (widget.showTrackNumber) {
      return SizedBox(
        width: 24,
        child: Text(
          '${widget.track.trackNo ?? widget.index + 1}',
          textAlign: TextAlign.end,
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
    }
    return const SizedBox(width: 24);
  }
}

/// The artist line, with each name individually tappable.
class _CreditLine extends StatelessWidget {
  const _CreditLine({required this.track, required this.onOpenArtist});

  final TrackRow track;
  final void Function(int artistId)? onOpenArtist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    if (track.credits.isEmpty) {
      return Text(tr('Unknown artist'), style: style);
    }

    final mains = track.mainCredits;
    final featured = track.featuredCredits;

    return DefaultTextStyle.merge(
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (var i = 0; i < mains.length; i++) ...[
            if (i > 0) const Text(', '),
            _LinkText(
              text: mains[i].name,
              onTap: () => onOpenArtist?.call(mains[i].artistId),
              style: style,
            ),
          ],
          if (featured.isNotEmpty) ...[
            Text(tr('  feat. ')),
            for (var i = 0; i < featured.length; i++) ...[
              if (i > 0) const Text(', '),
              _LinkText(
                text: featured[i].name,
                onTap: () => onOpenArtist?.call(featured[i].artistId),
                style: style,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Text that underlines on hover and reports a click.
class _LinkText extends StatefulWidget {
  const _LinkText({required this.text, this.onTap, this.style});

  final String text;
  final VoidCallback? onTap;
  final TextStyle? style;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (widget.style ?? const TextStyle()).copyWith(
            decoration: enabled && _hovering
                ? TextDecoration.underline
                : TextDecoration.none,
            color: enabled && _hovering
                ? Theme.of(context).colorScheme.onSurface
                : null,
          ),
        ),
      ),
    );
  }
}

/// Per-row actions: favourite, queue, more.
/// The buttons at the end of a row.
///
/// Always live, never disabled between hovers. Turning a button from disabled
/// to enabled rewrites its semantics node, and the Windows accessibility
/// bridge treats that as the node leaving and a new one arriving: hovering
/// twenty rows threw 85 "Failed to update ui::AXTree" errors, and not doing it
/// throws one. Nothing is lost -- reaching these with a mouse means hovering
/// the row, which is what makes them visible in the first place, and a screen
/// reader should be able to use them without hovering anything.
class _RowActions extends ConsumerWidget {
  const _RowActions({
    required this.track,
    this.onEdit,
    this.onRemove,
    this.removeTooltip = 'Remove',
  });

  final TrackRow track;
  final void Function(int trackId)? onEdit;
  final void Function(int trackId)? onRemove;
  final String removeTooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    final db = ref.watch(databaseProvider);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onEdit != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: tr('Edit this track'),
            onPressed: () => onEdit!(track.id),
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: favouriteLabel(track.isFavorite),
          onPressed: () => LibraryRepository(db)
              .setFavourite(FavouriteKind.track, track.id, !track.isFavorite),
          icon: Icon(
            favouriteIcon(track.isFavorite),
            size: 18,
            color: track.isFavorite
                ? Theme.of(context).colorScheme.primary
                : null,
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: tr('Play next'),
          onPressed: () => player.playNext([track.id]),
          icon: const Icon(Icons.playlist_play, size: 19),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: tr('Add to queue'),
          onPressed: () => player.addToQueue([track.id]),
          icon: const Icon(Icons.playlist_add, size: 19),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: tr('Add to a playlist'),
          onPressed: () => showAddToPlaylist(context, ref, [track.id]),
          icon: const Icon(Icons.library_add_outlined, size: 18),
        ),
        if (onRemove != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: tr(removeTooltip),
            onPressed: () => onRemove!(track.id),
            icon: const Icon(Icons.block_outlined, size: 18),
          ),
      ],
    );
  }
}

/// Offers the playlists, and adds [trackIds] to the chosen one.
///
/// Also offers making a new playlist, because the first time anyone reaches for
/// this there will not be one yet.
Future<void> showAddToPlaylist(
  BuildContext context,
  WidgetRef ref,
  List<int> trackIds,
) async {
  final playlists = await readOnce(ref, playlistsProvider);
  if (!context.mounted) return;

  final chosen = await showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(
        trackIds.length == 1
            ? tr('Add to a playlist')
            : tr('Add {0} to a playlist', [pluralize(trackIds.length, 'track')]),
      ),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.of(context).pop(-1),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Icon(Icons.add, size: 18),
                SizedBox(width: 12),
                Text(tr('New playlist...')),
              ],
            ),
          ),
        ),
        if (playlists.isNotEmpty) const Divider(),
        for (final playlist in playlists)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(playlist.id),
            child: Padding(
              // Indented by depth, so a nested playlist is recognisable here
              // as the same thing it is in the playlists view.
              padding: EdgeInsets.only(
                left: playlist.depth * 20.0,
                top: 6,
                bottom: 6,
              ),
              child: Text(
                '${playlist.name} · '
                '${pluralize(playlist.trackCount, 'track')}',
              ),
            ),
          ),
      ],
    ),
  );
  if (chosen == null || !context.mounted) return;

  var target = chosen;
  if (target == -1) {
    final created = await createPlaylist(context, ref);
    if (created == null) return;
    target = created;
  }

  await ref.read(playlistRepositoryProvider).addTracks(target, trackIds);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(tr('Added {0}', [pluralize(trackIds.length, 'track')])),
      duration: const Duration(seconds: 2),
    ),
  );
}

/// What a song is in its part, as a small tinted label.
class _RoleLabel extends StatelessWidget {
  const _RoleLabel({required this.role});

  final String role;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        color: scheme.secondaryContainer.withValues(alpha: 0.8),
      ),
      child: Text(
        role,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: scheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

/// A small outlined label, for format badges.
class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.scheme});

  final String label;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          letterSpacing: 0.4,
          fontWeight: FontWeight.w600,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// A song and its versions on one line, the original first.
///
/// With room, each is a row of its own, the line shared equally. Without, the
/// original keeps [minOriginal] and the others fold into squares beside it --
/// as many as fit, the last one opening a menu of the rest.
class VersionLine extends StatelessWidget {
  const VersionLine({
    super.key,
    required this.cells,
    required this.tile,
    required this.square,
    required this.more,
  });

  /// Indexes into the list's tracks, the original first.
  final List<int> cells;
  final Widget Function(int index) tile;
  final Widget Function(int index) square;
  final Widget Function(List<int> hidden) more;

  /// Narrower than this, a shared row has no room for a title.
  static const minCell = 240.0;

  /// What the original always keeps when the others fold.
  static const minOriginal = 300.0;
  static const squareSide = 52.0;
  static const gap = 6.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final n = cells.length;
        if (n * minCell + (n - 1) * gap <= width) {
          return Row(
            children: [
              for (final (i, index) in cells.indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                Expanded(child: tile(index)),
              ],
            ],
          );
        }

        final rest = cells.sublist(1);
        final fit = ((width - minOriginal) / (squareSide + gap)).floor();
        final folded = <Widget>[
          if (fit >= rest.length)
            for (final index in rest) square(index)
          else if (fit == 1)
            more(rest)
          else if (fit > 1) ...[
            for (final index in rest.take(fit - 1)) square(index),
            more(rest.sublist(fit - 1)),
          ],
        ];
        return Row(
          children: [
            Expanded(child: tile(cells.first)),
            for (final widget in folded) ...[
              const SizedBox(width: gap),
              SizedBox.square(dimension: squareSide, child: widget),
            ],
          ],
        );
      },
    );
  }
}

/// One version folded to a square: its look, the playing indicator while it
/// plays, its name and title on hover.
class VersionSquare extends ConsumerStatefulWidget {
  const VersionSquare({
    super.key,
    required this.track,
    required this.label,
    required this.look,
    required this.isCurrent,
    required this.isPlaying,
    required this.onPlay,
    this.menu,
  });

  final TrackRow track;

  /// Which version it is: "Instrumental".
  final String label;
  final VersionLook look;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback onPlay;
  final List<MenuAction> Function()? menu;

  @override
  ConsumerState<VersionSquare> createState() => _VersionSquareState();
}

class _VersionSquareState extends ConsumerState<VersionSquare> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final track = widget.track;
    final look = widget.look;

    final Widget face;
    if (widget.isCurrent) {
      face = PlayingIndicator(isPlaying: widget.isPlaying);
    } else if (look.picture != null) {
      final artistId = track.mainCredits.firstOrNull?.artistId;
      final path = look.picture == lookFromArtist
          ? (artistId == null
              ? null
              : ref.watch(artistByIdProvider(artistId)).value?.imagePath)
          : track.imagePath;
      face = Artwork(
        storedPath: path,
        size: VersionLine.squareSide - 8,
        borderRadius: 6,
        fallbackSeed: widget.label,
        fallbackIcon: Icons.layers_outlined,
      );
    } else if (versionIcon(look.icon) case final icon?) {
      face = Icon(icon, size: 22, color: scheme.onSurfaceVariant);
    } else {
      face = Text(
        versionInitials(widget.label),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: scheme.onSurfaceVariant,
        ),
      );
    }

    return Tooltip(
      message: '${widget.label}: ${track.title}',
      // Its long press would beat the menu's.
      triggerMode: isTouch ? TooltipTriggerMode.manual : null,
      child: LongPressMenu(
      onMenu: widget.menu == null
          ? null
          : (at) => showItemMenu(context, at, widget.menu!()),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: Material(
          color: widget.isCurrent
              ? scheme.primaryContainer.withValues(alpha: 0.35)
              : _hovering
                  ? scheme.surfaceContainerHighest
                  : scheme.surfaceContainerHigh.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onPlay,
            onSecondaryTapUp: widget.menu == null
                ? null
                : (details) => showItemMenu(
                      context,
                      details.globalPosition,
                      widget.menu!(),
                    ),
            child: Center(child: face),
          ),
        ),
      ),
      ),
    );
  }
}

/// The last square when not every version fits: how many more, and a menu
/// to play one of them.
class _MoreVersions extends StatelessWidget {
  const _MoreVersions({required this.entries});

  final List<MenuAction> entries;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tr('{0} more versions', [entries.length]),
      child: Material(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTapUp: (details) => showItemMenu(context, details.globalPosition, entries),
          onTap: () {},
          child: Center(
            child: Text(
              '+${entries.length}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
