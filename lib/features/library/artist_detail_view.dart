import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import 'artists_view.dart' show setArtistsHidden;
import '../../data/db/enums.dart' show QueueSource;
import '../../data/repositories/edit_repository.dart' show LinkRow;
import '../../data/repositories/tag_repository.dart' show AttachedTag, TagTarget;
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../widgets/collapsing_header.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/expandable_artwork.dart';
import '../../widgets/time_text.dart';
import '../../widgets/title_with_actions.dart';
import '../../widgets/track_list.dart';
import 'bulk_actions.dart';
import '../edit/artist_links_dialog.dart';
import '../edit/link_icon_button.dart';
import '../tags/tag_line.dart';
import 'relation_chips.dart';
import 'roles_strip.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/detail_header_row.dart';
import '../../l10n/tr.dart';

/// One artist: their portrait, their releases, and everything they appear on.
///
/// "Everything they appear on" is the point. Because credits are rows rather
/// than a string on the track, a guest appearance shows up here without the UI
/// doing anything special.
class ArtistDetailView extends ConsumerWidget {
  const ArtistDetailView({super.key, required this.artistId, required this.onOpenAlbum, required this.onOpenArtist, this.onEditArtist, this.onEditTrack, this.onOpenTag, this.onOpenCopyright, this.topInset = 0});

  final int artistId;
  final void Function(int albumId) onOpenAlbum;
  final void Function(int artistId) onOpenArtist;
  final void Function(int artistId)? onEditArtist;
  final void Function(int trackId)? onEditTrack;

  /// Opens a tag's page, when there is somewhere to open it.
  final void Function(int tagId)? onOpenTag;

  /// Opens a franchise's page: from a character's "From" chip, and from the
  /// franchise named on a role.
  final void Function(int copyrightId)? onOpenCopyright;

  /// Space to leave clear at the top for the window's caption strip.
  ///
  /// The blurred backdrop bleeds all the way to the top of the window now
  /// that its own back/edit row lives in the strip (see [ArtistDetailChrome]
  /// and [AppShell]), so without this the name and Play/Shuffle row would
  /// start underneath the window buttons.
  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(artistTracksProvider(artistId));
    final albums = ref.watch(artistAlbumsProvider(artistId));
    final artist = ref.watch(artistByIdProvider(artistId)).value;
    // The characters this artist plays, and -- when the artist is itself a
    // character -- who plays them and where they are from.
    final roles = ref.watch(artistRolesProvider(artistId)).value ?? const <CharacterRef>[];
    // The songs about them, which are not theirs: a row of their own.
    final themes = ref.watch(artistThemesProvider(artistId)).value ?? const <TrackRow>[];
    final character = ref.watch(characterProvider(artistId)).value;
    // Group membership, from whichever side this artist is on: a group's
    // members, and the groups a member is in.
    final members = ref.watch(artistMembersProvider(artistId)).value ?? const <MemberRef>[];
    final groups = ref.watch(artistGroupsProvider(artistId)).value ?? const <MemberRef>[];

    return tracks.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(icon: Icons.error_outline, title: tr('Could not load that artist'), message: '$error'),
      data: (items) => Stack(
        children: [
          Positioned.fill(child: ArtworkBackdrop(storedPath: artist?.imagePath, blur: 90, overlayOpacity: 0.88)),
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
            // Headed sections per release, which is also the play order: the
            // list is what gets queued, so scattering an album's running order
            // scatters playback too.
            groupByAlbum: ref.watch(artistTrackSortProvider) == LibrarySort.albumThenTrack,
            queueSource: QueueSource.artist,
            queueSourceId: artistId,
            header: _ArtistHeader(
              artist: artist,
              albums: albums.value ?? const [],
              tracks: items,
              roles: roles,
              themes: themes,
              character: character,
              members: members,
              groups: groups,
              onOpenAlbum: onOpenAlbum,
              onOpenArtist: onOpenArtist,
              onOpenCopyright: onOpenCopyright,
              onEdit: onEditArtist == null ? null : () => onEditArtist!(artistId),
              onOpenTag: onOpenTag,
              topInset: topInset,
            ),
          ),
          ),
        ],
      ),
    );
  }
}

/// An artist page's way back, in the window's title bar.
///
/// Only Back. Editing the artist and editing their links used to sit here
/// too, but an action on the artist belongs next to the artist's name, not up
/// among the window buttons -- see [TitleWithActions]. Back stays because it
/// is about the page rather than the artist, and because it has to be
/// reachable after the header has scrolled away.
class ArtistDetailChrome extends ConsumerWidget {
  const ArtistDetailChrome({
    super.key,
    required this.artistId,
    required this.onBack,
    this.onEdit,
  });

  final int artistId;
  final VoidCallback onBack;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artist = ref.watch(artistByIdProvider(artistId)).value;
    // Taken over from the page once its own title row has scrolled away.
    final collapsed = ref.watch(detailHeaderCollapsedProvider) && artist != null;

    return Row(
      children: [
        IconButton(tooltip: tr('Back'), onPressed: onBack, icon: const Icon(Icons.arrow_back)),
        if (collapsed) ...[
          Expanded(
            child: CollapsedTitle(
              leading: ClipOval(
                child: Artwork(
                  storedPath: artist.imagePath,
                  size: 26,
                  borderRadius: 13,
                  fallbackSeed: artist.name,
                  fallbackIcon: artist.isCharacter ? Icons.theater_comedy_outlined : Icons.person_outline,
                ),
              ),
              title: artist.name,
              actions: [
                if (onEdit != null)
                  IconButton(
                    tooltip: tr('Edit this artist'),
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
          ),
          CollapsedTransport(
            trackIds: [
              for (final track
                  in ref.watch(artistTracksProvider(artistId)).value ?? const [])
                track.id,
            ],
            source: QueueSource.artist,
            sourceRefId: artistId,
          ),
          const SizedBox(width: 4),
        ],
      ],
    );
  }
}

class _ArtistHeader extends ConsumerWidget {
  const _ArtistHeader({this.onEdit, required this.artist, required this.albums, required this.tracks, required this.onOpenAlbum, this.onOpenArtist, this.onOpenCopyright, this.roles = const [], this.themes = const [], this.character, this.members = const [], this.groups = const [], this.onOpenTag, this.topInset = 0});

  final ArtistCard? artist;
  final List<AlbumCard> albums;
  final List<TrackRow> tracks;

  /// The characters this artist plays, for the row above the songs.
  final List<CharacterRef> roles;

  /// The songs about them ("theme of"), for a row of their own.
  final List<TrackRow> themes;

  /// This artist as a character -- their voices and franchise -- or null when
  /// they are not one.
  final CharacterRef? character;

  /// A group's members, for the row above the songs.
  final List<MemberRef> members;

  /// The groups this artist is in, as chips beside the tags.
  final List<MemberRef> groups;
  final void Function(int artistId)? onOpenArtist;
  final void Function(int copyrightId)? onOpenCopyright;

  /// Opens the artist editor. Also gates whether the links dialog is offered,
  /// since both are "edit this artist" and a page that cannot do one has no
  /// business offering the other.
  final VoidCallback? onEdit;

  final void Function(int albumId) onOpenAlbum;
  final void Function(int tagId)? onOpenTag;
  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final player = ref.read(playerProvider.notifier);
    final trackIds = tracks.map((t) => t.id).toList();
    final links = artist == null ? const <LinkRow>[] : ref.watch(artistLinksProvider(artist!.id)).value ?? const [];
    // Watched here as well as inside the TagLine, because the header has to
    // decide whether there is a line to show at all -- and Riverpod hands
    // both readers the same cached list.
    final tags = artist == null
        ? const <AttachedTag>[]
        : ref.watch(attachedTagsProvider((target: TagTarget.artist, id: artist!.id))).value ?? const [];
    final canEdit = artist != null && onEdit != null;

    // What a character adds to the line of tags: who plays them, and where they
    // are from. Chips like the tags, because they are the same kind of fact --
    // small, about what this is -- and they link on to the other page.
    final voices = character?.voices ?? const <ArtistRef>[];
    final franchise = character?.copyrightName;
    final relations = <Widget>[
      for (final voice in voices) VoicedByChip(artist: voice, onTap: onOpenArtist == null ? null : () => onOpenArtist!(voice.id)),
      for (final group in groups) MemberOfChip(group: group, onTap: onOpenArtist == null ? null : () => onOpenArtist!(group.id)),
      if (franchise != null)
        CopyrightChip(
          name: franchise,
          onTap: onOpenCopyright == null || character?.copyrightId == null ? null : () => onOpenCopyright!(character!.copyrightId!),
        ),
    ];

    return Padding(
      padding: EdgeInsets.only(top: topInset + 20, bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DetailHeaderRow(
              // Not clipped to a circle any more: the hover button sits in
              // the corner, and a clip would cut it in half.
              picture: ExpandableArtwork(
                storedPath: artist?.imagePath,
                size: 168,
                borderRadius: 999,
                owner: PictureOwner.artist,
                id: artist?.id ?? 0,
                title: artist?.name ?? tr('Artist'),
                fallbackIcon: (artist?.isGroup ?? false)
                    ? Icons.groups_outlined
                    : (artist?.isCharacter ?? false)
                        ? Icons.theater_comedy_outlined
                        : Icons.person_outline,
                heroTag: artist == null ? null : 'artist-art-${artist!.id}',
                editable: artist != null,
                // Their own pages usually show a photo of them, so the
                // picker can offer to fetch one instead of sending someone
                // off to find a file and save it first.
                pickFromLinks: links,
              ),
              details: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (artist?.isGroup ?? false)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('GROUP', style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 1.4, color: theme.colorScheme.primary)),
                    ),
                  if (artist?.isCharacter ?? false)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('CHARACTER', style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 1.4, color: theme.colorScheme.primary)),
                    ),
                  TitleWithActions(
                    title: Text(artist?.name ?? tr('Unknown artist'), style: detailTitleStyle(context)),
                    actions: [
                      if (canEdit)
                        IconButton(
                          tooltip: tr('Edit this artist'),
                          onPressed: onEdit,
                          icon: const Icon(Icons.edit_outlined),
                          iconSize: 20,
                        ),
                      if (canEdit)
                        IconButton(
                          // The links themselves are in the tag line now, so
                          // this button is only ever about changing them.
                          tooltip: links.isEmpty ? tr('Add a link') : tr('Edit links'),
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (context) => ArtistLinksDialog(
                              artistId: artist!.id,
                              artistName: artist!.name,
                            ),
                          ),
                          icon: const Icon(Icons.link),
                          iconSize: 20,
                        ),
                      // Here whether or not anything is tagged. The line
                      // below has its own add chip once it is showing, so
                      // there are two ways in when there are tags -- which
                      // is worth it to keep this row's contents from moving
                      // about as tags come and go.
                      if (artist != null)
                        IconButton(
                          tooltip: tr('Add a tag'),
                          onPressed: () => addTagTo(context, ref, TagTarget.artist, artist!.id),
                          icon: const Icon(Icons.new_label_outlined),
                          iconSize: 20,
                        ),
                      if (artist != null)
                        IconButton(
                          tooltip: artist!.isHidden ? tr('Hidden from the artists list. Show it again') : tr('Hide from the artists list'),
                          isSelected: artist!.isHidden,
                          onPressed: () => setArtistsHidden(context, ref, {artist!.id}, !artist!.isHidden),
                          icon: const Icon(Icons.visibility_outlined),
                          selectedIcon: const Icon(Icons.visibility_off_outlined),
                          iconSize: 20,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [pluralize(tracks.length, 'track'), pluralize(albums.length, 'release'), if (members.isNotEmpty) pluralize(members.length, 'member'), if ((artist?.aliasCount ?? 0) > 0) pluralize(artist!.aliasCount, 'alias', 'aliases')].join('  ·  '),
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  // Links first, then tags: where somebody lives on the
                  // internet and what their music is are the same kind of
                  // fact about them, and the links are the shorter list.
                  // Gone entirely when there is neither, so an artist with
                  // no tags and no links does not carry an empty row.
                  if (artist != null && (tags.isNotEmpty || links.isNotEmpty || relations.isNotEmpty)) ...[
                    const SizedBox(height: 14),
                    TagLine(
                      target: TagTarget.artist,
                      id: artist!.id,
                      onOpenTag: onOpenTag,
                      leading: [for (final link in links) LinkIconButton(link: link), ...relations],
                    ),
                  ],
                  const SizedBox(height: 20),
                  Row(
                    spacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: trackIds.isEmpty ? null : () => player.playAll(trackIds, source: QueueSource.artist, sourceRefId: artist?.id),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(tr('Play')),
                      ),
                      OutlinedButton.icon(
                        onPressed: trackIds.isEmpty
                            ? null
                            : () async {
                                await player.playAll(trackIds, source: QueueSource.artist, sourceRefId: artist?.id);
                                await player.shuffleQueue();
                                await player.playAt(0);
                              },
                        icon: const Icon(Icons.shuffle),
                        label: Text(tr('Shuffle')),
                      ),
                    ],
                  ),
                ],
              ),
          ),
          if (albums.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text(tr('Releases'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            // A horizontal strip rather than a second grid: the track list is
            // the substance of the page, and releases are a way into it.
            SizedBox(
              height: 176,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: albums.length,
                separatorBuilder: (_, _) => const SizedBox(width: 16),
                itemBuilder: (context, index) => _ReleaseTile(
                  key: ValueKey('release-${albums[index].id}'),
                  album: albums[index],
                  onTap: () => onOpenAlbum(albums[index].id),
                ),
              ),
            ),
          ],
          // The characters they play, between their releases and their songs.
          // Only when there are any: most artists play nobody.
          if (roles.isNotEmpty) ...[
            const SizedBox(height: 28),
            RolesStrip(roles: roles, onOpenCharacter: onOpenArtist, onOpenCopyright: onOpenCopyright),
          ],
          // The songs about them -- a character's theme, a boss's music --
          // which are not among their own songs below.
          if (themes.isNotEmpty) ...[
            const SizedBox(height: 28),
            ThemesStrip(
              themes: themes,
              artistId: artist?.id,
            ),
          ],
          // A group's members, the same way: who is in it, a click from their
          // own pages. Their side of it is the "Member of" chip by their tags.
          if (members.isNotEmpty) ...[
            const SizedBox(height: 28),
            MembersStrip(members: members, onOpenMember: onOpenArtist),
          ],
          // The heading above the songs belongs to whatever sits above them: it
          // came with the releases, and a row of roles or members is as good a
          // reason to say where the list starts.
          if (albums.isNotEmpty || roles.isNotEmpty || themes.isNotEmpty || members.isNotEmpty) ...[
            const SizedBox(height: 24),
            Row(
              children: [
                Text(tr('All tracks'), style: theme.textTheme.titleMedium),
                const Spacer(),
                PopupMenuButton<LibrarySort>(
                  tooltip: tr('Sort tracks'),
                  initialValue: ref.watch(artistTrackSortProvider),
                  onSelected: (value) => ref.read(artistTrackSortProvider.notifier).set(value),
                  icon: const Icon(Icons.sort),
                  itemBuilder: (context) => [
                    for (final option in const [LibrarySort.albumThenTrack, LibrarySort.nameAscending, LibrarySort.releaseYear, LibrarySort.mostPlayed, LibrarySort.duration])
                      PopupMenuItem(value: option, child: Text(option.label)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}

/// One cover in the "Releases" strip: grows a touch on hover, the same as
/// every other artwork tile in the app, and offers a play button once it
/// does -- one click to play the album instead of one to open it and a
/// second to press Play there.
class _ReleaseTile extends ConsumerStatefulWidget {
  const _ReleaseTile({super.key, required this.album, required this.onTap});

  final AlbumCard album;
  final VoidCallback onTap;

  @override
  ConsumerState<_ReleaseTile> createState() => _ReleaseTileState();
}

class _ReleaseTileState extends ConsumerState<_ReleaseTile> {
  var _hovering = false;

  Future<void> _play() async {
    final tracks = await BulkActions(ref).tracksOfAlbums([widget.album.id]);
    if (tracks.isEmpty) return;
    await ref.read(playerProvider.notifier).playAll(
          tracks,
          source: QueueSource.album,
          sourceRefId: widget.album.id,
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final album = widget.album;

    return SizedBox(
      width: 128,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 128,
                height: 128,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Scaled alone, not the whole tile -- the play button
                    // sitting inside a transform that runs every hover
                    // frame is what floods the Windows accessibility
                    // bridge. The cover has no semantics of its own.
                    AnimatedScale(
                      scale: _hovering ? 1.04 : 1,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      child: Artwork(
                        storedPath: album.imagePath,
                        size: 128,
                        borderRadius: 8,
                        fallbackSeed: album.title,
                      ),
                    ),
                    if (!isTouch) Positioned(
                      right: 6,
                      bottom: 6,
                      child: AnimatedOpacity(
                        opacity: _hovering ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        // Kept in the semantics tree at every opacity, so
                        // hovering does not add and remove a node every
                        // frame -- see the album grid's own play button.
                        alwaysIncludeSemantics: true,
                        child: _ReleasePlayButton(onPressed: _play),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                album.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              if (album.releaseYear != null)
                Text(
                  '${album.releaseYear}',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The small circular play button revealed over a hovered release cover.
class _ReleasePlayButton extends StatelessWidget {
  const _ReleasePlayButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primary,
      shape: const CircleBorder(),
      elevation: 4,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(Icons.play_arrow, color: scheme.onPrimary, size: 20),
        ),
      ),
    );
  }
}
