import 'dart:async';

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

  /// The other device has stopped answering. It is asked again until it does, and
  /// meanwhile the page stays as it was.
  var isLost = false;
  var _misses = 0;
  Timer? _watch;
  Future<void>? _refreshing;

  @override
  void initState() {
    super.initState();
    _lookSoon();
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  void _lookSoon() {
    _watch?.cancel();
    final wait = _misses > 0 || isLost ? 2 : (session.isSlow ? 15 : 4);
    _watch = Timer(Duration(seconds: wait), () => unawaited(_look()));
  }

  Future<void> _look() async {
    final wasBusy = isBusy;
    final isThere = await session.answers(isIdle: !wasBusy);
    if (!mounted) return;
    if (isThere == null) {
      // Found out later.
    } else if (!isThere) {
      // Once can be chance.
      _misses++;
      if (_misses > 1 && !isLost) setState(() => isLost = true);
    } else {
      _misses = 0;
      if (isLost && isBusy) {
        // What is under way goes on, and compares when it is done.
        setState(() => isLost = false);
      } else if (isLost) {
        await (_refreshing = _refresh());
        _refreshing = null;
        if (!mounted) return;
      }
    }
    _lookSoon();
  }

  /// It is back, maybe with other songs, and may not know any more what it has
  /// shown this device.
  Future<void> _refresh() async {
    setState(() => isBusy = true);
    await _compareAgain(outcome);
  }

  static bool _isOver(Object error) =>
      error is NearbyException &&
      const {NearbyProblem.notPaired, NearbyProblem.notTheSame, NearbyProblem.otherVersion}.contains(error.problem);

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

  /// Runs [step], which needs the other device unless [onlyHere].
  Future<void> run(Future<String> Function() step, {bool onlyHere = false}) async {
    await _refreshing;
    if (!mounted || isBusy) return;
    if (isLost && !onlyHere) {
      return setState(() => outcome = tr('{0} does not answer right now. Try again once it is back.', [session.device.name]));
    }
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
    if (mounted) await _compareAgain(said);
  }

  Future<void> _compareAgain(String? said) async {
    // Asked first, since comparing waits a minute for one that is gone.
    var isThere = await session.answers(isIdle: true) ?? true;
    try {
      if (isThere) await session.compare();
    } catch (error, stack) {
      AppLog.instance.warn('the libraries could not be compared again', tag: 'nearby', error: error, stack: stack);
      if (_isOver(error)) {
        if (mounted) leave(said ?? describeProblem(error));
        return;
      }
      isThere = false;
    }
    if (!isThere) await session.compareHere();
    if (!mounted) return;
    compared();
    setState(() {
      isBusy = false;
      isLost = !isThere;
      outcome = said;
    });
  }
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
