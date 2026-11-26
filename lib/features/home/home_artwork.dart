import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../widgets/artwork.dart';

/// The picture on a home item.
///
/// Three cases in one widget because they have to agree pixel for pixel: a
/// single cover, a mosaic composed from a collection's contents, and the
/// placeholder when there is nothing to show. A collection whose contents have
/// covers gets a mosaic for free, so a tile somebody made by dragging four
/// albums together looks like those four albums without being told to.
///
/// A mosaic is as many covers as there are, and no more: one is shown whole,
/// as a picture; two sit side by side; three are two and one beneath; four are
/// the quadrant. See [_Mosaic].
///
/// The shape is the library's own vocabulary, not a decision taken here --
/// round for a person, a rounded square for everything else -- so a home page
/// never has to be learned separately from the rest of the app.
class HomeArtwork extends StatelessWidget {
  const HomeArtwork({
    super.key,
    required this.item,
    this.size,
    this.radius = 10,
  });

  final HomeItemView item;

  /// Side length, or null to fill the space given.
  final double? size;

  /// Corner radius for the square shapes. Ignored when the item is round.
  final double radius;

  /// Gap between mosaic cells, in logical pixels.
  ///
  /// Deliberately small: the mosaic should read as one picture made of four,
  /// not as four pictures that happen to be adjacent.
  static const _mosaicGap = 2.0;

  @override
  Widget build(BuildContext context) {
    final covers = item.paintedCovers();
    final corner = item.kind.isRound ? 999.0 : radius;

    if (covers.length < 2) {
      return Artwork(
        storedPath: covers.isEmpty ? null : covers.first.path,
        size: size,
        borderRadius: corner,
        fallbackSeed: item.title,
        fallbackIcon: _iconFor(item.kind),
      );
    }

    // Artwork sizes itself; the mosaic is built from Expandeds and needs to
    // be told how big it is when it is not filling a slot already.
    final mosaic = _Mosaic(
      covers: covers,
      seed: item.title,
      icon: _iconFor(item.kind),
      radius: corner,
    );
    return size == null
        ? mosaic
        : SizedBox(width: size, height: size, child: mosaic);
  }

  /// What a tile shows when the thing it points at has no artwork anywhere.
  ///
  /// Keyed to the kind rather than one generic note: a placeholder that says
  /// which *sort* of thing is missing a picture is still telling the truth
  /// about the tile, which a music note on an artist is not.
  static IconData _iconFor(HomeItemKind kind) => switch (kind) {
        HomeItemKind.album => Icons.album_outlined,
        HomeItemKind.artist => Icons.person_outline,
        HomeItemKind.copyright => Icons.copyright_outlined,
        HomeItemKind.playlist => Icons.queue_music_outlined,
        HomeItemKind.track => Icons.music_note_outlined,
        HomeItemKind.collection => Icons.grid_view_outlined,
        HomeItemKind.query => Icons.search,
      };
}

/// Two to four covers laid out in a square.
///
/// Only as many cells as there are covers, and never an empty one:
///
///  * **Two** sit side by side on one row, in the middle, with the space above
///    and below left empty.
///  * **Three** are two on a row and the third centred beneath them.
///  * **Four** are the quadrant.
///
/// (One is not a mosaic at all -- [HomeArtwork] shows it as the whole picture.)
///
/// An empty cell was what this used to draw for three, and for two it split the
/// square into two tall halves. A placeholder where a cover would go reads as a
/// cover that failed to load, and a collection of two or three is a perfectly
/// ordinary thing to build -- so nothing is drawn where nothing belongs, and
/// every cover is the same size, so the layout reads as "this many" rather than
/// "this many, plus a gap".
class _Mosaic extends StatelessWidget {
  const _Mosaic({
    required this.covers,
    required this.seed,
    required this.icon,
    required this.radius,
  });

  final List<HomeCover> covers;
  final String seed;
  final IconData icon;
  final double radius;

  /// How much of a cell's corner radius a tile's radius gives it, once a cell
  /// is a picture of its own rather than a piece of one big one.
  static const _cellRadius = 0.6;

  @override
  Widget build(BuildContext context) {
    if (covers.length == 2 || covers.length == 3) return _spaced();
    return _quadrant();
  }

  /// A cell keeps the shape of whatever it is a picture of: an artist is
  /// round in a quarter tile for the same reason they are round everywhere
  /// else. Padded when round, so the circle is a circle rather than a
  /// square with its corners shaved off by the cell edge.
  Widget _art(int index, {required double corner}) {
    final cover = covers[index];
    final art = Artwork(
      storedPath: cover.path,
      borderRadius: cover.round ? 999 : corner,
      fallbackSeed: '$seed$index',
      fallbackIcon: icon,
    );
    return cover.round
        ? Padding(padding: const EdgeInsets.all(3), child: art)
        : art;
  }

  /// Two or three covers, each a square of its own.
  ///
  /// Measured rather than left to flex: the cells have to be squares of a known
  /// size so they can be put where they go -- a row in the middle, or a third
  /// under the other two -- and so a picture that is not itself square is cut to
  /// fit its cell rather than being drawn at its own proportions.
  Widget _spaced() {
    const gap = HomeArtwork._mosaicGap;

    return LayoutBuilder(
      builder: (context, constraints) {
        final whole = math.min(
          constraints.hasBoundedWidth ? constraints.maxWidth : 48,
          constraints.hasBoundedHeight ? constraints.maxHeight : 48,
        );
        final cell = (whole - gap) / 2;
        if (cell <= 0) return const SizedBox.shrink();
        final corner = radius * _cellRadius;

        Widget square(int index) =>
            SizedBox(width: cell, height: cell, child: _art(index, corner: corner));

        return Center(
          child: covers.length == 2
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [square(0), const SizedBox(width: gap), square(1)],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [square(0), const SizedBox(width: gap), square(1)],
                    ),
                    const SizedBox(height: gap),
                    square(2),
                  ],
                ),
        );
      },
    );
  }

  /// Four covers, flush, with the tile's own corners rounding the lot.
  Widget _quadrant() {
    const gap = HomeArtwork._mosaicGap;

    Widget row(int left, int right) => Expanded(
          child: Row(
            // Stretched, so each cell is handed the row's whole height: a Row
            // gives its children a loose one, and a picture that is not square
            // then drew at its own proportions -- a wide cover in a round cell
            // came out as a pill instead of filling its quarter.
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _art(left, corner: 0)),
              const SizedBox(width: gap),
              Expanded(child: _art(right, corner: 0)),
            ],
          ),
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Column(
        children: [
          row(0, 1),
          const SizedBox(height: gap),
          row(2, 3),
        ],
      ),
    );
  }
}
