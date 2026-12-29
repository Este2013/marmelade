import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/repositories/edit_repository.dart';
import '../../widgets/artwork.dart';
import '../../widgets/expandable_artwork.dart';
import 'crop_picture.dart';
import 'edit_widgets.dart';
import 'picture_section.dart';
import '../../core/os/platform_support.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// The picture section for a track: three cards, one per stage of
/// `v_track_artwork`'s own fallback (see database.dart), with the stage that
/// actually wins highlighted.
///
/// Ordered artist first, track last -- the same direction the fallback
/// itself runs backwards through, from "whoever is ultimately responsible"
/// down to "the one specific thing that overrides them". Only the track's
/// own stage is editable here -- a picture chosen for the album or the
/// artist belongs on their own editors, so those two cards push that page
/// instead.
class TrackArtworkChainSection extends ConsumerStatefulWidget {
  const TrackArtworkChainSection({super.key, required this.trackId, required this.trackTitle, this.onOpenAlbum, this.onOpenArtist});

  final int trackId;
  final String trackTitle;
  final void Function(int albumId)? onOpenAlbum;
  final void Function(int artistId)? onOpenArtist;

  @override
  ConsumerState<TrackArtworkChainSection> createState() => _TrackArtworkChainSectionState();
}

class _TrackArtworkChainSectionState extends ConsumerState<TrackArtworkChainSection> {
  var _busy = false;

  /// The track card's picture, so a click anywhere on the card opens its big
  /// preview -- the same one the detail pages open, with Change, Crop and
  /// Remove under it.
  final _trackArt = GlobalKey<ExpandableArtworkState>();

  Future<void> _pickTrackPicture() async {
    // Held from the moment the file dialog is asked for: the Windows file dialog
    // is modal to the whole app, and a second click while it is open asks for a
    // second one.
    if (_busy) return;

    // Read before anything is waited for: the section can be taken down while a
    // file is being picked or a crop is being chosen, and a ref is no use then.
    final repository = ref.read(editRepositoryProvider);
    final pickFile = ref.read(imageFilePickerProvider);
    final chooser = ref.read(squareChooserProvider);
    setState(() => _busy = true);
    try {
      final file = await pickFile();
      if (file == null || !mounted) return;

      // A picture that is not square is asked about: which part of it to keep.
      final choice = await chooser(context, file);
      final ok = switch (choice) {
        NoPicture() => null,
        WholePicture() => await repository.setTrackPicture(widget.trackId, file),
        CroppedPicture(:final png) => await repository.setTrackPictureFromBytes(widget.trackId, png, source: cutSource(file.path)),
      };
      if (ok == false && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('That file could not be read as an image.'))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearTrackPicture() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(editRepositoryProvider).clearTrackPicture(widget.trackId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chain = ref.watch(trackArtworkChainProvider(widget.trackId)).value;
    final stage = chain?.resolvedStage ?? ArtworkStage.none;

    return EditSection(
      title: tr('Picture'),
      subtitle: switch (stage) {
        ArtworkStage.track =>
          tr('This track has its own picture, which wins over the album and the artist.'),
        ArtworkStage.album => tr('This track has no picture of its own, so the album\'s is shown.'),
        ArtworkStage.artist =>
          tr('Neither this track nor its album has a picture, so the artist\'s is shown.'),
        ArtworkStage.none => tr('Nothing to show yet, at any stage.'),
      },
      child: Row(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: _StageCard(
              label: tr('Artist'),
              name: chain?.artistName,
              imagePath: chain?.artistImagePath,
              fallbackIcon: Icons.person_outline,
              circular: true,
              highlighted: stage == ArtworkStage.artist,
              hoverIcon: Icons.open_in_new,
              onTap: chain?.artistId == null || widget.onOpenArtist == null ? null : () => widget.onOpenArtist!(chain!.artistId!),
            ),
          ),
          const _Arrow(),
          Expanded(
            child: _StageCard(
              label: tr('Album'),
              name: chain?.albumTitle,
              imagePath: chain?.albumImagePath,
              fallbackIcon: Icons.album_outlined,
              highlighted: stage == ArtworkStage.album,
              hoverIcon: Icons.open_in_new,
              onTap: chain?.albumId == null || widget.onOpenAlbum == null ? null : () => widget.onOpenAlbum!(chain!.albumId!),
            ),
          ),
          const _Arrow(),
          Expanded(
            child: _StageCard(
              label: tr('Track'),
              name: widget.trackTitle,
              imagePath: chain?.trackImagePath,
              fallbackIcon: Icons.music_note_outlined,
              highlighted: stage == ArtworkStage.track,
              // Its own picture, as the detail pages show one: a click opens
              // it big, with what can be done to it underneath. The hover
              // buttons stay the quick way to pick a file or take it off.
              artwork: ExpandableArtwork(
                key: _trackArt,
                storedPath: chain?.trackImagePath,
                size: _StageCard.artSizeIn(context),
                borderRadius: 8,
                owner: PictureOwner.track,
                id: widget.trackId,
                title: widget.trackTitle,
                fallbackIcon: Icons.music_note_outlined,
                hoverButton: false,
              ),
              onTap: () => _trackArt.currentState?.expand(),
              hoverIcon: Icons.edit,
              onHoverTap: _busy ? null : _pickTrackPicture,
              secondaryIcon: chain?.trackImagePath == null ? null : Icons.delete_outline,
              onSecondaryTap: _busy ? null : _clearTrackPicture,
            ),
          ),
        ],
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow();

  @override
  Widget build(BuildContext context) {
    return Icon(Icons.arrow_forward, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant);
  }
}

/// One stage of the fallback: what it is, its own picture (not the resolved
/// one), and whether it is the stage actually winning.
///
/// For the album and the artist, [onTap] is also the action behind the hover
/// button: both open their own page. The track's card opens its picture big
/// instead, and its hover button ([onHoverTap]) goes straight to the file
/// picker.
class _StageCard extends StatefulWidget {
  const _StageCard({
    required this.label,
    required this.fallbackIcon,
    required this.highlighted,
    required this.hoverIcon,
    this.imagePath,
    this.artwork,
    this.name,
    this.circular = false,
    this.onTap,
    this.onHoverTap,
    this.secondaryIcon,
    this.onSecondaryTap,
  });

  /// Three of them and two arrows across: a phone has room for smaller ones.
  static double artSizeIn(BuildContext context) =>
      isCompact(context) ? 64.0 : 84.0;

  final String label;
  final String? name;
  final String? imagePath;

  /// Drawn in place of a plain picture of [imagePath].
  final Widget? artwork;
  final IconData fallbackIcon;
  final bool circular;
  final bool highlighted;
  final IconData hoverIcon;
  final VoidCallback? onTap;

  /// The hover button's own action, when it is not the card's.
  final VoidCallback? onHoverTap;

  /// A second hover button, top-right of the card -- only the track card has
  /// one, to remove a picture it actually has. Null hides it entirely.
  final IconData? secondaryIcon;
  final VoidCallback? onSecondaryTap;

  @override
  State<_StageCard> createState() => _StageCardState();
}

class _StageCardState extends State<_StageCard> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final artSize = _StageCard.artSizeIn(context);
    final hoverTap = widget.onHoverTap ?? widget.onTap;
    // With fingers the button never fades out, and on a phone's small card it
    // would lie over the name for good: there it goes under it.
    final below = isTouch && isCompact(context);

    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.all(isCompact(context) ? 6 : 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: widget.highlighted ? scheme.primaryContainer.withValues(alpha: 0.4) : null,
        border: Border.all(color: widget.highlighted ? scheme.primary : scheme.outlineVariant, width: widget.highlighted ? 2 : 1),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: .center,
        children: [
          Column(
            crossAxisAlignment: .center,
            children: [
              widget.artwork ?? Artwork(storedPath: widget.imagePath, size: artSize, borderRadius: widget.circular ? artSize / 2 : 8, fallbackSeed: widget.name ?? widget.label, fallbackIcon: widget.fallbackIcon),

              const SizedBox(height: 8),
              Text(
                widget.label,
                style: theme.textTheme.labelMedium?.copyWith(color: widget.highlighted ? scheme.primary : scheme.onSurfaceVariant, fontWeight: widget.highlighted ? FontWeight.w600 : null),
              ),
              Text(widget.name ?? '—', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
              if (below) ...[
                const SizedBox(height: 4),
                IconButton.filledTonal(onPressed: hoverTap, icon: Icon(widget.hoverIcon, size: 18)),
              ],
            ],
          ), // Faded rather than removed while not hovered, the same reason
          // every other hover-revealed control in this app stays in the
          // tree: an appearing widget churns the accessibility tree, and
          // this one is reachable by a screen reader either way.
          if (widget.secondaryIcon != null)
            Positioned.directional(
              end: -6,
              top: -6,
              textDirection: .ltr,

              child: AnimatedOpacity(
                opacity: (_hovering || isTouch) && widget.onSecondaryTap != null ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                alwaysIncludeSemantics: true,
                child: FloatingActionButton.small(heroTag: null, onPressed: widget.onSecondaryTap, child: Icon(widget.secondaryIcon, size: 18)),
              ),
            ),
          if (!below)
            Positioned(
              right: -6,
              bottom: -6,
              child: AnimatedOpacity(
                opacity: (_hovering || isTouch) && hoverTap != null ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                alwaysIncludeSemantics: true,
                child: FloatingActionButton.small(heroTag: null, onPressed: hoverTap, child: Icon(widget.hoverIcon, size: 18)),
              ),
            ),
        ],
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: widget.onTap == null ? card : InkWell(onTap: widget.onTap, borderRadius: BorderRadius.circular(12), child: card),
    );
  }
}
