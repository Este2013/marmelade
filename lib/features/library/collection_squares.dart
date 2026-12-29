import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show QueueSource;
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../widgets/time_text.dart';
import 'bulk_actions.dart';
import '../../core/os/platform_support.dart';
import '../../l10n/tr.dart';

/// How big a square is in one of a page's horizontal rows.
///
/// A row of these says what is *in* a page -- the albums a tag reaches, the
/// artists a franchise has -- without the page having to be a grid. The same
/// squares are used by every page that has such a row, so they cannot drift
/// into slightly different sizes and hover behaviour.
const squareTile = 132.0;

/// How tall a row of squares has to be: the picture, and two lines of text under
/// it.
const squareRowHeight = squareTile + 46;

/// An artist in a row: a round portrait, their name, and how much of theirs
/// there is. Plays everything by them from a button that appears on hover.
class ArtistSquare extends ConsumerStatefulWidget {
  const ArtistSquare({super.key, required this.artist, this.onTap});

  final ArtistCard artist;
  final VoidCallback? onTap;

  @override
  ConsumerState<ArtistSquare> createState() => _ArtistSquareState();
}

class _ArtistSquareState extends ConsumerState<ArtistSquare> {
  var _hovering = false;

  Future<void> _play() async {
    final tracks =
        await BulkActions(ref).tracksOfArtists([widget.artist.id]);
    if (tracks.isEmpty) return;
    await ref.read(playerProvider.notifier).playAll(
          tracks,
          source: QueueSource.artist,
          sourceRefId: widget.artist.id,
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artist = widget.artist;

    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: SizedBox(
        width: squareTile,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: squareTile,
                  height: squareTile,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Scaled alone, same as every other grid tile in the
                      // app: the artwork has no semantics of its own, so
                      // transforming it does not churn the accessibility
                      // tree the way scaling the whole tile (play button
                      // included) would.
                      AnimatedScale(
                        scale: _hovering ? 1.04 : 1,
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        child: Artwork(
                          storedPath: artist.imagePath,
                          size: squareTile,
                          // Circular, matching every other artist portrait
                          // in the app.
                          borderRadius: squareTile / 2,
                          fallbackSeed: artist.name,
                          fallbackIcon: artist.isCharacter
                              ? Icons.theater_comedy_outlined
                              : Icons.person_outline,
                        ),
                      ),
                      if (!isTouch) Positioned(
                        right: 4,
                        bottom: 4,
                        child: AnimatedOpacity(
                          opacity: _hovering ? 1 : 0,
                          duration: const Duration(milliseconds: 140),
                          // Kept in the semantics tree at every opacity --
                          // see the album grid's own play button for why.
                          alwaysIncludeSemantics: true,
                          child: SquarePlayButton(onPressed: _play),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  artist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  pluralize(artist.trackCount, 'track'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An album in a row: its sleeve, its title and who it is by. Plays the album
/// from a button that appears on hover.
class AlbumSquare extends ConsumerStatefulWidget {
  const AlbumSquare({super.key, required this.album, this.onTap});

  final AlbumCard album;
  final VoidCallback? onTap;

  @override
  ConsumerState<AlbumSquare> createState() => _AlbumSquareState();
}

class _AlbumSquareState extends ConsumerState<AlbumSquare> {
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

    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: SizedBox(
        width: squareTile,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: squareTile,
                  height: squareTile,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: _hovering ? 1.04 : 1,
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        child: Artwork(
                          storedPath: album.imagePath,
                          size: squareTile,
                          borderRadius: 10,
                          fallbackSeed: album.title,
                        ),
                      ),
                      if (!isTouch) Positioned(
                        right: 4,
                        bottom: 4,
                        child: AnimatedOpacity(
                          opacity: _hovering ? 1 : 0,
                          duration: const Duration(milliseconds: 140),
                          alwaysIncludeSemantics: true,
                          child: SquarePlayButton(onPressed: _play),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  album.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  album.artistName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A fictional character in a row: a round portrait, their name, and who plays
/// them.
///
/// Not a play button: what a character "plays" is what they are credited on,
/// which is what their own page is for, and a button that started something
/// unrelated to who is named underneath would be a surprise.
///
/// With [onOpenVoice], each name under the portrait is a link to that voice's
/// own page -- the way to them on a page that no longer gives a voice actor a
/// card of their own.
class CharacterSquare extends StatefulWidget {
  const CharacterSquare({
    super.key,
    required this.character,
    this.onTap,
    this.onOpenVoice,
  });

  final CharacterRef character;
  final VoidCallback? onTap;
  final void Function(int artistId)? onOpenVoice;

  @override
  State<CharacterSquare> createState() => _CharacterSquareState();
}

class _CharacterSquareState extends State<CharacterSquare> {
  var _hovering = false;

  /// The voice under the pointer, underlined as a link is.
  int? _hoveredVoice;

  /// One per voice, by their id, kept across builds: the card rebuilds on every
  /// hover, and a recogniser replaced mid-press would lose the tap.
  final _taps = <int, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  void _hoverVoice(int? id) {
    if (mounted && _hoveredVoice != id) setState(() => _hoveredVoice = id);
  }

  TapGestureRecognizer _tapFor(int voiceId, VoidCallback onTap) =>
      (_taps[voiceId] ??= TapGestureRecognizer())..onTap = onTap;

  /// Who plays them, each name its own link when there is somewhere to go.
  InlineSpan _voices(TextStyle? style, ColorScheme scheme) {
    final voices = widget.character.voices;
    // Let go of the ones for voices no longer listed.
    final listed = {for (final voice in voices) voice.id};
    _taps.removeWhere((id, tap) {
      if (listed.contains(id)) return false;
      tap.dispose();
      return true;
    });

    final open = widget.onOpenVoice;
    if (voices.isEmpty) return TextSpan(text: tr('No voice recorded'), style: style);
    if (open == null) {
      return TextSpan(text: voices.map((v) => v.name).join(', '), style: style);
    }
    return TextSpan(
      style: style,
      children: [
        for (final (index, voice) in voices.indexed) ...[
          if (index > 0) const TextSpan(text: ', '),
          TextSpan(
            text: voice.name,
            recognizer: _tapFor(voice.id, () => open(voice.id)),
            mouseCursor: SystemMouseCursors.click,
            onEnter: (_) => _hoverVoice(voice.id),
            // Also called as the card goes away under the pointer, after it
            // is disposed.
            onExit: (_) => _hoverVoice(null),
            style: TextStyle(
              decoration: _hoveredVoice == voice.id
                  ? TextDecoration.underline
                  : null,
              color: _hoveredVoice == voice.id ? scheme.primary : null,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final character = widget.character;

    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: SizedBox(
        width: squareTile,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: squareTile,
                  height: squareTile,
                  child: AnimatedScale(
                    scale: _hovering ? 1.04 : 1,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    child: Artwork(
                      storedPath: character.imagePath,
                      size: squareTile,
                      borderRadius: squareTile / 2,
                      fallbackSeed: character.name,
                      fallbackIcon: Icons.theater_comedy_outlined,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  character.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                Text.rich(
                  _voices(
                    theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    theme.colorScheme,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The small circular play button revealed over a hovered square. Its own tap
/// target, nested inside the square's -- tapping it plays instead of opening the
/// page underneath.
class SquarePlayButton extends StatelessWidget {
  const SquarePlayButton({super.key, required this.onPressed});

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
