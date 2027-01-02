import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show kDebugMode, kProfileMode;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:marmelade_control/marmelade_control.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../data/repositories/change_repository.dart';
import '../../data/repositories/settings_repository.dart';
import 'control_server.dart';
import 'edits/change_service.dart';
import 'edits/registry.dart';
import 'repository_backend.dart';

/// Where the discovery files go: `<data>/control`.
///
/// Overridden in main() with the real data folder, and in tests with a
/// temporary one. Unset, the control API cannot start, and says so.
final controlDirectoryProvider = Provider<Directory?>((ref) => null);

/// Settings keys. Written only by [ControlService], which only the settings
/// page drives: no API route reaches any of these.
abstract final class ControlKeys {
  static const enabled = 'control.enabled';
  static const token = 'control.token';
  static const lastPort = 'control.lastPort';
  static const announceApplied = 'control.announceApplied';
  static String policy(PolicyTier tier) => 'control.policy.${tier.name}';
}

/// Which instance this build is, for the discovery file's name. A debug and
/// a release build share one data folder, so this is what keeps them apart.
String get controlInstance =>
    kDebugMode || kProfileMode ? DiscoveryInfo.debug : DiscoveryInfo.release;

enum ControlPhase { off, starting, listening, failed }

/// What the settings page shows.
class ControlState {
  const ControlState({
    this.loaded = false,
    this.enabled = false,
    this.phase = ControlPhase.off,
    this.port,
    this.error,
    this.token = '',
    this.policy = const {},
    this.clients = const [],
    this.discoveryPath,
  });

  /// False until the settings have been read.
  final bool loaded;

  /// The master switch, as stored.
  final bool enabled;
  final ControlPhase phase;
  final int? port;

  /// Why it could not start, when [phase] is failed.
  final String? error;
  final String token;
  final Map<PolicyTier, TierPolicy> policy;
  final List<ConnectedClient> clients;
  final String? discoveryPath;

  TierPolicy policyOf(PolicyTier tier) =>
      policy[tier] ?? ControlService.defaultPolicy(tier);

  ControlState copyWith({
    bool? loaded,
    bool? enabled,
    ControlPhase? phase,
    int? port,
    bool clearPort = false,
    String? error,
    bool clearError = false,
    String? token,
    Map<PolicyTier, TierPolicy>? policy,
    List<ConnectedClient>? clients,
    String? discoveryPath,
  }) =>
      ControlState(
        loaded: loaded ?? this.loaded,
        enabled: enabled ?? this.enabled,
        phase: phase ?? this.phase,
        port: clearPort ? null : (port ?? this.port),
        error: clearError ? null : (error ?? this.error),
        token: token ?? this.token,
        policy: policy ?? this.policy,
        clients: clients ?? this.clients,
        discoveryPath: discoveryPath ?? this.discoveryPath,
      );
}

/// Runs the edits outside apps send, under the policy the person set here.
///
/// Lives as long as the app, not the server: the Activity list, approving a
/// proposal and undoing a change all work with the API switched off.
final changeServiceProvider = Provider<ChangeService>((ref) {
  final service = ChangeService(
    container: ref.container,
    registry: OperationRegistry.standard(),
    policy: (tier) => ref.read(controlServiceProvider).policyOf(tier),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// What apps asked for, for Settings > Connections > Activity: pending first,
/// newest first. Works with the API switched off.
final controlActivityProvider = StreamProvider<List<ChangeDto>>((ref) {
  return ChangeRepository(ref.watch(databaseProvider))
      .watchActivity()
      .map((rows) => [for (final row in rows) ChangeService.toDto(row)]);
});

/// How many changes wait for the person, for the badge on Settings.
final pendingChangeCountProvider = StreamProvider<int>((ref) {
  return ChangeRepository(ref.watch(databaseProvider)).watchPendingCount();
});

/// Every change an app makes or proposes, as it happens, for the shell's
/// snack bars.
final changeEventsProvider = StreamProvider<ChangeEvent>((ref) {
  return ref.watch(changeServiceProvider).events;
});

/// Whether a change an app applied directly is announced with a snack bar
/// (and its Undo). Proposals are always announced: they wait on the person.
final announceAppliedChangesProvider = NotifierProvider<StoredFlag, bool>(
  () => StoredFlag(ControlKeys.announceApplied, initial: true),
);

/// Bumped to ask Settings > Connections to scroll its Activity into view --
/// what Review on a proposal's snack bar does.
final showActivityProvider = NotifierProvider<ViewSetting<int>, int>(() => ViewSetting(0));

final controlServiceProvider =
    NotifierProvider<ControlService, ControlState>(ControlService.new);

/// Owns the control API's server for the app: starts it when the switch is
/// on, stops it when it is turned off or the app closes, and keeps the token
/// and the policy.
///
/// This is the only writer of the `control.*` settings, and only the settings
/// page calls the methods that write them.
class ControlService extends Notifier<ControlState> {
  ControlServer? _server;
  RepositoryControlBackend? _backend;
  Future<void>? _loading;
  Timer? _clientRefresh;

  /// Serialises start, stop and token changes, so a switch flicked twice
  /// quickly cannot leave two servers or none.
  Future<void> _pending = Future<void>.value();

  /// Playback and the person's own collections (playlists, tags,
  /// favourites) are on once the API is; anything that changes facts about
  /// the music starts off.
  static TierPolicy defaultPolicy(PolicyTier tier) => switch (tier) {
        PolicyTier.playback || PolicyTier.collections => TierPolicy.apply,
        _ => TierPolicy.off,
      };

  SettingsRepository get _settings => ref.read(settingsRepositoryProvider);

  @override
  ControlState build() {
    ref.onDispose(() {
      _clientRefresh?.cancel();
    });
    _loading = Future.microtask(_load);
    return const ControlState();
  }

  /// Completes once the stored settings are read and, if the switch is on,
  /// the server has been started (or failed to).
  Future<void> get ready => _loading ?? Future<void>.value();

  Future<void> _load() async {
    final enabled = await _settings.get<bool>(ControlKeys.enabled, false);
    final token = await _settings.get<String>(ControlKeys.token, '');
    final policy = {
      for (final tier in PolicyTier.values)
        tier: TierPolicy.tryParse(await _settings.get<String>(
                ControlKeys.policy(tier), defaultPolicy(tier).name)) ??
            defaultPolicy(tier),
    };
    if (!ref.mounted) return;
    state = state.copyWith(
      loaded: true,
      enabled: enabled,
      token: token,
      policy: policy,
      discoveryPath: _discoveryFile?.path,
    );
    if (enabled) await _serially(_start);
  }

  File? get _discoveryFile {
    final folder = ref.read(controlDirectoryProvider);
    return folder == null
        ? null
        : File(p.join(folder.path, DiscoveryInfo.fileName(controlInstance)));
  }

  Future<void> _serially(Future<void> Function() step) {
    final next = _pending.then((_) => step());
    _pending = next.catchError((Object _) {});
    return next;
  }

  // ------------------------------------------------------------- the switch

  /// Turns the API on or off, and remembers it.
  Future<void> setEnabled(bool on) async {
    await ready;
    await _settings.set(ControlKeys.enabled, on);
    state = state.copyWith(enabled: on);
    await _serially(on ? _start : () => _stop('turned off in settings'));
  }

  /// Tries again after a failed start.
  Future<void> retry() => _serially(_start);

  /// A new token. Every client must read the discovery file again; the event
  /// sockets opened with the old one are closed.
  Future<void> regenerateToken() async {
    await ready;
    await _serially(() async {
      final token = newToken();
      await _settings.set(ControlKeys.token, token);
      state = state.copyWith(token: token);
      await _server?.tokenChanged();
      AppLog.instance.info('control API token regenerated', tag: 'control');
    });
  }

  /// Changes one tier's policy. Merge, split and delete can never be set to
  /// apply; asked to, this refuses.
  Future<void> setPolicy(PolicyTier tier, TierPolicy policy) async {
    if (policy == TierPolicy.apply && !tier.allowsApply) {
      throw ArgumentError('${tier.name} can never be applied directly');
    }
    await ready;
    await _settings.set(ControlKeys.policy(tier), policy.name);
    state = state.copyWith(policy: {...state.policy, tier: policy});
  }

  /// Stops the server for the app closing, without touching the stored
  /// switch: it starts again next launch.
  Future<void> shutdown() => _serially(() => _stop('marmelade is closing'));

  static String newToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  // ---------------------------------------------------------------- running

  Future<void> _start() async {
    if (_server?.isRunning ?? false) return;
    final folder = ref.read(controlDirectoryProvider);
    if (folder == null) {
      state = state.copyWith(
          phase: ControlPhase.failed, error: 'No data folder to write to.');
      return;
    }
    state = state.copyWith(phase: ControlPhase.starting, clearError: true);

    var token = state.token;
    if (token.isEmpty) {
      token = newToken();
      await _settings.set(ControlKeys.token, token);
      state = state.copyWith(token: token);
    }

    final version = await _appVersion();
    final backend = RepositoryControlBackend(
      ref.container,
      appVersion: version,
      buildMode: kDebugMode ? 'debug' : (kProfileMode ? 'profile' : 'release'),
      changeService: ref.read(changeServiceProvider),
    );
    final lastPort = await _settings.get<int>(ControlKeys.lastPort, 0);
    final server = ControlServer(
      backend: backend,
      token: () => state.token,
      policy: (tier) => state.policyOf(tier),
      discoveryDirectory: folder,
      instance: controlInstance,
      appVersion: version,
      preferredPort: lastPort == 0 ? null : lastPort,
      onChange: _refreshClients,
      onError: (error, stack) => AppLog.instance.error(
          'control API request failed',
          tag: 'control',
          error: error,
          stack: stack),
    );
    try {
      final port = await server.start();
      _server = server;
      _backend = backend;
      await _settings.set(ControlKeys.lastPort, port);
      state = state.copyWith(
        phase: ControlPhase.listening,
        port: port,
        discoveryPath: server.discoveryFile.path,
        clients: const [],
      );
      // Clients that only make calls count as connected for a while after
      // their last one; this is what lets them drop off the list.
      _clientRefresh?.cancel();
      _clientRefresh = Timer.periodic(
          const Duration(seconds: 30), (_) => _refreshClients());
      AppLog.instance.info('control API listening',
          tag: 'control',
          fields: {'port': port, 'instance': controlInstance});
    } catch (error, stack) {
      await backend.dispose();
      AppLog.instance.error('control API could not start',
          tag: 'control', error: error, stack: stack);
      state = state.copyWith(
          phase: ControlPhase.failed, error: '$error', clearPort: true);
    }
  }

  Future<void> _stop(String reason) async {
    _clientRefresh?.cancel();
    _clientRefresh = null;
    final server = _server;
    final backend = _backend;
    _server = null;
    _backend = null;
    // The server first -- no request may still be running -- then the
    // backend's watches on the database. Both before the database closes,
    // which is the caller's business: see _shutDown in main.dart.
    await server?.stop(reason: reason);
    await backend?.dispose();
    if (server != null) {
      AppLog.instance.info('control API stopped',
          tag: 'control', fields: {'reason': reason});
    }
    if (ref.mounted) {
      state = state.copyWith(
          phase: ControlPhase.off, clearPort: true, clients: const []);
    }
  }

  void _refreshClients() {
    final server = _server;
    if (!ref.mounted || server == null) return;
    state = state.copyWith(clients: server.clients);
  }

  Future<String> _appVersion() async {
    try {
      return await ref
          .read(appVersionProvider.future)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return 'unknown';
    }
  }
}
