import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_log.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_client.dart';
import '../../services/nearby/nearby_device.dart';
import '../../services/nearby/nearby_protocol.dart';
import '../../services/nearby/nearby_service.dart';
import 'nearby_dialog.dart' show describeProblem;
import 'nearby_settle.dart' show SettleChoices;

/// The connection this device opened, if there is one. It is kept here and not
/// by the page, which can be closed and opened again meanwhile.
final nearbyWorkProvider = NotifierProvider<NearbyWorkHolder, NearbyWork?>(NearbyWorkHolder.new);

class NearbyWorkHolder extends Notifier<NearbyWork?> {
  @override
  NearbyWork? build() {
    ref.onDispose(() => _now?._end());
    return null;
  }

  NearbyWork? _now;

  void _hold(NearbyWork? work) {
    _now = work;
    state = work;
  }

  void start(NearbySession session) {
    _now?._end();
    _hold(NearbyWork(session, onOver: _over));
  }

  /// The person here ends it.
  void end() {
    final work = _now;
    if (work == null) return;
    work._end();
    _hold(null);
    unawaited(work.session.close());
  }

  /// It ended by itself, or over there.
  void _over(NearbyWork work, NearbyProblem problem) {
    if (!identical(work, _now) || !ref.mounted) return;
    work._end();
    _hold(null);
    final byThem = problem == NearbyProblem.stopped;
    ref.read(nearbyProvider.notifier).tell(NearbyNotice(
          work.session.device.name,
          byThem ? NearbyEnding.connection : NearbyEnding.problem,
          problem,
        ));
    unawaited(work.session.close(quietly: true));
  }
}

/// What goes on between this device and the one it connected to: what is picked,
/// the transfer that runs, and whether the other one still answers. Afterwards
/// the two are compared again.
class NearbyWork extends ChangeNotifier {
  NearbyWork(this.session, {required this._onOver}) {
    session.status = () => NearbyStatus(isBusy: isBusy || _pending != null, songs: progress?.songs ?? 0, ofSongs: progress?.ofSongs ?? 0);
    _offer();
    _lookSoon();
  }

  final NearbySession session;
  final void Function(NearbyWork, NearbyProblem) _onOver;

  /// Our songs that go there, theirs that come here, ours that go away, and who
  /// is right where the two differ.
  final toSend = <int>{};
  final wanted = <int>{};
  final toRemove = <int>{};
  final choices = SettleChoices();

  /// While something is under way. [progress] stays null while there is nothing
  /// to count.
  var isBusy = false;
  NearbyProgress? progress;
  var _lastShown = DateTime(0);

  /// How the last thing went.
  String? outcome;

  /// The other device has stopped answering. It is asked again until it does, and
  /// meanwhile everything stays as it was.
  var isLost = false;

  /// Goes up each time the libraries were compared again.
  var comparisons = 0;

  /// What broke off because the other device was gone, and goes on once it is
  /// back. [_triesLeft] is for a connection that never holds.
  Future<String> Function()? _pending;
  var _triesLeft = 0;
  var _wasLost = false;

  var _misses = 0;
  Timer? _watch;
  Future<void>? _refreshing;
  var _isOver = false;

  void _end() {
    if (_isOver) return;
    _isOver = true;
    _watch?.cancel();
  }

  /// Over Bluetooth only what somebody asks for: a few hundred pictures would
  /// take an hour.
  void _offer() {
    if (!session.isSlow) choices.offer(session.conflicts, there: session.canSettleThere);
  }

  void _tell() {
    if (!_isOver) notifyListeners();
  }

  void _setBusy(bool busy) {
    isBusy = busy;
    session.busyChanged();
  }

  void _lookSoon() {
    _watch?.cancel();
    if (_isOver) return;
    final wait = _misses > 0 || isLost || (isBusy && !session.isSlow) ? 2 : (session.isSlow ? 15 : 4);
    _watch = Timer(Duration(seconds: wait), () => unawaited(_look()));
  }

  Future<void> _look() async {
    final bool? isThere;
    try {
      isThere = await session.answers(isIdle: !isBusy);
    } on NearbyException catch (error) {
      return _onOver(this, error.problem);
    }
    if (_isOver) return;
    if (isThere == null) {
      // Found out later.
    } else if (!isThere) {
      // Once can be chance.
      _misses++;
      if (_misses > 1 && !isLost) {
        isLost = true;
        _wasLost = true;
        _tell();
      }
    } else {
      _misses = 0;
      if (isLost && isBusy) {
        // What is under way goes on, and compares when it is done.
        isLost = false;
        _tell();
      } else if (isLost) {
        await (_refreshing = _refresh());
        _refreshing = null;
      }
    }
    _lookSoon();
  }

  /// It is back, maybe with other songs, and may not know any more what it has
  /// shown this device.
  Future<void> _refresh() async {
    _setBusy(true);
    _tell();
    await _compareAgain(outcome);
  }

  void dismissOutcome() {
    outcome = null;
    _pending = null;
    session.busyChanged();
    _tell();
  }

  void onProgress(NearbyProgress now) {
    // Far more often than a screen can show.
    final time = DateTime.now();
    if (time.difference(_lastShown) < const Duration(milliseconds: 100)) return;
    _lastShown = time;
    progress = now;
    _tell();
  }

  /// Runs [step], which needs the other device unless [onlyHere]. With [goesOn] it
  /// is started again when the device was gone for too long and is back: what
  /// has come over by then is no longer picked, and a song goes on in its middle.
  Future<void> run(Future<String> Function() step, {bool onlyHere = false, bool goesOn = false}) {
    _triesLeft = goesOn ? _tries : 0;
    return _run(step, onlyHere: onlyHere);
  }

  static const _tries = 5;

  Future<void> _run(Future<String> Function() step, {bool onlyHere = false}) async {
    await _refreshing;
    if (_isOver || isBusy) return;
    if (isLost && !onlyHere) {
      outcome = tr('{0} does not answer right now. Try again once it is back.', [session.device.name]);
      return _tell();
    }
    _pending = null;
    _wasLost = false;
    _setBusy(true);
    progress = null;
    outcome = null;
    _tell();
    String said;
    try {
      said = await step();
    } catch (error, stack) {
      if (_isOver) return;
      if (error is NearbyException && NearbySession.isFinal(error.problem)) return _onOver(this, error.problem);
      final stopped = error is NearbyException && error.problem == NearbyProblem.cancelled;
      if (!stopped) AppLog.instance.warn('a nearby transfer broke off', tag: 'nearby', error: error, stack: stack);
      said = describeProblem(isDiskFull(error) ? const NearbyException(NearbyProblem.full) : error);
      // It may also be that the device forgot about the transfer meanwhile.
      final isGone = error is NearbyException &&
          (error.problem == NearbyProblem.unreachable || (_wasLost && error.problem == NearbyProblem.other));
      if (isGone && _triesLeft > 0) {
        _triesLeft--;
        _pending = step;
        said = tr('It goes on as soon as {0} is back.', [session.device.name]);
      }
    }
    if (!_isOver) await _compareAgain(said);
  }

  Future<void> _compareAgain(String? said) async {
    var isThere = false;
    try {
      // Asked first, since comparing waits a minute for one that is gone.
      isThere = await session.answers(isIdle: true) ?? true;
      if (isThere) await session.compare();
    } catch (error, stack) {
      if (_isOver) return;
      AppLog.instance.warn('the libraries could not be compared again', tag: 'nearby', error: error, stack: stack);
      if (error is NearbyException && (NearbySession.isFinal(error.problem) || error.problem == NearbyProblem.notTheSame)) {
        return _onOver(this, error.problem);
      }
      isThere = false;
    }
    if (_isOver) return;
    if (!isThere) await session.compareHere();
    if (_isOver) return;
    final there = {for (final t in session.comparison.onlyThere) t.id};
    final here = {for (final t in session.comparison.onlyHere) t.id};
    final picked = wanted.length + toSend.length;
    wanted.removeWhere((id) => !there.contains(id));
    toSend.removeWhere((id) => !here.contains(id));
    choices.keepOnly(session.conflicts);
    _offer();
    if (_pending != null && wanted.length + toSend.length < picked) _triesLeft = _tries;
    comparisons++;
    _setBusy(false);
    isLost = !isThere;
    outcome = said;
    _tell();
    if (_pending case final step? when isThere) unawaited(_run(step));
  }
}
