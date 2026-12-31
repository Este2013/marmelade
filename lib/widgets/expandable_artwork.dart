import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../core/logging/app_log.dart';
import '../data/repositories/edit_repository.dart' show EditRepository, LinkRow;
import '../features/edit/crop_picture.dart';
import '../features/edit/link_icon.dart';
import '../features/edit/link_visuals.dart';
import '../features/edit/picture_section.dart' show imageFilePickerProvider;
import '../services/art/embedded_picture.dart';
import '../services/art/link_artwork_service.dart';
import 'artwork.dart';
import '../core/os/platform_support.dart';
import '../l10n/tr.dart';

/// What a picture belongs to.
enum PictureOwner { artist, album, track, playlist, copyright }

/// The artwork on a detail page: click to see it big, hover to change it.
///
/// Two jobs that belong together. The picture is the biggest thing on these
/// pages and it was the one thing you could not do anything with -- looking at
/// it properly meant opening the file, and changing it meant going to the
/// editor and finding the right section.
class ExpandableArtwork extends ConsumerStatefulWidget {
  const ExpandableArtwork({
    super.key,
    required this.storedPath,
    required this.size,
    required this.owner,
    required this.id,
    required this.title,
    this.borderRadius = 14,
    this.fallbackIcon = Icons.album_outlined,
    this.heroTag,
    this.editable = true,
    this.modifyLabel,
    this.hoverButton = true,
    this.pickFromCovers = const [],
    this.pickFromLinks = const [],
    this.onDoubleTap,
  });

  final String? storedPath;
  final double size;

  /// What two taps do. With this set, one tap opens the preview a moment later,
  /// once no other has followed.
  final VoidCallback? onDoubleTap;

  final PictureOwner owner;
  final int id;

  /// Named in the preview, and used to seed the placeholder colour.
  final String title;

  final double borderRadius;
  final IconData fallbackIcon;
  final String? heroTag;

  /// False where there is nothing to change -- a synthetic single, say.
  final bool editable;

  /// When set, a button of this name under the picture that changes it in one
  /// click -- straight to the picker, as the hover button does -- and the hover
  /// button over the picture's corner goes, being the same thing twice. The
  /// picture itself still opens the preview, where it can also be cropped or
  /// taken off.
  ///
  /// For an editor, where the picture is one part of a form and the way to
  /// change it should be a button to be found, not a corner to be hovered.
  final String? modifyLabel;

  /// False leaves the hover button off the picture's corner, for a place that
  /// already has its own buttons for changing it -- the track editor's stage
  /// card, whose hover buttons pick and remove. The picture still opens the
  /// preview.
  final bool hoverButton;

  /// Covers already on hand to choose from instead of browsing for a file --
  /// a playlist's own tracks' album art, say. Offered as a grid ahead of the
  /// file browser rather than instead of it: picking one is the fast path,
  /// browsing is still there for anything the playlist does not already
  /// carry.
  final List<String> pickFromCovers;

  /// Pages that might already show a picture of this thing -- an artist's own
  /// links. Same idea as [pickFromCovers] one step further out: the library
  /// knows where this artist lives on the internet, so the photo is usually a
  /// fetch away rather than something to go and find and save first.
  final List<LinkRow> pickFromLinks;

  @override
  ConsumerState<ExpandableArtwork> createState() => ExpandableArtworkState();
}

/// Public for [expand]: a card the picture sits in can open the preview from a
/// click anywhere on it, through a `GlobalKey<ExpandableArtworkState>`.
class ExpandableArtworkState extends ConsumerState<ExpandableArtwork> {
  var _hovering = false;
  var _busy = false;

  /// Opens the picker: whatever is already on hand -- covers from a
  /// playlist's own tracks, pages an artist links to -- plus a way to browse
  /// for a file. Straight to the file browser when there is nothing on hand,
  /// since a dialog with one button in it is a dialog for nothing.
  Future<void> _openPicker() async {
    if (widget.pickFromCovers.isEmpty && widget.pickFromLinks.isEmpty) {
      await _change();
      return;
    }
    final choice = await showDialog<_CoverChoice>(
      context: context,
      builder: (context) => _CoverPickerDialog(
        covers: widget.pickFromCovers,
        links: widget.pickFromLinks,
      ),
    );
    if (choice == null) return;
    switch (choice) {
      case _BrowseChoice():
        await _change();
      case _ExistingChoice(:final storedPath):
        await _pickExisting(storedPath);
      case _LinkChoice(:final link):
        await _pickFromLink(link);
    }
  }

  /// Fetches whatever picture [link]'s page shows for itself.
  ///
  /// Reports its own failures on screen rather than silently doing nothing:
  /// this reaches the network, so "the site refused" and "there is no picture
  /// there" are ordinary outcomes and the person needs to know which, to
  /// decide whether to try another link or go and find a file.
  Future<void> _pickFromLink(LinkRow link) async {
    if (_busy) return;
    // Read before anything is waited for: the page can be taken down while a
    // site is being asked or a crop is being chosen, and a ref is no use then.
    final repository = ref.read(editRepositoryProvider);
    final service = ref.read(linkArtworkServiceProvider);
    final chooser = ref.read(squareBytesChooserProvider);
    setState(() => _busy = true);
    try {
      final result = await service.fetch(
        link.url,
        // An artist's link can land on one of their releases, where the
        // picture on offer is a sleeve; anywhere else, a sleeve is
        // exactly what is being asked for.
        subject: widget.owner == PictureOwner.artist
            ? LinkArtworkSubject.artist
            : LinkArtworkSubject.release,
      );
      if (!mounted) return;

      switch (result) {
        case LinkArtworkMissing(:final reason):
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(reason)));
        case LinkArtworkFound(:final bytes, :final page):
          final source = result.describe();
          // A photo off a page is as likely as a file to be wider than a tile:
          // asked about the same way, before anything is stored.
          final choice = await chooser(context, bytes);
          final bool ok;
          switch (choice) {
            case NoPicture():
              AppLog.instance.info('picture from a link cancelled', fields: {
                ..._where,
                'page': '$page',
              });
              return;
            case WholePicture():
              ok = await _storeBytes(repository, bytes, source: source);
            case CroppedPicture(:final png):
              ok = await _storeBytes(repository, png, source: cutSource(source));
          }
          AppLog.instance.info('picture set from a link', fields: {
            ..._where,
            'page': '$page',
            'accepted': ok,
            'cut': choice is CroppedPicture,
          });
          if (!mounted) return;
          if (!ok) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'What ${page.host} offered could not be read as an image.',
                ),
              ),
            );
          }
      }
    } catch (error, stack) {
      AppLog.instance.error(
        'picture from a link failed',
        error: error,
        stack: stack,
        fields: {..._where, 'url': link.url},
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('That picture could not be set.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change() async {
    // Held across the picker too, not just the write that follows it.
    //
    // The Windows file dialog is modal to the whole app, and asking for a
    // second one while the first is open wedges it: no error, no log, nothing
    // on screen -- the app simply stops. A double-click on a small button is
    // enough to do it.
    if (_busy) {
      AppLog.instance.warn('picture picker already open', fields: _where);
      return;
    }
    // Read before the dialog is opened, for the same reason as everywhere a
    // ref is wanted after something is waited for.
    final pickFile = ref.read(imageFilePickerProvider);
    setState(() => _busy = true);

    try {
      AppLog.instance.info('picture picker opening', fields: _where);
      // The filter is a convenience, not a guarantee: the store rejects
      // whatever it cannot decode, and that is what actually protects the
      // library.
      final file = await pickFile();
      AppLog.instance.info('picture picker closed', fields: {
        ..._where,
        'picked': file?.path,
      });
      if (file == null || !mounted) return;
      await _apply(file);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Reuses a cover already stored for one of the playlist's own tracks.
  ///
  /// The store is content-addressed (see `ArtStore`), so pointing the
  /// playlist at a file it already holds costs nothing on disk and cannot end
  /// up duplicated -- this is the same write [_change] does, just fed a file
  /// that was never browsed for.
  Future<void> _pickExisting(String storedPath) async {
    if (_busy) {
      AppLog.instance.warn('picture picker already open', fields: _where);
      return;
    }
    setState(() => _busy = true);
    try {
      final file = ref.read(artStoreProvider).fileFor(storedPath);
      await _apply(file);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Writes [file] as this thing's picture, asking first which part of it to
  /// keep when it is not square. Assumes [_busy] is already set by the caller,
  /// which is what keeps a second picker from opening mid-write.
  ///
  /// A picture that is cut is stored as a picture of its own and [file] is left
  /// as it was -- which matters most for one taken from the library's own
  /// store, where it may be somebody else's picture too.
  Future<void> _apply(File file) async {
    try {
      final repository = ref.read(editRepositoryProvider);
      final chooser = ref.read(squareChooserProvider);

      final choice = await chooser(context, file);
      final bool ok;
      switch (choice) {
        case NoPicture():
          // Backed out of choosing the part: no picture, and nothing to report.
          AppLog.instance.info('picture crop cancelled', fields: _where);
          return;
        case WholePicture():
          ok = await _storeFile(repository, file);
        case CroppedPicture(:final png):
          ok = await _storeBytes(repository, png, source: cutSource(file.path));
      }
      AppLog.instance.info('picture set', fields: {
        ..._where,
        'accepted': ok,
        'cut': choice is CroppedPicture,
      });
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('That file could not be read as an image.')),
          ),
        );
      }
    } catch (error, stack) {
      // Logged rather than swallowed: this runs from a button that otherwise
      // just stops working, and a failure with no trace of it is the hardest
      // kind to chase.
      AppLog.instance.error(
        'picture change failed',
        error: error,
        stack: stack,
        fields: _where,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('That picture could not be set.'))),
        );
      }
    }
  }

  /// Points this thing at [file], whole, as the picture it was chosen as.
  Future<bool> _storeFile(EditRepository repository, File file) =>
      switch (widget.owner) {
        PictureOwner.artist => repository.setArtistPicture(widget.id, file),
        PictureOwner.album => repository.setAlbumPicture(widget.id, file),
        PictureOwner.track => repository.setTrackPicture(widget.id, file),
        PictureOwner.playlist => repository.setPlaylistPicture(widget.id, file),
        PictureOwner.copyright =>
          repository.setCopyrightPicture(widget.id, file),
      };

  /// Points this thing at [bytes] that never were a file here: fetched from a
  /// page, or the part somebody kept of a picture. [source] is what the image
  /// row will say about where they came from.
  Future<bool> _storeBytes(
    EditRepository repository,
    Uint8List bytes, {
    required String source,
  }) =>
      switch (widget.owner) {
        PictureOwner.artist => repository.setArtistPictureFromBytes(
            widget.id, bytes, source: source),
        PictureOwner.album => repository.setAlbumPictureFromBytes(
            widget.id, bytes, source: source),
        PictureOwner.track => repository.setTrackPictureFromBytes(
            widget.id, bytes, source: source),
        PictureOwner.playlist => repository.setPlaylistPictureFromBytes(
            widget.id, bytes, source: source),
        PictureOwner.copyright => repository.setCopyrightPictureFromBytes(
            widget.id, bytes, source: source),
      };

  /// What the log lines are about, so a freeze names its own button.
  Map<String, Object?> get _where => {
        'owner': widget.owner.name,
        'id': widget.id,
        'title': widget.title,
      };

  /// Asks again which part of the picture in use to keep, and makes what is
  /// chosen the picture.
  ///
  /// It is cut from the picture as the library holds it, which is all there is:
  /// one that was cut before is only the part that was kept, so there is no more
  /// of it to choose from than that. To start again from the whole of it, change
  /// the picture and choose the file.
  ///
  /// Holds [_busy] across the question, like every other way in: the hover button
  /// is a spinner meanwhile, and a second press cannot open a second dialog.
  Future<void> _crop() async {
    final path = widget.storedPath;
    if (path == null) return;
    if (_busy) {
      AppLog.instance.warn('picture crop already open', fields: _where);
      return;
    }
    // Read before anything is waited for, as everywhere a ref is wanted after
    // something is.
    final repository = ref.read(editRepositoryProvider);
    final chooser = ref.read(recropChooserProvider);
    final file = ref.read(artStoreProvider).fileFor(path);
    setState(() => _busy = true);

    try {
      final choice = await chooser(context, file);
      switch (choice) {
        case NoPicture():
          // Backed out, or kept all of it: the picture stays as it is.
          AppLog.instance.info('picture crop left as it was', fields: _where);
        case WholePicture():
          AppLog.instance.warn('picture could not be opened to crop',
              fields: {..._where, 'file': file.path});
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('That picture could not be opened to crop it.'),
              ),
            );
          }
        case CroppedPicture(:final png):
          final ok = await _storeBytes(repository, png, source: cutSource(file.path));
          AppLog.instance.info('picture cropped', fields: {..._where, 'accepted': ok});
          if (mounted && !ok) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('That picture could not be set.')),
            );
          }
      }
    } catch (error, stack) {
      AppLog.instance.error(
        'picture crop failed',
        error: error,
        stack: stack,
        fields: _where,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('That picture could not be set.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Makes the cover inside this album's or song's own music file the picture,
  /// asking which part to keep when it is not square, like every other way in.
  ///
  /// The way back when the picture in use is not the one in the files: a scan
  /// never replaces a picture something already has.
  Future<void> _readFromFile() async {
    if (_busy) {
      AppLog.instance.warn('picture picker already open', fields: _where);
      return;
    }
    final repository = ref.read(editRepositoryProvider);
    final reader = ref.read(embeddedPictureReaderProvider);
    final chooser = ref.read(squareBytesChooserProvider);
    setState(() => _busy = true);

    void tell(String message) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    }

    try {
      final found = widget.owner == PictureOwner.album
          ? await reader.forAlbum(widget.id)
          : await reader.forTrack(widget.id);
      AppLog.instance.info('picture read from a music file', fields: {
        ..._where,
        'file': found?.fileName,
      });
      if (!mounted) return;
      if (found == null) {
        tell(widget.owner == PictureOwner.album
            ? tr('None of this album\'s music files has a picture in it.')
            : tr('This song\'s music file has no picture in it.'));
        return;
      }

      final source = 'embedded in ${found.fileName}';
      final choice = await chooser(context, found.bytes);
      final bool ok;
      switch (choice) {
        case NoPicture():
          return;
        case WholePicture():
          ok = await _storeBytes(repository, found.bytes, source: source);
        case CroppedPicture(:final png):
          ok = await _storeBytes(repository, png, source: cutSource(source));
      }
      if (!ok) tell(tr('The picture in {0} could not be read as an image.', [found.fileName]));
    } on MusicFilesUnreadable {
      tell(widget.owner == PictureOwner.album
          ? tr('This album\'s music files could not be read.')
          : tr('This song\'s music file could not be read.'));
    } catch (error, stack) {
      AppLog.instance.error(
        'picture from a music file failed',
        error: error,
        stack: stack,
        fields: _where,
      );
      tell(tr('That picture could not be set.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    final repository = ref.read(editRepositoryProvider);
    switch (widget.owner) {
      case PictureOwner.artist:
        await repository.clearArtistPicture(widget.id);
      case PictureOwner.album:
        await repository.clearAlbumPicture(widget.id);
      case PictureOwner.track:
        await repository.clearTrackPicture(widget.id);
      case PictureOwner.playlist:
        await repository.clearPlaylistPicture(widget.id);
      case PictureOwner.copyright:
        await repository.clearCopyrightPicture(widget.id);
    }
  }

  /// Opens the big preview, with what can be done to the picture under it.
  void expand() {
    showDialog<void>(
      context: context,
      // Barrier rather than a route: the point is to look at the picture over
      // the page, not to navigate somewhere.
      barrierColor: Colors.black.withValues(alpha: 0.86),
      builder: (context) => _PreviewOverlay(
        storedPath: widget.storedPath,
        title: widget.title,
        fallbackIcon: widget.fallbackIcon,
        onChange: widget.editable ? _openPicker : null,
        // Only albums and songs have music files of their own.
        onReadFromFile: widget.editable &&
                (widget.owner == PictureOwner.album || widget.owner == PictureOwner.track)
            ? _readFromFile
            : null,
        // Both need a picture to work on, and neither is for a thing that
        // cannot be changed.
        onCrop: widget.editable && widget.storedPath != null ? _crop : null,
        onClear: widget.editable && widget.storedPath != null ? _clear : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final modify = widget.modifyLabel;

    final picture = MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      cursor: SystemMouseCursors.click,
      child: Stack(
        children: [
          GestureDetector(
            onTap: expand,
            onDoubleTap: widget.onDoubleTap,
            child: Artwork(
              storedPath: widget.storedPath,
              size: widget.size,
              borderRadius: widget.borderRadius,
              fallbackSeed: widget.title,
              fallbackIcon: widget.fallbackIcon,
              heroTag: widget.heroTag,
            ),
          ),
          if (widget.editable && widget.hoverButton && modify == null)
            Positioned(
              right: 8,
              bottom: 8,
              child: AnimatedOpacity(
                opacity: _hovering || isTouch ? 1 : 0,
                duration: const Duration(milliseconds: 140),
                // Kept in the tree at zero opacity. Adding and removing an
                // interactive node on every hover is what floods the Windows
                // accessibility bridge, and a screen reader should reach this
                // without needing a pointer.
                alwaysIncludeSemantics: true,
                child: Tooltip(
                  message: tr('Change the picture'),
                  child: Material(
                    color: scheme.primaryContainer,
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _busy ? null : _openPicker,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: _busy
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: scheme.onPrimaryContainer,
                                ),
                              )
                            : Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: scheme.onPrimaryContainer,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (modify == null || !widget.editable) return picture;

    // The picture, which opens the preview, and under it the button that
    // changes it without one.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        picture,
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : _openPicker,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.edit_outlined, size: 18),
          label: Text(modify),
        ),
      ],
    );
  }
}

/// The picture, as big as the window allows, with its name and what can be done
/// to it on one row beneath, exactly as wide as the picture is.
///
/// One row because that is where the eye already is: the controls used to be a
/// button floating over a corner of the picture, hiding the part of it somebody
/// was looking at, and a second line of text buttons under a centred name.
class _PreviewOverlay extends StatelessWidget {
  const _PreviewOverlay({
    required this.storedPath,
    required this.title,
    required this.fallbackIcon,
    this.onChange,
    this.onReadFromFile,
    this.onCrop,
    this.onClear,
  });

  final String? storedPath;
  final String title;
  final IconData fallbackIcon;
  final VoidCallback? onChange;
  final VoidCallback? onReadFromFile;
  final VoidCallback? onCrop;
  final VoidCallback? onClear;

  /// The gap between the picture and the row.
  static const _gap = 12.0;

  /// How tall the row is at the normal text size: a button, which a name of two
  /// lines is as tall as. Larger text makes the name, and so the row, taller.
  static const _rowHeight = 48.0;

  /// How wide the row has to be, at the normal text size, for the button that
  /// changes the picture to carry its words as well as its icon. Narrower, the
  /// name would be left with a few letters.
  static const _roomForWords = 440.0;

  /// Asks before the picture is taken off, then closes the preview and does it.
  ///
  /// Remove sits a finger's width from Close, and there is no undo -- so it asks.
  Future<void> _confirmRemove(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Remove the picture?')),
        content: Text(
          tr('"{0}" stops using this picture. Your music files are not touched, and you can choose a picture again at any time.', [title]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Remove')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    Navigator.of(context).pop();
    onClear!();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // The whole surface dismisses, not just the barrier outside the dialog.
    // The dialog is mostly empty space around a square picture, and clicking
    // that space is indistinguishable from clicking the barrier -- so it has to
    // do the same thing.
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      behavior: HitTestBehavior.opaque,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(32),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Larger text needs more room for the same words, both across the
            // row and down it.
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final below = _gap + math.max(_rowHeight, _rowHeight * textScale);

            // Square, bounded by whichever axis runs out first, and never
            // enlarged past what the window can show. The row beneath it is
            // taken off the height first, with a little over.
            final side = (constraints.maxHeight - below - 8)
                .clamp(160.0, constraints.maxWidth)
                .toDouble();
            final compact = side < _roomForWords * textScale;

            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Absorbs the tap: clicking the picture is looking at it, not
                // dismissing it.
                GestureDetector(
                  onTap: () {},
                  child: Artwork(
                    storedPath: storedPath,
                    size: side,
                    borderRadius: 18,
                    fallbackSeed: title,
                    fallbackIcon: fallbackIcon,
                  ),
                ),
                const SizedBox(height: _gap),
                SizedBox(
                  width: side,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (onChange != null) ...[
                        _changeButton(context, compact: compact),
                        const SizedBox(width: 4),
                      ],
                      if (onReadFromFile != null || onCrop != null || onClear != null)
                        _moreButton(context),
                      IconButton(
                        tooltip: tr('Close'),
                        color: Colors.white70,
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Everything else that can be done to the picture, behind one button: they
  /// are done far less often than changing it, and three icons in a row beside
  /// Close had to be told apart by their tooltips.
  Widget _moreButton(BuildContext context) {
    void closeThen(VoidCallback action) {
      Navigator.of(context).pop();
      action();
    }

    return PopupMenuButton<VoidCallback>(
      key: const Key('picture-more'),
      tooltip: tr('More'),
      iconColor: Colors.white70,
      icon: const Icon(Icons.more_horiz),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        if (onReadFromFile != null)
          PopupMenuItem(
            value: () => closeThen(onReadFromFile!),
            child: ListTile(
              leading: Icon(Icons.audio_file_outlined),
              title: Text(tr('Read from the music file')),
            ),
          ),
        if (onCrop != null)
          PopupMenuItem(
            value: () => closeThen(onCrop!),
            child: ListTile(
              leading: Icon(Icons.crop),
              title: Text(tr('Crop the picture')),
            ),
          ),
        if (onClear != null)
          PopupMenuItem(
            value: () => _confirmRemove(context),
            child: ListTile(
              leading: Icon(Icons.hide_image_outlined),
              title: Text(tr('Remove it')),
            ),
          ),
      ],
    );
  }

  /// The button that opens the picker, closing the preview first: the picker is
  /// a page's business, and the preview is only a window over it.
  Widget _changeButton(BuildContext context, {required bool compact}) {
    void change() {
      Navigator.of(context).pop();
      onChange!();
    }

    const icon = Icon(Icons.image_outlined, size: 18);
    // The words are the point of the button, so they go last and only when
    // there is no room: an icon alone says it with a tooltip.
    return compact
        ? Tooltip(
            message: tr('Change the picture'),
            child: FilledButton(onPressed: change, child: icon),
          )
        : FilledButton.icon(
            onPressed: change,
            icon: icon,
            label: Text(tr('Change the picture')),
          );
  }
}

/// What the picker was asked for.
sealed class _CoverChoice {
  const _CoverChoice();
}

class _ExistingChoice extends _CoverChoice {
  const _ExistingChoice(this.storedPath);
  final String storedPath;
}

class _BrowseChoice extends _CoverChoice {
  const _BrowseChoice();
}

class _LinkChoice extends _CoverChoice {
  const _LinkChoice(this.link);
  final LinkRow link;
}

/// What is already on hand -- covers from the playlist's own tracks, pages
/// the artist links to -- with a way to browse for a file instead.
class _CoverPickerDialog extends StatelessWidget {
  const _CoverPickerDialog({this.covers = const [], this.links = const []});

  final List<String> covers;
  final List<LinkRow> links;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return AlertDialog(
      title: Text(tr('Choose a picture')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              switch ((covers.isNotEmpty, links.isNotEmpty)) {
                (true, true) =>
                  tr('From a cover already here, from one of the links, or browse for a file.'),
                (false, true) =>
                  tr('Try one of this artist\'s own pages, or browse for a file.'),
                _ => tr('From a cover already in this playlist, or browse for a file.'),
              },
              style: muted,
            ),
            if (links.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final link in links)
                    // The site's own badge on the button: which page a photo
                    // comes from is the whole decision being made here, and
                    // "Bandcamp" and "YouTube" are not interchangeable.
                    ActionChip(
                      avatar: LinkIcon(kind: link.kind, url: link.url, size: 18),
                      label: Text(link.label ?? linkKindLabel(link.kind)),
                      onPressed: () =>
                          Navigator.of(context).pop(_LinkChoice(link)),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('Fetches whatever picture that page shows for itself.'),
                  style: muted,
                ),
              ),
            ],
            if (covers.isNotEmpty) ...[
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final cover in covers)
                        _CoverTile(
                          storedPath: cover,
                          onTap: () => Navigator.of(context)
                              .pop(_ExistingChoice(cover)),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.of(context).pop(const _BrowseChoice()),
          icon: const Icon(Icons.folder_open_outlined, size: 18),
          label: Text(tr('Browse for a file...')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }
}

class _CoverTile extends StatelessWidget {
  const _CoverTile({required this.storedPath, required this.onTap});

  final String storedPath;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Artwork(storedPath: storedPath, size: 72, borderRadius: 8),
        ),
      ),
    );
  }
}
