import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../services/audio/playback_engine.dart';
import '../../services/audio/player_controller.dart';
import '../../widgets/artwork.dart';
import '../../widgets/halo_button.dart';
import '../../widgets/spectrum_bars.dart';
import '../../widgets/time_text.dart';
import '../../core/os/platform_support.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// The persistent player strip along the bottom of the window.
///
/// Tapping anywhere that is not a control opens the full now-playing view, so
/// the bar doubles as the entry point to it.
class PlayerBar extends ConsumerWidget {
  const PlayerBar({
    super.key,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onOpenQueue,
  });

  /// Whether the now-playing shade is currently drawn up over the content.
  final bool expanded;

  /// Opens the shade, or closes it when it is already up.
  final VoidCallback onToggleExpanded;

  /// Opens the shade with the queue panel showing.
  final VoidCallback onOpenQueue;

  static const height = 84.0;

  /// On a phone, while the shade is down: a cover, a name and two buttons.
  static const compactHeight = 64.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerProvider);
    final scheme = Theme.of(context).colorScheme;
    if (isCompact(context)) return _buildCompact(context, player, scheme);

    return Material(
      color: scheme.surfaceContainer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SeekBar(),
          SizedBox(
            height: height,
            child: Stack(
              children: [
                // The visualiser sits behind the controls as a semi-transparent
                // band, so it reads as ambience rather than as a widget
                // competing with the buttons.
                if (player.isPlaying)
                  const Positioned.fill(
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                        child: Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: SpectrumBars(
                            opacity: 0.22,
                            alignment: Alignment.bottomCenter,
                          ),
                        ),
                      ),
                    ),
                  ),
                // Filling the stack, not merely sitting in it: a plain child
                // is aligned to the top and sized to its tallest child, so
                // with no artwork to set the height the play button rode up
                // against the top edge of the bar.
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: _NowPlayingSummary(onTap: onToggleExpanded),
                        ),
                        const _TransportControls(),
                        Expanded(
                          child: _RightControls(
                            expanded: expanded,
                            onToggleExpanded: onToggleExpanded,
                            onOpenQueue: onOpenQueue,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The phone's bar. A strip under the page that opens the shade, which it
  /// then turns into the controls of.
  ///
  /// Dragging it up or down does the same as tapping it, since a sheet coming
  /// up from the bottom edge is something people pull at.
  Widget _buildCompact(
    BuildContext context,
    PlayerSnapshot player,
    ColorScheme scheme,
  ) {
    return GestureDetector(
      onVerticalDragEnd: (details) {
        final speed = details.primaryVelocity ?? 0;
        if (speed < -_flick && !expanded || speed > _flick && expanded) {
          onToggleExpanded();
        }
      },
      child: Material(
        color: scheme.surfaceContainer,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: expanded
                ? const [
                    Padding(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
                      child: _SeekBar(),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(20, 2, 20, 0),
                      child: _PositionEnds(),
                    ),
                    SizedBox(
                      height: 76,
                      child: Center(child: _TransportControls(spread: true)),
                    ),
                  ]
                : [
                    const _SeekBar(),
                    SizedBox(
                      height: compactHeight,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6, right: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: _NowPlayingSummary(
                                onTap: onToggleExpanded,
                              ),
                            ),
                            const _MiniTransport(),
                          ],
                        ),
                      ),
                    ),
                  ],
          ),
        ),
      ),
    );
  }

  /// Slower than this, in pixels a second, is a finger settling, not a flick.
  static const _flick = 200.0;
}

/// Plays or pauses, and skips: what fits beside a name on a phone, or in a
/// window as narrow as one.
class _MiniTransport extends ConsumerWidget {
  const _MiniTransport();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerProvider);
    final controller = ref.read(playerProvider.notifier);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // A phone has keys for this, a small window does not.
        if (isDesktop)
          _VolumeControl(value: player.volume, onChanged: controller.setVolume),
        _PlayPauseButton(
          isPlaying: player.isPlaying,
          isLoading: player.status == PlaybackStatus.loading,
          enabled: player.hasTrack || player.hasQueue,
          onPressed: controller.togglePlayPause,
          size: 44,
        ),
        IconButton(
          tooltip: tr('Next'),
          onPressed: player.canGoNext ? () => controller.next() : null,
          icon: const Icon(Icons.skip_next),
        ),
      ],
    );
  }
}

/// How far in the track is and how long it is, at either end of the seek bar.
class _PositionEnds extends ConsumerWidget {
  const _PositionEnds();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final position = ref.watch(playbackPositionProvider).value ?? Duration.zero;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // Out of the semantics for the reason [_PositionLabel] is.
    return ExcludeSemantics(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(formatDuration(position), style: style),
          Text(formatDuration(duration), style: style),
        ],
      ),
    );
  }
}

/// Title, artist and artwork for the current track.
class _NowPlayingSummary extends ConsumerWidget {
  const _NowPlayingSummary({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerProvider);
    final track = player.current;
    final theme = Theme.of(context);

    if (track == null) {
      // A placeholder the size of a cover, and no caption. The bar only exists
      // when there is something queued, so a label saying so is a sentence
      // nobody needs to read twice -- and giving the row its full height here
      // is what keeps the transport centred either way.
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            Artwork(
              storedPath: null,
              size: isCompact(context) ? 44 : 56,
              borderRadius: 6,
              fallbackIcon: Icons.music_note_outlined,
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            Artwork(
              storedPath: track.imagePath,
              size: isCompact(context) ? 44 : 56,
              borderRadius: 6,
              fallbackSeed: track.albumTitle ?? track.title,
              heroTag: 'now-playing-art',
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artistLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// Previous, play/pause, next.
class _TransportControls extends ConsumerWidget {
  const _TransportControls({this.spread = false});

  /// Across the whole width, with larger buttons, for a bar that holds nothing
  /// else.
  final bool spread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerProvider);
    final controller = ref.read(playerProvider.notifier);

    final skipSize = spread ? 36.0 : null;

    return Row(
      mainAxisSize: spread ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: spread
          ? MainAxisAlignment.spaceEvenly
          : MainAxisAlignment.start,
      children: [
        HaloButton(
          tooltip: tr('Shuffle the queue once'),
          active: player.isShuffled,
          onPressed: player.hasQueue
              ? controller.toggleShuffle
              : null,
          icon: Icons.shuffle,
        ),
        IconButton(
          tooltip: tr('Previous'),
          iconSize: skipSize,
          onPressed: player.hasTrack ? controller.previous : null,
          icon: const Icon(Icons.skip_previous),
        ),
        const SizedBox(width: 4),
        _PlayPauseButton(
          isPlaying: player.isPlaying,
          isLoading: player.status == PlaybackStatus.loading,
          enabled: player.hasTrack || player.hasQueue,
          onPressed: controller.togglePlayPause,
          size: spread ? 64 : 48,
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: tr('Next'),
          iconSize: skipSize,
          onPressed: player.canGoNext ? () => controller.next() : null,
          icon: const Icon(Icons.skip_next),
        ),
        HaloButton(
          active: player.repeat != QueueRepeat.off,
          tooltip: switch (player.repeat) {
            QueueRepeat.off => tr('Repeat off'),
            QueueRepeat.all => tr('Repeat queue'),
            QueueRepeat.one => tr('Repeat track'),
          },
          onPressed: controller.cycleRepeat,
          icon: player.repeat == QueueRepeat.one ? Icons.repeat_one : Icons.repeat,
        ),
      ],
    );
  }
}

/// A filled play button whose glyph animates between play and pause.
class _PlayPauseButton extends StatefulWidget {
  const _PlayPauseButton({
    required this.isPlaying,
    required this.enabled,
    required this.onPressed,
    this.isLoading = false,
    this.size = 48,
  });

  final bool isPlaying;

  /// The song is still being opened.
  final bool isLoading;
  final bool enabled;
  final VoidCallback onPressed;
  final double size;

  @override
  State<_PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<_PlayPauseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    duration: const Duration(milliseconds: 220),
    vsync: this,
    value: widget.isPlaying ? 1 : 0,
  );

  @override
  void didUpdateWidget(_PlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      widget.isPlaying ? _controller.forward() : _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.isPlaying ? tr('Pause') : tr('Play'),
      child: Material(
        color: widget.enabled ? scheme.primary : scheme.surfaceContainerHighest,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: widget.enabled ? widget.onPressed : null,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: Center(
              child: widget.isLoading
                  ? SizedBox.square(
                      dimension: widget.size > 48 ? 28 : 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: scheme.onPrimary,
                      ),
                    )
                  : AnimatedIcon(
                      icon: AnimatedIcons.play_pause,
                      progress: _controller,
                      size: widget.size > 48 ? 36 : 28,
                      color: widget.enabled
                          ? scheme.onPrimary
                          : scheme.onSurfaceVariant,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Volume, queue and expand controls.
class _RightControls extends ConsumerWidget {
  const _RightControls({
    required this.expanded,
    required this.onToggleExpanded,
    required this.onOpenQueue,
  });

  final bool expanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onOpenQueue;

  /// What an icon button takes.
  static const _button = 48.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(playerProvider);
    final controller = ref.read(playerProvider.notifier);

    return LayoutBuilder(
      builder: (context, constraints) => _row(player, controller, constraints.maxWidth),
    );
  }

  /// The position gives way first, here when there is no room for it and
  /// while the volume slider is out. Then the button that opens now playing,
  /// which the name of the song does as well.
  Widget _row(PlayerSnapshot player, PlayerController controller, double width) {
    final showExpand = !isDesktop || width >= 3 * _button + _VolumeControl.sliderWidth;
    final sliderRoom = width - (showExpand ? 3 : 2) * _button;
    return Row(
      children: [
        const Expanded(child: _PositionLabel()),
        // Volume keys do this where there are any, and the slider needs a
        // pointer to come out at all.
        if (isDesktop)
          _VolumeControl(
            value: player.volume,
            onChanged: controller.setVolume,
            room: sliderRoom,
          ),
        IconButton(
          // The count lives in the tooltip rather than a badge. A red dot on a
          // control that is not a notification reads as an alert about
          // nothing, and it sat there permanently.
          tooltip: tr('Play queue ({0})', [pluralize(player.queue.length, 'track')]),
          onPressed: onOpenQueue,
          icon: const Icon(Icons.queue_music),
        ),
        if (showExpand) IconButton(
          // Distinct from the shade's own close button, which does the same
          // thing from the other corner. Two controls with one label is
          // ambiguous to read out, and there is a real difference in feel:
          // this one folds the shade back into the bar it came from.
          tooltip: expanded ? tr('Hide now playing') : tr('Open now playing'),
          // Enabled whenever there is anything to look at. Requiring a loaded
          // track meant a restored queue could not be opened before pressing
          // play, which is the one moment you most want to look at it.
          onPressed: player.hasTrack || player.hasQueue
              ? onToggleExpanded
              : null,
          // Rotates rather than swapping glyphs, so the button reads as the
          // same control in two states instead of two different buttons.
          icon: AnimatedRotation(
            turns: expanded ? 0.5 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: const Icon(Icons.expand_less),
          ),
        ),
      ],
    );
  }
}

/// "1:23 / 4:56", updated from the position stream only.
class _PositionLabel extends ConsumerWidget {
  const _PositionLabel();

  /// Between the time and the buttons after it.
  static const _gap = 12.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final position = ref.watch(playbackPositionProvider).value ?? Duration.zero;
    if (duration == Duration.zero) return const SizedBox.shrink();

    // Excluded from semantics: it changes twelve times a second, and the seek
    // bar beside it already announces the position -- coarsely, on purpose.
    // Two nodes racing to say the same thing is what the accessibility bridge
    // cannot keep up with.
    final text = TextSpan(
      text: '${formatDuration(position)} / ${formatDuration(duration)}',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final painter = TextPainter(
            text: text,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final needed = painter.width + _gap;
          painter.dispose();
          // All of it or none: half a time says something else.
          if (constraints.maxWidth < needed) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(right: _gap),
            child: Text.rich(text, textAlign: TextAlign.end, maxLines: 1),
          );
        },
      ),
    );
  }
}

/// A speaker icon that expands into a slider on hover.
class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.value,
    required this.onChanged,
    this.room = sliderWidth,
  });

  static const sliderWidth = 96.0;

  final double value;
  final ValueChanged<double> onChanged;

  /// How wide the slider may get.
  final double room;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Row(
        children: [
          IconButton(
            tooltip: widget.value == 0 ? tr('Unmute') : tr('Mute'),
            onPressed: () => widget.onChanged(widget.value == 0 ? 0.7 : 0),
            icon: Icon(switch (widget.value) {
              0 => Icons.volume_off,
              < 0.4 => Icons.volume_down,
              _ => Icons.volume_up,
            }),
          ),
          // Expanding on hover keeps the bar uncluttered while leaving the
          // slider one movement away rather than behind a menu.
          //
          // The collapsed state must leave the slider out of the tree, not
          // keep it at zero width. A zero-area Slider is a control that
          // cannot be seen, pointed at or described, and Windows'
          // accessibility bridge rejects the node it produces: the update is
          // dropped with "will not be in the tree and is not the new root",
          // the bridge's tree diverges from Flutter's, and the process dies
          // in native code on the next full semantics rebuild -- which is
          // what dragging the window to another monitor triggers. The
          // symptom was a hard, silent crash with nothing in the Dart log.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: _hovering
                ? SizedBox(
                    width: widget.room.clamp(0, _VolumeControl.sliderWidth),
                    child: SliderTheme(
                      data: SliderThemeData(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 12,
                        ),
                      ),
                      child: Slider(
                        value: widget.value,
                        onChanged: widget.onChanged,
                      ),
                    ),
                  )
                : const SizedBox(width: 0, height: 24),
          ),
        ],
      ),
    );
  }
}

/// The scrub bar across the top of the player.
class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar();

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  /// Set while dragging, so the thumb follows the pointer instead of snapping
  /// back to whatever the engine last reported.
  double? _dragValue;

  /// How coarsely the position is reported to the accessibility tree.
  ///
  /// The playhead moves twelve times a second, and a Slider rebuilds its
  /// semantics node every time its value changes. On Windows that meant twelve
  /// semantics updates a second, which the accessibility bridge cannot keep up
  /// with while the tree is also being rebuilt -- moving the window to another
  /// monitor produced around 155 "Nodes left pending by the update" errors and
  /// left the bridge's tree out of step with Flutter's. That divergence is
  /// exactly what used to end in a hard crash.
  ///
  /// Five seconds is also simply better to listen to: a value announced twelve
  /// times a second tells you nothing.
  static const _semanticsStep = Duration(seconds: 5);

  /// How far the increase and decrease actions move the playhead.
  static const _seekStep = Duration(seconds: 10);

  void _seekTo(Duration position, Duration duration) {
    final clamped = position < Duration.zero
        ? Duration.zero
        : (position > duration ? duration : position);
    ref.read(playerProvider.notifier).seek(clamped);
  }

  @override
  Widget build(BuildContext context) {
    final duration = ref.watch(playerProvider.select((s) => s.duration));
    final position = ref.watch(playbackPositionProvider).value ?? Duration.zero;
    final scheme = Theme.of(context).colorScheme;

    final totalMs = duration.inMilliseconds;
    final value =
        _dragValue ??
        (totalMs == 0
            ? 0.0
            : (position.inMilliseconds / totalMs).clamp(0.0, 1.0));

    // Quantised, so this node changes every five seconds instead of every
    // eighty milliseconds. The bar the eye sees is still smooth.
    final announced = Duration(
      seconds:
          (position.inSeconds ~/ _semanticsStep.inSeconds) *
          _semanticsStep.inSeconds,
    );

    String spoken(Duration at) {
      final clamped = at < Duration.zero
          ? Duration.zero
          : (at > duration ? duration : at);
      return tr('{0} of {1}', [formatDuration(clamped), formatDuration(duration)]);
    }

    final loaded = totalMs != 0;

    return Semantics(
      container: true,
      slider: true,
      enabled: loaded,
      label: tr('Playback position'),
      // A node carrying an increase action must carry increasedValue and
      // decreasedValue as well, or the framework asserts. Empty strings all
      // round while nothing is loaded, which is the other half of that rule.
      value: loaded ? spoken(announced) : '',
      increasedValue: loaded ? spoken(announced + _seekStep) : '',
      decreasedValue: loaded ? spoken(announced - _seekStep) : '',
      onIncrease: loaded ? () => _seekTo(position + _seekStep, duration) : null,
      onDecrease: loaded ? () => _seekTo(position - _seekStep, duration) : null,
      child: ExcludeSemantics(
        child: Padding(
          // The hover/focus overlay reaches a 10px radius around the thumb,
          // taller than the 12px track box below gives it room for. Nothing
          // clips it while dragging or from the sides, but the bar itself is
          // wrapped in a SizeTransition that clips to its own reported
          // height, which above this row is the top of the window's content
          // -- so, without this, hovering right at the top of the bar cut
          // the overlay's own top edge off.
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            height: 12,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: _dragValue == null ? 0 : 7,
                  disabledThumbRadius: 0,
                ),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                activeTrackColor: scheme.primary,
                inactiveTrackColor: scheme.surfaceContainerHighest,
                padding: EdgeInsets.zero,
              ),
              child: Slider(
                value: value,
                onChanged: totalMs == 0
                    ? null
                    : (next) => setState(() => _dragValue = next),
                onChangeEnd: (next) {
                  ref
                      .read(playerProvider.notifier)
                      .seek(Duration(milliseconds: (next * totalMs).round()));
                  setState(() => _dragValue = null);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
