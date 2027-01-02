import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/screen_size.dart' show isCompact;
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_service.dart';
import 'nearby_dialog.dart';
import 'nearby_work.dart';

/// What goes on with another device, wherever in the app somebody is: it does
/// not need the page to be open. Nothing at all when nothing does.
class NearbyBanner extends ConsumerWidget {
  const NearbyBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = ref.watch(nearbyWorkProvider);
    final (visitor, arrival, notice) = ref.watch(nearbyProvider.select((s) => (s.visitor, s.arrival, s.notice)));
    final service = ref.read(nearbyProvider.notifier);

    if (work != null) {
      return ListenableBuilder(
        listenable: work,
        builder: (context, _) {
          final name = work.session.device.name;
          final progress = work.progress;
          return _Strip(
            device: name,
            isLost: work.isLost,
            isBusy: work.isBusy,
            text: work.isBusy
                ? progress == null
                    ? tr('Working…')
                    : tr('{0} of {1} songs', [progress.songs, progress.ofSongs])
                : work.outcome,
            part: progress == null || progress.ofBytes == 0 ? null : progress.bytes / progress.ofBytes,
            // What can be stopped is stopped, and the two stay connected.
            onStop: work.isBusy && progress != null
                ? work.session.stopTransfer
                : ref.read(nearbyWorkProvider.notifier).end,
          );
        },
      );
    }
    final isArriving = arrival != null && !arrival.ended;
    if (visitor != null || isArriving) {
      final status = visitor?.status;
      // What comes here is counted here, and more often.
      final (songs, of) = isArriving && arrival.songs.expected > 0
          ? (arrival.songs.arrived, arrival.songs.expected)
          : (status?.songs ?? 0, status?.ofSongs ?? 0);
      final isBusy = isArriving || (status?.isBusy ?? false);
      return _Strip(
        device: visitor?.device.name ?? arrival!.device.name,
        isLost: visitor?.isLost ?? false,
        isBusy: isBusy,
        text: isBusy
            ? of > 0
                ? tr('{0} of {1} songs', [songs, of])
                : tr('Working…')
            : notice != null
                ? describeNotice(notice)
                : arrival != null
                    ? describeArrival(arrival)
                    : null,
        part: of > 0 ? songs / of : null,
        onStop: () => unawaited(service.stopVisit()),
      );
    }
    if (notice == null && arrival == null) return const SizedBox.shrink();
    return _Strip(
      device: notice?.device ?? arrival!.device.name,
      text: [
        if (notice != null) describeNotice(notice),
        // That nothing came is said by it having been stopped.
        if (arrival != null && (notice == null || (arrival.result?.songs ?? 0) > 0)) describeArrival(arrival),
      ].join(' '),
      onDismiss: () {
        service
          ..dismissNotice()
          ..dismissArrival();
      },
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.device,
    this.isLost = false,
    this.isBusy = false,
    this.text,
    this.part,
    this.onStop,
    this.onDismiss,
  });

  final String device;
  final bool isLost;
  final bool isBusy;

  /// What goes on, or how it went.
  final String? text;

  /// How far it is.
  final double? part;

  /// Null once it is over, and then [onDismiss] puts it away.
  final VoidCallback? onStop;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final (back, front) = isLost
        ? (isDark ? Colors.orange.shade900 : Colors.orange.shade200, isDark ? Colors.white : Colors.brown.shade900)
        : (colors.secondaryContainer, colors.onSecondaryContainer);
    final compact = isCompact(context);
    final isOver = onStop == null;

    final title = isOver
        ? text!
        : isLost
            ? tr('Reconnecting to {0}…', [device])
            : tr('Connected to {0}', [device]);
    final stop = isBusy ? tr('Stop') : tr('Disconnect');
    void open() => unawaited(showNearbyDialog(context));
    return Material(
      color: back,
      child: InkWell(
        onTap: open,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isBusy)
              LinearProgressIndicator(
                value: isLost ? null : part?.clamp(0, 1).toDouble(),
                minHeight: 3,
                color: front,
                backgroundColor: front.withValues(alpha: 0.2),
              ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20, vertical: 4),
              child: Row(
                children: [
                  Icon(isOver ? Icons.info_outline : (isLost ? Icons.sync_problem : Icons.sync), size: 20, color: front),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text.rich(
                        TextSpan(
                          text: title,
                          children: [
                            if (!isOver && text != null)
                              TextSpan(text: ' · $text', style: TextStyle(color: front.withValues(alpha: 0.85))),
                          ],
                        ),
                        maxLines: compact ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(color: front),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isOver)
                    IconButton(tooltip: tr('Close'), onPressed: onDismiss, color: front, icon: const Icon(Icons.close))
                  else if (compact) ...[
                    IconButton(tooltip: tr('Open'), onPressed: open, color: front, icon: const Icon(Icons.open_in_full, size: 20)),
                    IconButton(
                      tooltip: stop,
                      onPressed: onStop,
                      color: front,
                      icon: Icon(isBusy ? Icons.stop_circle_outlined : Icons.link_off),
                    ),
                  ] else ...[
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: front),
                      onPressed: open,
                      child: Text(tr('Open')),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: front),
                      onPressed: onStop,
                      child: Text(stop),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
