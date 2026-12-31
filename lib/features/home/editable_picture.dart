import 'package:flutter/material.dart';

import '../../core/os/platform_support.dart';
import '../../domain/models/home_views.dart';
import 'home_artwork.dart';
import '../../l10n/tr.dart';

/// A panel's picture, with the way to change it laid over it.
///
/// On the artwork rather than beside it, the way the album grid puts play on
/// a cover and the editors put their camera button on a portrait: the thing
/// being changed is the thing you point at, and a button in the row would be
/// one more control competing with Add items and Play all for the eye.
///
/// Shared by the panel a collection opens and the one a search opens, which
/// both head themselves with the picture of the tile they grew out of.
///
/// Without [onPressed] it is only the picture: nothing is laid over it. That is
/// a group a search made up, which has no row to hold a picture of its own.
class EditablePicture extends StatefulWidget {
  const EditablePicture({super.key, required this.item, this.onPressed});

  final HomeItemView item;
  final VoidCallback? onPressed;

  @override
  State<EditablePicture> createState() => _EditablePictureState();
}

class _EditablePictureState extends State<EditablePicture> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onPressed = widget.onPressed;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      cursor: onPressed == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: SizedBox(
        width: 56,
        height: 56,
        child: Stack(
          fit: StackFit.expand,
          children: [
            HomeArtwork(item: widget.item, radius: 10),
            // Genuinely absent when there is nothing to press, rather than
            // parked invisible: a control that is never usable is not worth a
            // semantics node.
            if (onPressed != null && isTouch)
              // Nothing hovers under a finger, so the way in is always shown,
              // small enough to leave the picture to be seen.
              Tooltip(
                message: tr('Change picture'),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onPressed,
                    child: Align(
                      alignment: AlignmentDirectional.bottomEnd,
                      child: Container(
                        margin: const EdgeInsets.all(3),
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.82),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.image_outlined,
                          size: 14,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else if (onPressed != null)
              // Opacity rather than presence, and never `onPressed: null`:
              // adding and removing a button rewrites its semantics node
              // instead of updating it, which is what floods the Windows
              // accessibility bridge. alwaysIncludeSemantics keeps it
              // reachable without a pointer at all.
              AnimatedOpacity(
                opacity: _hovering ? 1 : 0,
                duration: const Duration(milliseconds: 140),
                alwaysIncludeSemantics: true,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onPressed,
                    child: Tooltip(
                      message: tr('Change picture'),
                      child: Icon(
                        Icons.edit_outlined,
                        size: 20,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
