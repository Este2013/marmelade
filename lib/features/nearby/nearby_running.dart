import 'package:flutter/material.dart';

import '../../core/logging/app_log.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_client.dart';
import '../../services/nearby/nearby_protocol.dart';
import '../../services/nearby/nearby_service.dart';
import 'nearby_dialog.dart';

/// Runs a transfer for a page about two libraries, and compares them again
/// afterwards.
mixin NearbyRunner<T extends StatefulWidget> on State<T> {
  /// While something is under way. [progress] stays null while there is nothing
  /// to count.
  var isBusy = false;
  NearbyProgress? progress;
  var _lastShown = DateTime(0);

  /// How the last thing went.
  String? outcome;

  NearbySession get session;

  /// The libraries were compared again, before that is on screen.
  void compared();

  /// The other device cannot be reached any more.
  void leave(String note);

  void dismissOutcome() => setState(() => outcome = null);

  void onProgress(NearbyProgress now) {
    // Far more often than a screen can show.
    final time = DateTime.now();
    if (!mounted || time.difference(_lastShown) < const Duration(milliseconds: 100)) return;
    _lastShown = time;
    setState(() => progress = now);
  }

  Future<void> run(Future<String> Function() step) async {
    if (isBusy) return;
    setState(() {
      isBusy = true;
      progress = null;
      outcome = null;
    });
    String said;
    try {
      said = await step();
    } catch (error, stack) {
      final stopped = error is NearbyException && error.problem == NearbyProblem.cancelled;
      if (!stopped) AppLog.instance.warn('a nearby transfer broke off', tag: 'nearby', error: error, stack: stack);
      said = describeProblem(isDiskFull(error) ? const NearbyException(NearbyProblem.full) : error);
    }
    if (!mounted) return;
    try {
      await session.compare();
    } catch (error, stack) {
      AppLog.instance.warn('the libraries could not be compared again', tag: 'nearby', error: error, stack: stack);
      if (mounted) leave(said);
      return;
    }
    if (!mounted) return;
    compared();
    setState(() {
      isBusy = false;
      outcome = said;
    });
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
