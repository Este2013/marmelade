import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../core/os/platform_support.dart';
import '../data/repositories/library_repository.dart' show FavouriteKind;
import '../l10n/tr.dart';

/// What a favourite's button or menu entry says and shows, everywhere.
String favouriteLabel(bool isFavourite) =>
    isFavourite ? tr('Remove from favourites') : tr('Favourite');
IconData favouriteIcon(bool isFavourite) =>
    isFavourite ? Icons.favorite : Icons.favorite_border;

/// Lets a second tap on a song's row favourite it, under a finger.
///
/// A row plays on the first tap, and holding every tap back to see whether
/// another follows would make every song start later. So it depends on where the
/// tap lands:
///
///  * On the cover, or the number in its place, the tap waits: two of them only
///    favourite the song.
///  * On the rest of the row it plays at once. A second tap still favourites
///    the song, which is playing by then.
///
/// The row of the song that is playing waits everywhere. All a tap does there
/// is start it over, and giving a heart to what you hear should not.
///
/// With a mouse none of this happens: the heart is among the hover buttons.
class FavouriteTap extends ConsumerStatefulWidget {
  const FavouriteTap({
    super.key,
    required this.trackId,
    required this.isFavourite,
    required this.isCurrent,
    required this.coverWidth,
    required this.onTap,
    required this.builder,
    this.enabled,
  });

  final int trackId;
  final bool isFavourite;
  final bool isCurrent;

  /// How far from the start of the row its cover reaches.
  final double coverWidth;

  /// What one tap does.
  final VoidCallback onTap;

  /// Asked at each tap. False while taps mean something else, such as adding
  /// to a selection.
  final bool Function()? enabled;

  /// Builds the row, which has to report both to these.
  final Widget Function(GestureTapDownCallback onTapDown, VoidCallback onTap)
      builder;

  @override
  ConsumerState<FavouriteTap> createState() => _FavouriteTapState();
}

class _FavouriteTapState extends ConsumerState<FavouriteTap>
    with SingleTickerProviderStateMixin, _HeartPop {
  /// The row tapped last. A tap on another one takes over from a play that is
  /// still waiting, which would otherwise start after it.
  static _FavouriteTapState? _last;

  /// Runs for as long as another tap belongs with the one before.
  Timer? _window;

  /// Whether the taps of this window have favourited already. A third one is
  /// a finger that went on tapping, not a wish to play.
  var _done = false;
  var _downAt = 0.0;

  @override
  void didUpdateWidget(FavouriteTap old) {
    super.didUpdateWidget(old);
    // The list moved, and another song is under the finger.
    if (old.trackId != widget.trackId) _window?.cancel();
  }

  @override
  void dispose() {
    _window?.cancel();
    if (_last == this) _last = null;
    super.dispose();
  }

  void _tapped() {
    if (_last != this) _last?._window?.cancel();
    _last = this;
    if (!isTouch || !(widget.enabled?.call() ?? true)) return widget.onTap();

    if (_window?.isActive ?? false) {
      if (_done) return;
      _done = true;
      _window!.cancel();
      _window = Timer(kDoubleTapTimeout, () {});
      final on = !widget.isFavourite;
      setTrackFavourite(ref, widget.trackId, on);
      popHeart(on);
      return;
    }

    _done = false;
    final waits = widget.isCurrent || _downAt < widget.coverWidth;
    _window = Timer(kDoubleTapTimeout, () {
      if (waits && mounted) widget.onTap();
    });
    if (!waits) widget.onTap();
  }

  @override
  Widget build(BuildContext context) => withHeart(
        widget.builder((details) => _downAt = details.localPosition.dx, _tapped),
        size: 34,
      );
}

/// The cover of what is playing: two taps favourite the song, and a heart shows
/// over the picture.
class FavouriteCover extends ConsumerStatefulWidget {
  const FavouriteCover({super.key, required this.trackId, required this.builder});

  final int trackId;

  /// Given null where there is a mouse, or while it is not known yet whether
  /// the song is a favourite.
  final Widget Function(VoidCallback? onDoubleTap) builder;

  @override
  ConsumerState<FavouriteCover> createState() => _FavouriteCoverState();
}

class _FavouriteCoverState extends ConsumerState<FavouriteCover>
    with SingleTickerProviderStateMixin, _HeartPop {
  @override
  Widget build(BuildContext context) {
    final favourite = isTouch
        ? ref.watch(trackRowProvider(widget.trackId)).value?.isFavorite
        : null;
    return withHeart(
      widget.builder(
        favourite == null
            ? null
            : () {
                setTrackFavourite(ref, widget.trackId, !favourite);
                popHeart(!favourite);
              },
      ),
      size: 110,
      color: Colors.white,
    );
  }
}

/// The heart of one song, as a button.
class FavouriteButton extends ConsumerWidget {
  const FavouriteButton({super.key, required this.trackId});

  final int trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favourite = ref.watch(trackRowProvider(trackId)).value?.isFavorite ?? false;
    return IconButton(
      tooltip: favouriteLabel(favourite),
      visualDensity: VisualDensity.compact,
      onPressed: () => setTrackFavourite(ref, trackId, !favourite),
      icon: Icon(
        favouriteIcon(favourite),
        color: favourite ? Theme.of(context).colorScheme.primary : null,
      ),
    );
  }
}

Future<void> setTrackFavourite(WidgetRef ref, int trackId, bool on) => ref
    .read(libraryRepositoryProvider)
    .setFavourite(FavouriteKind.track, trackId, on);

/// Shows a heart over something for a moment: filled for a new favourite, an
/// outline for one that no longer is.
mixin _HeartPop<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  AnimationController? _heart;
  var _filled = true;

  static final _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.4, end: 1.15), weight: 20),
    TweenSequenceItem(tween: Tween(begin: 1.15, end: 1), weight: 12),
    TweenSequenceItem(tween: ConstantTween(1), weight: 68),
  ]);
  static final _opacity = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 12),
    TweenSequenceItem(tween: ConstantTween(1), weight: 53),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 35),
  ]);

  void popHeart(bool filled) {
    HapticFeedback.lightImpact();
    setState(() {
      _filled = filled;
      _heart ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 750),
      );
    });
    _heart!.forward(from: 0);
  }

  Widget withHeart(Widget child, {required double size, Color? color}) {
    if (!isTouch) return child;
    final heart = _heart;
    return Stack(
      alignment: Alignment.center,
      fit: StackFit.passthrough,
      children: [
        child,
        if (heart != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Center(
                  child: FadeTransition(
                    opacity: heart.drive(_opacity),
                    child: ScaleTransition(
                      scale: heart.drive(_scale),
                      child: Icon(
                        favouriteIcon(_filled),
                        size: size,
                        color: color ?? Theme.of(context).colorScheme.primary,
                        shadows: const [Shadow(blurRadius: 12, color: Colors.black45)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _heart?.dispose();
    super.dispose();
  }
}
