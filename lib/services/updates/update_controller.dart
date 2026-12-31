import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../app/providers.dart';
import '../../app/storage_paths.dart';
import '../../core/logging/app_log.dart';
import '../../data/repositories/settings_repository.dart';
import '../../domain/version.dart';
import 'update_download.dart';
import 'update_installer.dart';
import 'update_service.dart';
import 'windows_update_installer.dart';
import '../../l10n/tr.dart';

enum UpdatePhase {
  /// Nothing under way.
  idle,
  checking,
  downloading,

  /// Unpacking, and trying whether the new version starts.
  preparing,

  /// Everything is in place but for the installing itself.
  ready,
  installing,
}

/// Where looking for an update, and installing it, has got to.
class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.status,
    this.progress = 0,
    this.problem,
    this.closesApp = false,
  });

  final UpdatePhase phase;

  /// What the last check found. Null before there was one.
  final UpdateStatus? status;

  /// How much of the download is there, from 0 to 1.
  final double progress;

  /// Why installing did not work, in words for the person.
  final String? problem;

  /// Whether installing closes the app.
  final bool closesApp;

  UpdateAvailable? get available => switch (status) {
        final UpdateAvailable found => found,
        _ => null,
      };

  bool get busy => phase != UpdatePhase.idle && phase != UpdatePhase.ready;

  UpdateState _at(UpdatePhase phase, {double progress = 0, String? problem, bool closesApp = false}) =>
      UpdateState(phase: phase, status: status, progress: progress, problem: problem, closesApp: closesApp);
}

/// Finds updates, downloads them, and has them installed.
class UpdateController extends Notifier<UpdateState> {
  var _cancelled = false;

  @override
  UpdateState build() => const UpdateState();

  /// Asks whether there is a newer version, and says what came of it.
  Future<void> check() async {
    if (state.busy) return;
    state = const UpdateState(phase: UpdatePhase.checking);
    final service = await ref.read(updateServiceProvider.future);
    bool betas;
    UpdateStatus status;
    // Again if betas were switched on or off meanwhile: the answer is to the
    // question as it was.
    do {
      betas = ref.read(updateChannelProvider);
      status = await service.check(includePreReleases: betas);
    } while (betas != ref.read(updateChannelProvider));
    state = UpdateState(status: status);
    if (status is! UpdateCheckFailed) {
      await ref
          .read(settingsRepositoryProvider)
          .set(SettingKeys.lastUpdateCheck, DateTime.now().toUtc().toIso8601String());
    }
  }

  /// The check the app makes by itself: at most once a day, and not at all
  /// when it is switched off.
  ///
  /// Answers with the version worth mentioning, or null. A check that fails is
  /// not worth mentioning, and neither is a version the person skipped.
  ///
  /// As the app starts, [starting], GitHub is asked again after an hour rather
  /// than a day: that is when somebody expects to hear of it. The same version
  /// is still only mentioned once a day.
  Future<AppVersion?> checkQuietly({bool starting = false}) async {
    final settings = ref.read(settingsRepositoryProvider);
    if (!await settings.get(SettingKeys.checkForUpdates, true)) return null;
    final last = DateTime.tryParse(await settings.get(SettingKeys.lastUpdateCheck, ''));
    final now = DateTime.now();
    // A date in the future is a clock that was wrong, not a recent check.
    if (last != null && !last.isAfter(now) && now.difference(last) < (starting ? const Duration(hours: 1) : const Duration(hours: 20))) {
      return null;
    }
    if (state.busy || state.phase == UpdatePhase.ready) return null;

    // The channel is read from storage a moment after it is first asked for.
    final betas = await settings.get(SettingKeys.updateChannel, false);
    final service = await ref.read(updateServiceProvider.future);
    final status = await service.check(includePreReleases: betas);
    if (status is UpdateCheckFailed) return null;
    await settings.set(SettingKeys.lastUpdateCheck, now.toUtc().toIso8601String());

    if (status is! UpdateAvailable || status.asset == null) return null;
    if (await settings.get(SettingKeys.skippedVersion, '') == '${status.latest}') return null;
    if (state.busy || state.phase == UpdatePhase.ready) return null;
    state = UpdateState(status: status);

    final offered = (await settings.get(SettingKeys.offeredVersion, '')).split(' ');
    final at = DateTime.tryParse(offered.last);
    if (offered.first == '${status.latest}' && at != null && !at.isAfter(now) && now.difference(at) < const Duration(hours: 20)) {
      return null;
    }
    await settings.set(SettingKeys.offeredVersion, '${status.latest} ${now.toUtc().toIso8601String()}');
    return status.latest;
  }

  /// Does not mention this version again by itself.
  Future<void> skip() async {
    final version = state.available?.latest;
    if (version == null) return;
    await ref.read(settingsRepositoryProvider).set(SettingKeys.skippedVersion, '$version');
  }

  /// Downloads the update and gets it ready. On Android, where the system asks
  /// before anything happens, it goes straight on to installing.
  Future<void> download() async {
    final available = state.available;
    final asset = available?.asset;
    if (available == null || asset == null || state.busy) return;
    _cancelled = false;
    state = state._at(UpdatePhase.downloading);

    await _reporting('get the update', () async {
      final installer = await ref.read(updateInstallerProvider.future);
      // Before the download, not after: it is no use to somebody who cannot
      // install it.
      final blocker = await installer.blocker(asset.size);
      if (blocker != null) throw UpdateException(blocker);

      final updates = await StoragePaths.updatesDirectory();
      var shown = 0.0;
      final package = await ref.read(updateDownloaderProvider).fetch(
        asset,
        Directory(p.join(updates.path, '${available.latest}')),
        isCancelled: () => _cancelled,
        onProgress: (progress) {
          // A few hundred steps, rather than one for every packet.
          if (progress - shown < 0.004 && progress < 1) return;
          shown = progress;
          state = state._at(UpdatePhase.downloading, progress: progress);
        },
      );

      state = state._at(UpdatePhase.preparing);
      await installer.prepare(package, available.latest);
      state = state._at(UpdatePhase.ready, closesApp: installer.closesApp);
      if (!installer.closesApp) await install();
    });
  }

  void cancel() => _cancelled = true;

  /// Installs what [download] made ready.
  Future<void> install() async {
    if (state.phase != UpdatePhase.ready) return;
    final closesApp = state.closesApp;
    state = state._at(UpdatePhase.installing);
    await _reporting('install the update', () async {
      final installer = await ref.read(updateInstallerProvider.future);
      final outcome = await installer.install();
      // Still here: either Android is asking, or the app is about to close.
      if (closesApp) return;
      state = state._at(
        UpdatePhase.ready,
        problem: switch (outcome) {
          InstallOutcome.needsPermission =>
            tr('Allow Marmelade to install apps on the page that just opened, then come back and press Install.'),
          InstallOutcome.handedOver => null,
        },
      );
    });
  }

  Future<void> _reporting(String what, Future<void> Function() step) async {
    try {
      await step();
    } on UpdateCancelled {
      state = state._at(UpdatePhase.idle);
    } catch (error, stack) {
      AppLog.instance.error('could not $what', tag: 'updates', error: error, stack: stack);
      state = state._at(
        UpdatePhase.idle,
        problem: error is UpdateException ? error.message : tr('Something went wrong: {0}', [error]),
      );
    }
  }
}

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

/// How this platform replaces the app.
final updateInstallerProvider = FutureProvider<UpdateInstaller>((ref) async {
  if (Platform.isAndroid) return AndroidUpdateInstaller();
  return WindowsUpdateInstaller(
    updates: await StoragePaths.updatesDirectory(),
    backups: await StoragePaths.backupsDirectory(),
    databasePath: await StoragePaths.databaseFile(),
    copyLibrary: ref.watch(databaseProvider).copyTo,
    closeApp: windowManager.close,
  );
});

final updateDownloaderProvider = Provider<UpdateDownloader>((ref) {
  final downloader = UpdateDownloader();
  ref.onDispose(downloader.dispose);
  return downloader;
});
