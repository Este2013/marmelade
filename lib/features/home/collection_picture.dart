import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';
import '../../widgets/artwork.dart';
import '../edit/crop_picture.dart';
import '../edit/picture_section.dart' show imageFilePickerProvider;
import 'home_artwork.dart';
import '../../core/os/platform_support.dart';
import '../../l10n/tr.dart';

/// Chooses what a collection's tile shows -- or a search's, which is a tile
/// that opens into what it finds and has the same question to answer.
///
/// A collection has no picture of its own, so by default it quarters the
/// first four it contains. That is the right answer most of the time and the
/// wrong one whenever a collection has a face -- a soundtrack whose cover
/// says what it is, a run of singles by one artist. A search has even less of
/// its own: nothing it finds is known until it has been run, and a tile is not
/// the place to run it, so its picture is always one somebody chose.
///
/// Two steps, because there are two questions and they are not the same one:
/// *how many* pictures the tile is made of, and *which*. Choosing a file used
/// to answer the second and silently change the first, which is how a picture
/// chosen by hand ended up as one quarter of a mosaic.
///
/// A picture that is not square gets a third, small question -- which part of
/// it to keep -- because a tile can only show a square of it, and left to
/// itself the tile shows the middle: the wrong part of a wallpaper whose
/// subject stands to one side.
Future<void> pickCollectionPicture(
  BuildContext context,
  WidgetRef ref,
  HomeItemView collection,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ArtworkDialog(collection: collection),
  );
}

class _ArtworkDialog extends ConsumerStatefulWidget {
  const _ArtworkDialog({required this.collection});

  final HomeItemView collection;

  @override
  ConsumerState<_ArtworkDialog> createState() => _ArtworkDialogState();
}

class _ArtworkDialogState extends ConsumerState<_ArtworkDialog> {
  late HomeArtworkMode _mode = widget.collection.artworkMode;

  /// Every picture inside the collection, searches already run.
  ///
  /// Null while that is still happening: a collection whose middle is a rule
  /// does not know what it contains until the rule has been asked, and an
  /// empty grid in the meantime would read as "nothing in here".
  List<HomeItemView>? _contents;

  /// The collection as it is now, so the preview follows every choice made
  /// in here without the dialog having to be closed and reopened.
  HomeItemView get _live =>
      ref.watch(homeProvider).value?.itemById(widget.collection.id) ??
      widget.collection;

  /// Whether this is a search rather than a collection, which changes what the
  /// choices are drawn from and what the dialog says about the ones left alone.
  bool get _isSearch => widget.collection.isSearch;

  String get _emptyMessage => _isSearch
      ? tr('Nothing it finds has a picture yet.')
      : tr('Nothing in here has a picture yet.');

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    final out = <HomeItemView>[];
    if (_isSearch) {
      // What it finds is what it could look like. Run for the picker, and only
      // for the picker: the tile itself never does.
      out.addAll(await ref.read(homeQueryItemsProvider)(widget.collection));
      if (!mounted) return;
      setState(() => _contents = out);
      return;
    }
    for (final child in widget.collection.children) {
      if (child.kind == HomeItemKind.query) {
        out.addAll(await ref.read(homeQueryItemsProvider)(child));
      } else {
        out.add(child);
      }
    }
    if (!mounted) return;
    setState(() => _contents = out);
  }

  /// One entry per distinct picture, so a collection of six albums by the
  /// same artist does not offer that face six times over.
  List<HomeItemView> get _choices {
    final seen = <String>{};
    return [
      for (final item in _contents ?? const <HomeItemView>[])
        if (item.imagePath != null && seen.add(item.imagePath!)) item,
    ];
  }

  Future<void> _setMode(HomeArtworkMode mode) async {
    setState(() => _mode = mode);
    await ref
        .read(homeRepositoryProvider)
        .setItemArtworkMode(widget.collection.id, mode);
  }

  /// Whether there is a whole picture to change: the mode that has one, and
  /// only once what could be chosen from has been worked out, as the button used
  /// to be only where the picture was.
  bool get _canChangeWhole =>
      _mode == HomeArtworkMode.single && _contents != null;

  @override
  Widget build(BuildContext context) {
    // The picture the tile is showing: the one chosen for it or, when none was,
    // the first it would otherwise have composed -- whichever it is, the one
    // there is to crop. Null when there is nothing to look at.
    final shown = _canChangeWhole ? _live.paintedCovers().firstOrNull?.path : null;

    return AlertDialog(
      // The mode lives in the title row, because it decides what the body of
      // the dialog is even asking.
      title: Row(
        children: [
          Expanded(
            child: Text(
              tr('Picture for "{0}"', [widget.collection.displayTitle]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SegmentedButton<HomeArtworkMode>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              for (final mode in HomeArtworkMode.values)
                ButtonSegment(
                  value: mode,
                  icon: Icon(
                    mode == HomeArtworkMode.quadrant
                        ? Icons.grid_view
                        : Icons.image_outlined,
                    size: 16,
                  ),
                  label: Text(mode.label),
                ),
            ],
            selected: {_mode},
            onSelectionChanged: (set) => _setMode(set.first),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 470,
        child: _contents == null
            ? const Center(child: CircularProgressIndicator())
            : _mode == HomeArtworkMode.quadrant
                ? _QuadrantEditor(
                    collection: _live,
                    choices: _choices,
                    onPick: _pickForSlot,
                  )
                : _SingleEditor(
                    collection: _live,
                    choices: _choices,
                    onPick: _useAsWhole,
                  ),
      ),
      // Changing the whole picture sits at the left of the footer, with Done at
      // the right, the way the search dialogs keep their own choice. In a row of
      // its own under the picture it took a strip of the dialog to hold one
      // button, and left the picture that much smaller.
      actionsAlignment: _canChangeWhole ? MainAxisAlignment.spaceBetween : null,
      actions: [
        if (_canChangeWhole)
          // Together, so that the footer is still two things -- these, and Done --
          // and spaceBetween keeps them at either end.
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton.tonalIcon(
                onPressed: _useAsWhole,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(tr('Change it')),
              ),
              // Beside the button that changes the picture, because it is the
              // other thing to do to it: choose a different part of the one that
              // is there instead of a different one.
              if (shown != null) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: tr('Crop the picture'),
                  // As tall as the button beside it, so the two read as a pair
                  // instead of a pill with a larger circle hanging off it.
                  iconSize: 18,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(32),
                    padding: EdgeInsets.zero,
                  ),
                  icon: const Icon(Icons.crop),
                  onPressed: () => _cropWhole(shown),
                ),
              ],
            ],
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Done')),
        ),
      ],
    );
  }

  /// Opens the chooser for one quarter, and pins whatever comes back.
  Future<void> _pickForSlot(int slot) async {
    final chosen = await showDialog<_Chosen>(
      context: context,
      builder: (context) => _ChooserDialog(
        emptyMessage: _emptyMessage,
        title: tr('Picture for the {0} quarter', [_ordinal(slot)]),
        choices: _choices,
        current: slot < _live.quadrantPaths.length
            ? _live.quadrantPaths[slot]
            : null,
        allowAuto: true,
      ),
    );
    if (chosen == null) return;

    final repository = ref.read(homeRepositoryProvider);
    if (!chosen.fromFile && chosen.path == null) {
      // "Leave it automatic": an answer, and the answer is to unpin.
      await repository.setQuadrantImage(widget.collection.id, slot, null);
      return;
    }
    // Stored first, then pinned by the path it landed on: the store is
    // content-addressed, so this is the same picture either way round.
    final stored = await _settle(chosen);
    if (stored == null) return;
    await repository.setQuadrantImage(widget.collection.id, slot, stored);
  }

  Future<void> _useAsWhole() async {
    final chosen = await showDialog<_Chosen>(
      context: context,
      builder: (context) => _ChooserDialog(
        emptyMessage: _emptyMessage,
        title: tr('Picture for "{0}"', [widget.collection.displayTitle]),
        choices: _choices,
        current: _live.imagePath,
        allowAuto: false,
      ),
    );
    if (chosen == null) return;

    // Read before anything is waited for: the dialog can be closed while a file
    // is being picked or a crop encoded, and a closed dialog's ref is no use.
    final repository = ref.read(homeRepositoryProvider);
    final stored = await _settle(chosen);
    if (stored == null) return;
    await repository.setItemImageFromPath(widget.collection.id, stored);
  }

  /// Asks again which part of the picture on show, at [path], to keep, and makes
  /// what is chosen the tile's picture.
  ///
  /// It is cut from the file the library holds, which is all there is of it: a
  /// picture that was cut before is only the part that was kept. What is chosen
  /// is stored as a picture of its own, the one it was cut from left as it was --
  /// so a tile that was showing the first cover of its collection, never having
  /// been given a picture, is given the cut of it.
  Future<void> _cropWhole(String path) async {
    // Read before anything is waited for: the dialog can be closed while the
    // question is open, and a closed dialog's ref is no use.
    final repository = ref.read(homeRepositoryProvider);
    final chooser = ref.read(recropChooserProvider);
    final file = ref.read(artworkFileProvider(path));
    final id = widget.collection.id;

    final choice = file == null ? const WholePicture() : await chooser(context, file);
    switch (choice) {
      case NoPicture():
        // Backed out, or kept all of it: nothing changes.
        return;
      case WholePicture():
        // Gone from the disk, or not something that can be cut.
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That picture could not be opened to crop it.')),
        );
      case CroppedPicture(:final png):
        final stored = await repository.storePictureBytes(png);
        if (stored == null) return;
        await repository.setItemImageFromPath(id, stored);
    }
  }

  /// Where the picture [chosen] ends up in the store, once it has been made
  /// square, or null when it will not: the person backed out of the file
  /// picker or of the crop, or the file could not be stored.
  ///
  /// A picture that is not square is asked about -- the same question whether it
  /// came off disk or out of the collection -- and what is kept is stored as a
  /// picture of its own, so the one it was cut from is left exactly as it was.
  Future<String?> _settle(_Chosen chosen) async {
    final repository = ref.read(homeRepositoryProvider);
    final File? file = chosen.fromFile
        ? await ref.read(imageFilePickerProvider)()
        : ref.read(artworkFileProvider(chosen.path));
    if (file == null) {
      // Nothing was picked -- or what the collection says it has has gone from
      // the disk, and there is nothing to look at, so there is no choosing to
      // do: it is attached as it always was.
      return chosen.fromFile ? null : chosen.path;
    }
    if (!mounted) return null;

    final choice = await ref.read(squareChooserProvider)(context, file);
    return switch (choice) {
      NoPicture() => null,
      CroppedPicture(:final png) => repository.storePictureBytes(png),
      // Square already, or not something that could be cut: a file is stored
      // and a stored path is simply used.
      WholePicture() =>
        chosen.fromFile ? repository.storePicture(file) : chosen.path,
    };
  }

  static String _ordinal(int slot) =>
      [tr('first'), tr('second'), tr('third'), tr('fourth')][slot];
}

/// The quarters, laid out as they will be, each one a button.
class _QuadrantEditor extends StatelessWidget {
  const _QuadrantEditor({
    required this.collection,
    required this.choices,
    required this.onPick,
  });

  final HomeItemView collection;
  final List<HomeItemView> choices;
  final void Function(int slot) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final painted = collection.paintedCovers();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          collection.isSearch
              ? tr('{0} a quarter to choose what goes in it. A quarter left alone stays empty: a search has nothing of its own to fill it with.', [isTouch ? tr('Tap') : tr('Click')])
              : tr('{0} a quarter to choose what goes in it. Left alone, each one shows whatever is next in the collection.', [isTouch ? tr('Tap') : tr('Click')]),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: GridView.count(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (var slot = 0; slot < 4; slot++)
                    _Quarter(
                      cover: slot < painted.length ? painted[slot] : null,
                      pinned: slot < collection.quadrantPaths.length &&
                          collection.quadrantPaths[slot] != null,
                      onTap: choices.isEmpty ? null : () => onPick(slot),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Quarter extends StatelessWidget {
  const _Quarter({required this.cover, required this.pinned, this.onTap});

  final HomeCover? cover;
  final bool pinned;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = cover?.round ?? false ? 999.0 : 10.0;

    return Tooltip(
      message: pinned ? tr('Chosen by hand') : tr('Whatever comes next'),
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cover != null)
                Artwork(storedPath: cover!.path, borderRadius: radius)
              else
                Center(
                  child: Icon(Icons.add, color: scheme.onSurfaceVariant),
                ),
              if (pinned)
                Positioned(
                  right: 6,
                  top: 6,
                  child: _Badge(icon: Icons.push_pin, scheme: scheme),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The whole-tile picture. Clicking it is one way to change it; the other, the
/// Change it button, is in the dialog's footer.
class _SingleEditor extends StatelessWidget {
  const _SingleEditor({
    required this.collection,
    required this.choices,
    required this.onPick,
  });

  final HomeItemView collection;
  final List<HomeItemView> choices;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          collection.isSearch
              ? tr('One picture, filling the tile. Without a choice it shows a plain search mark.')
              : tr('One picture, filling the tile. Without a choice it shows the first one in the collection.'),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: Material(
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                color: theme.colorScheme.surfaceContainerHighest,
                child: InkWell(
                  onTap: onPick,
                  child: HomeArtwork(item: collection, radius: 12),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// What came back from the chooser.
typedef _Chosen = ({String? path, bool fromFile});

/// Picks one picture, from the collection or from disk.
///
/// The one currently in use wears a check, so opening this says what the
/// answer is now rather than only offering to change it.
class _ChooserDialog extends StatelessWidget {
  const _ChooserDialog({
    required this.title,
    required this.choices,
    required this.current,
    required this.allowAuto,
    this.emptyMessage = 'Nothing in here has a picture yet.',
  });

  final String title;
  final List<HomeItemView> choices;
  final String? current;

  /// What is said when there is nothing to choose from.
  final String emptyMessage;

  /// Whether "leave it to the collection" is an answer. It is for a quarter,
  /// which has something sensible to fall back to; it is not for the whole
  /// tile, where the fallback *is* the first picture anyway.
  final bool allowAuto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 520,
        height: 420,
        child: choices.isEmpty
            ? Center(
                child: Text(
                  tr(emptyMessage),
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              )
            : GridView.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 110,
                  childAspectRatio: 1,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: choices.length,
                itemBuilder: (context, index) {
                  final item = choices[index];
                  final chosen = item.imagePath == current;
                  final radius = item.kind.isRound ? 999.0 : 10.0;

                  return Tooltip(
                    message: item.title,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(radius),
                      onTap: () => Navigator.of(context)
                          .pop((path: item.imagePath, fromFile: false)),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Artwork(
                              storedPath: item.imagePath,
                              // The library's own vocabulary here too: a
                              // person is round in the picker as well, or the
                              // choice would not look like what it produces.
                              borderRadius: radius,
                              fallbackSeed: item.title,
                            ),
                          ),
                          if (chosen)
                            Positioned(
                              right: 4,
                              top: 4,
                              child: _Badge(
                                icon: Icons.check,
                                scheme: theme.colorScheme,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        if (allowAuto)
          TextButton(
            // Distinct from Cancel, which pops nothing: this is an answer,
            // and the answer is "stop pinning this one".
            onPressed: () =>
                Navigator.of(context).pop((path: null, fromFile: false)),
            child: Text(tr('Leave it automatic')),
          ),
        FilledButton.icon(
          onPressed: () =>
              Navigator.of(context).pop((path: null, fromFile: true)),
          icon: const Icon(Icons.folder_open_outlined, size: 18),
          label: Text(tr('Choose a file')),
        ),
      ],
    );
  }
}

/// A small filled mark in a picture's corner.
class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.scheme});

  final IconData icon;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
      child: Icon(icon, size: 14, color: scheme.onPrimary),
    );
  }
}
