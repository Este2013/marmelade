import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'home_drag.dart';

/// Opens a panel that grows out of the thing that was clicked.
///
/// Shared by every panel the home page puts on top of itself -- a collection
/// expanding, an album opened from inside one -- so they all arrive the same
/// way. The growth point is what ties the panel to the tile: a dialog that
/// simply appears in the middle leaves you working out what you just opened.
///
/// [from] is the tile's own context, measured before the route is pushed
/// while that tile is certainly still laid out.
Future<T?> showHomeOverlay<T>(
  BuildContext from, {
  required String label,
  required WidgetBuilder builder,

  /// Something dropped on the darkened area surrounding the panel, for the
  /// one caller that means anything by it -- a collection's "take this out".
  /// Given the `ref` and a context of its own, rather than threading one in
  /// from outside: this background is built here, before [builder] has run
  /// and produced anything with state of its own to ask.
  void Function(WidgetRef ref, BuildContext context, HomeDrag dragged)?
      onDropOutside,

  /// Hovered on the darkened area without a drop, for [HomeLingerDropTarget]'s
  /// own linger delay. Ignored unless [onDropOutside] is also given --
  /// without a drop target there is nothing hovering means in the first
  /// place.
  VoidCallback? onLingerOutside,
}) {
  final box = from.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(from).context.findRenderObject() as RenderBox?;
  var origin = Alignment.center;
  if (box != null && box.hasSize && overlay != null && overlay.hasSize) {
    final centre = box.localToGlobal(box.size.center(Offset.zero));
    origin = Alignment(
      (centre.dx / overlay.size.width) * 2 - 1,
      (centre.dy / overlay.size.height) * 2 - 1,
    );
  }

  return showGeneralDialog<T>(
    context: from,
    barrierDismissible: true,
    barrierLabel: label,
    // Painted by us instead, when something can land on it: the framework's
    // own barrier is a separate layer this route does not build, and a
    // DragTarget has to be part of this tree to see anything dropped on it.
    barrierColor: onDropOutside == null
        ? Colors.black.withValues(alpha: 0.55)
        : Colors.transparent,
    transitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (context, animation, _) {
      final curve = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final card = FadeTransition(
        opacity: curve,
        child: ScaleTransition(
          // Anchored at the tile, so the panel reads as that tile opening
          // rather than as a dialog that happens to grow.
          alignment: origin,
          scale: Tween<double>(begin: 0.35, end: 1).animate(curve),
          child: builder(context),
        ),
      );
      if (onDropOutside == null) return card;
      return Stack(
        children: [
          // Fills the whole route, behind the card -- the only thing a drag
          // dropped outside the card can land on, and what actually darkens
          // now that the framework's own barrier is painted transparent.
          Positioned.fill(
            child: FadeTransition(
              opacity: curve,
              child: Consumer(
                builder: (context, ref, _) => _OutsideDropTarget(
                  onDrop: (dragged) => onDropOutside(ref, context, dragged),
                  onLinger: onLingerOutside ?? () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),
          card,
        ],
      );
    },
  );
}

/// The darkened area around a panel, standing in for the framework's own
/// (here invisible) `ModalBarrier` -- also a drop target, when dropping out
/// here is as meaningful as dropping on the panel's own close button.
/// Lingering instead of dropping just backs out, the same as the close
/// button's own linger -- see [HomeLingerDropTarget] and [onLingerOutside].
/// Tapping it still closes the panel outright, the same as the barrier it
/// replaces -- there is no drag to protect from a tap.
class _OutsideDropTarget extends StatelessWidget {
  const _OutsideDropTarget({required this.onDrop, required this.onLinger});

  final void Function(HomeDrag dragged) onDrop;
  final VoidCallback onLinger;

  @override
  Widget build(BuildContext context) {
    return HomeLingerDropTarget<HomeDrag>(
      onDrop: onDrop,
      onLinger: onLinger,
      builder: (context, hovering) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          color: Colors.black.withValues(alpha: hovering ? 0.7 : 0.55),
        ),
      ),
    );
  }
}

/// The card every home panel is drawn on.
///
/// One place, so a collection and an album opened from inside it are
/// visibly the same kind of thing rather than two dialogs that happen to be
/// stacked.
class HomeOverlayCard extends StatelessWidget {
  const HomeOverlayCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940, maxHeight: 720),
          child: Material(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            elevation: 12,
            child: child,
          ),
        ),
      ),
    );
  }
}
