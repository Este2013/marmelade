import 'package:flutter/material.dart';

import '../../l10n/tr.dart';
import '../../services/nearby/nearby_client.dart';
import '../../services/nearby/nearby_service.dart';
import 'nearby_work.dart';

/// A page about two libraries, which shows what [work] is doing. The page can go
/// while that goes on.
mixin NearbyRunner<T extends StatefulWidget> on State<T> {
  NearbyWork get work;
  NearbySession get session => work.session;
  bool get isBusy => work.isBusy;
  bool get isLost => work.isLost;
  NearbyProgress? get progress => work.progress;
  String? get outcome => work.outcome;

  var _seen = 0;

  @override
  void initState() {
    super.initState();
    _seen = work.comparisons;
    work.addListener(_changed);
  }

  @override
  void dispose() {
    work.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (_seen != work.comparisons) {
      _seen = work.comparisons;
      compared();
    }
    setState(() {});
  }

  /// The libraries were compared again, before that is on screen.
  void compared();
}

/// Says in the bar at the top that the other device has gone quiet.
class ReconnectingChip extends StatelessWidget {
  const ReconnectingChip({super.key, required this.device});

  final String device;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (back, front) = isDark ? (Colors.orange.shade900, Colors.white) : (Colors.orange.shade200, Colors.brown.shade900);
    return Tooltip(
      message: tr('{0} does not answer. Is Nearby devices still open there?', [device]),
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(16)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 2, color: front)),
              const SizedBox(width: 8),
              Text(tr('Reconnecting…'), style: Theme.of(context).textTheme.labelMedium?.copyWith(color: front)),
            ],
          ),
        ),
      ),
    );
  }
}

class NearbyProgressBar extends StatelessWidget {
  const NearbyProgressBar({super.key, required this.progress, required this.onStop});

  final NearbyProgress? progress;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            value: progress == null || progress.ofBytes == 0 ? null : (progress.bytes / progress.ofBytes).clamp(0, 1).toDouble(),
          ),
          ListTile(
            title: Text(
              progress?.title ?? tr('Working…'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: progress == null
                ? null
                : Text([
                    tr('{0} of {1} songs', [progress.songs, progress.ofSongs]),
                    tr('{0} of {1}', [sizeText(progress.bytes), sizeText(progress.ofBytes)]),
                  ].join(' · ')),
            trailing: onStop == null ? null : TextButton(onPressed: onStop, child: Text(tr('Stop'))),
          ),
        ],
      ),
    );
  }
}

/// "12 MB", in the units of the language.
String sizeText(int bytes) => bytes >= 1024 * 1024 * 1024
    ? tr('{0} GB', [(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)])
    : tr('{0} MB', [(bytes / (1024 * 1024)).ceil()]);
