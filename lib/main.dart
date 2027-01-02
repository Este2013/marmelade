import 'dart:async' show unawaited;
import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kProfileMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:window_manager/window_manager.dart';

import 'app/close_request.dart';
import 'app/language.dart';
import 'app/providers.dart';
import 'app/shell.dart';
import 'app/storage_paths.dart';
import 'app/theme/app_theme.dart';
import 'app/theme/theme_settings.dart';
import 'core/debug/screenshotter.dart';
import 'core/logging/app_log.dart';
import 'core/logging/error_handlers.dart';
import 'core/os/accessibility_watch.dart';
import 'core/os/one_at_a_time.dart';
import 'core/os/platform_support.dart';
import 'core/os/sleep_watch.dart';
import 'data/repositories/settings_repository.dart';
import 'features/setup/setup_view.dart';
import 'l10n/tr.dart';
import 'services/audio/media_session.dart';
import 'services/control/control_service.dart';
import 'services/nearby/nearby_service.dart';
import 'services/updates/windows_update_installer.dart';
import 'app/screen_size.dart';

/// How much decoded image data to keep.
///
/// Set explicitly rather than left at Flutter's 100 MB default, because album
/// art is the dominant allocation in this app and the default is small enough
/// that a grid of covers evicts and re-decodes continuously.
const _imageCacheBytes = 220 * 1024 * 1024;
const _imageCacheCount = 400;

/// Opening window size, in logical pixels.
///
/// Wide enough for the now-playing view's two-pane layout and a six-column
/// album grid.
const _windowSize = Size(1320, 860);

/// The smallest the window may be dragged, in logical pixels.
///
/// The layouts are built and tested down to this and no further. Below 720 wide
/// the window gets the phone's layout; what stops it here is the title bar,
/// where a page's buttons share the row with the window's own.
const _minimumWindowSize = Size(400, 400);

Future<void> main(List<String> args) async {
  // Asked of a new version by the one that downloaded it, before it replaces
  // anything. Getting here means the engine and the compiled app load; opening
  // a library in memory covers the one native part no start can do without.
  if (args.contains('--self-test')) {
    sqlite3.openInMemory().dispose();
    exit(0);
  }

  // Given by the updater on the first start of a new version. It waits to hear
  // that this start worked, and puts the previous version back if it ends.
  final updated = args.length > 1 && args.first == '--post-update' ? args[1] : null;

  // Everything runs inside one zone, bindings included. Initialising the
  // bindings outside the guasrded zone and calling runApp inside it makes
  // Flutter complain about a zone mismatch, and it is right to: zone-specific
  // configuration would then be applied inconsistently.
  await runGuardedWithLogging(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Before the log, which belongs to the copy that has the library open.
    final notes = <String>[];
    if (Platform.isWindows && !await OneAtATime.claim(await StoragePaths.appSupport(), note: notes.add)) {
      stderr.writeln('This library is open in another window, which was brought up instead.');
      exit(0);
    }

    // Logging comes up before anything that can fail, so a crash during
    // startup still leaves a trace on disk.
    final logDirectory = await StoragePaths.logsDirectory();
    final log = await AppLog.initialize(
      directory: logDirectory,
      mode: kDebugMode ? 'debug' : (kProfileMode ? 'profile' : 'release'),
    );
    installErrorHandlers();
    for (final note in notes) {
      log.warn(note, tag: 'start');
    }

    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.maximumSizeBytes = _imageCacheBytes;
    imageCache.maximumSize = _imageCacheCount;
    log.info('image cache configured', fields: {'bytes': AppLog.formatBytes(_imageCacheBytes), 'entries': _imageCacheCount});

    final closing = CloseRequest();
    if (isDesktop) await _openWindow(log, closing);

    log.info('resolving storage paths');
    final databasePath = await StoragePaths.databaseFile();
    final artworkDirectory = await StoragePaths.artworkDirectory();
    final controlDirectory = await StoragePaths.controlDirectory();
    log.info('storage resolved', fields: {'database': databasePath, 'artwork': artworkDirectory.path});

    // Storage and the audio engine come up before the first frame, so no
    // screen has to render a loading state for something that is always
    // present. A stall here shows as a blank window, so each step is logged.
    final AppServices services;
    try {
      services = await AppServices.start(databasePath: databasePath, artworkDirectory: artworkDirectory);
      // Opening is lazy, and so is bringing the library up to a new format.
      if (updated != null) await services.db.customSelect('SELECT 1').get();
    } catch (error, stack) {
      // Its window is hidden by now, so nobody could close it again.
      if (closing.isAsked) exit(1);
      if (updated == null) rethrow;
      log.error('the new version cannot open the library', tag: 'updates', error: error, stack: stack);
      exit(1);
    }
    log.info('services up', fields: {'rss': AppLog.formatBytes(AppLog.residentBytes())});

    // The chosen level could not be known before the database existed to
    // store it, so everything up to here logged at the built-in default
    // regardless of what a past session set it to.
    final storedLevel = await SettingsRepository(services.db)
        .get(SettingKeys.logLevel, LogLevel.debug.name);
    log.minLevel = LogLevel.of(storedLevel);
    log.info('log level applied', fields: {'level': log.minLevel.name});

    // MARMELADE_SETUP=1 shows the setup page again. The other debug affordances
    // are about the app itself, so they go straight to it.
    final environment = Platform.environment;
    final setupNeeded = environment['MARMELADE_SETUP'] == '1' ||
        (!environment.containsKey('MARMELADE_SHOT') &&
            !environment.containsKey('MARMELADE_SECTION') &&
            !await SettingsRepository(services.db).get(SettingKeys.setupDone, false));

    // Built here rather than inside runApp, so the shutdown path can reach
    // what lives in it: the control API's server has to stop before the
    // database closes, and only the container knows it.
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(services.db),
        artStoreProvider.overrideWithValue(services.artStore),
        playbackEngineProvider.overrideWithValue(services.engine),
        playerProvider.overrideWith(services.createPlayer),
        controlDirectoryProvider.overrideWithValue(controlDirectory),
        setupNeededProvider.overrideWith(() => SetupNeeded(setupNeeded)),
      ],
    );

    await container.read(languageProvider.notifier).load();

    startMediaSession(container);

    // Marks suspends in the log. This app is routinely left running for days,
    // so "nothing happened for two hours" needs to be distinguishable from
    // "the machine was asleep for two hours" when reading back a session.
    SleepWatch(
      // The control API's socket survives a suspend; this line is what says
      // so, or not, when a client reports losing it after a wake.
      onResume: (_) {
        final control = container.read(controlServiceProvider);
        if (control.enabled) {
          log.info('control API after wake', fields: {'phase': control.phase.name, 'port': control.port});
        }
      },
    ).start();

    // Marks the moment the platform switches accessibility on. The engine's
    // Windows accessibility bridge can end the process without a word in this
    // log, and this line is what says whether that was even possible in a
    // given session -- see AccessibilityWatch.
    AccessibilityWatch().start();

    // A window close is the normal way this app exits; without a marker there
    // is no way to tell a clean shutdown from a crash in the log. A phone has
    // no such moment: the system ends the process without asking, and the
    // write-ahead log is recovered on the next open.
    if (isDesktop) await closing.ready(() => _shutDown(services, container));

    log.info('running app');
    runApp(
      UncontrolledProviderScope(
        container: container,
        child: const SystemLanguageWatch(child: MarmeladeApp()),
      ),
    );

    if (updated != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await UpdateAftermath.confirm(await StoragePaths.updatesDirectory(), updated);
        log.info('updated', tag: 'updates', fields: {'version': updated});
      });
    } else {
      unawaited(_cleanUpAfterUpdates(container));
    }

    // Starts the control API if it was left switched on. Off by default; the
    // switch is in Settings > Connections.
    container.read(controlServiceProvider);
  });
}

Future<void> _cleanUpAfterUpdates(ProviderContainer container) async => UpdateAftermath.cleanUp(
      await StoragePaths.updatesDirectory(),
      current: await container.read(appVersionProvider.future),
      installFolder: Platform.isWindows ? File(Platform.resolvedExecutable).parent.path : null,
    );

/// Sizes and shows the desktop window, with its caption left to the app.
Future<void> _openWindow(AppLog log, CloseRequest closing) async {
  // The caption is hidden and rebuilt in Dart, so the navigation rail can
  // run to the top edge and the window controls can sit on the app's own
  // colours instead of Windows'. TitleBarStyle.hidden keeps the frame --
  // border, shadow and resize edges all stay; setAsFrameless is the one that
  // takes those away, and it is not what is wanted here.
  log.info('initialising window');
  await windowManager.ensureInitialized();
  // Without this, closing the window can tear the process down before (or
  // while) the shutdown cleanup below runs, which is exactly how a WAL
  // database gets left without its closing checkpoint -- see
  // _shutDown. Asking to be told first, and closing
  // for real only once cleanup has finished, is what makes that ordering
  // reliable instead of a race.
  windowManager.addListener(_CloseListener(closing));
  await windowManager.setPreventClose(true);

  // Logical pixels, both: window_manager scales them by the display itself, and
  // the smallest size again when the window moves to another display. Scaled
  // here as well, a window at 200% could not be made smaller than the screen.
  await windowManager.waitUntilReadyToShow(
    WindowOptions(size: _windowSize, minimumSize: _minimumWindowSize, center: true, title: 'marmelade', titleBarStyle: TitleBarStyle.hidden),
    () async {
      await windowManager.show();
      await windowManager.focus();
      // What came of it, rather than what was asked for.
      final size = await windowManager.getSize();
      log.info('window shown', fields: {
        'devicePixelRatio': windowManager.getDevicePixelRatio(),
        'logical': '${size.width.round()}x${size.height.round()}',
      });
    },
  );
}

/// Closes the database and audio engine cleanly, then lets the window close.
///
/// `NativeDatabase` runs in WAL mode, which relies on the last connection
/// closing normally to fold the WAL back into the main file. Left to the OS
/// tearing the process down instead -- which is what happened before this
/// existed, since nothing ever called `AppServices.dispose()` -- an
/// in-progress write can leave the file in a state SQLite itself calls
/// corrupt on the next read, `search_trigrams`' own FTS5 tables the first
/// to show it since they are the most structurally complex thing in the
/// schema. `windowManager.setPreventClose(true)` in main() is what makes the
/// window wait for this instead of closing out from under it.
Future<void> _shutDown(AppServices services, ProviderContainer container) async {
  try {
    // Bounded step by step inside, so no single close can strand the
    // others -- see AppServices.dispose. The control API goes first: a
    // client's request still running when the database closed would fail
    // on a closed connection, or worse, write into a closing one.
    await services.dispose(first: [
      ('the control server', () => container.read(controlServiceProvider.notifier).shutdown()),
      ('nearby devices', () => container.read(nearbyProvider.notifier).shutdown()),
    ]);
    AppLog.instance.sessionEnd('window closed');
  } finally {
    await _leave();
  }
}

/// Ends the process, whatever else is still going on.
///
/// `destroy()` is enough in the ordinary case. When a native thread
/// outlives it -- the audio device's, in practice, and it exists from
/// startup whether or not anything was played -- the window goes away and
/// the process stays, running with no window left to close it from. That is
/// what "I cannot close the app" is: not a window refusing to shut, but a
/// process nobody can see any more.
///
/// Exiting explicitly is the only thing that reliably ends it. Safe by
/// here: the database is closed and its log folded back, and every log line
/// is flushed as it is written rather than buffered.
Future<void> _leave() async {
  try {
    await windowManager.destroy().timeout(const Duration(seconds: 2));
  } catch (_) {
    // Nothing left to report it to.
  }
  exit(0);
}

/// Passes on that the window was asked to close.
class _CloseListener extends WindowListener {
  _CloseListener(this.closing);

  final CloseRequest closing;

  @override
  Future<void> onWindowClose() async {
    // Out of sight before any of the work: pressing the close button and
    // then watching the window sit there is a hang, whatever the process is
    // doing behind it. The file is safe regardless: the log is folded back
    // before the close, so the worst case is a process that lingers invisibly
    // and then exits.
    try {
      await windowManager.hide();
    } catch (_) {
      // Nothing to do about a window that will not hide; carry on closing.
    }
    await closing.ask();
  }
}

class MarmeladeApp extends ConsumerWidget {
  const MarmeladeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(languageProvider);
    final preference = ref.watch(themeSettingsProvider);
    // Watched only while it is being asked for, so nothing quantises an
    // image for a palette nobody chose.
    final nowPlaying = preference.accent == AccentSource.adaptive
        ? ref.watch(nowPlayingSeedProvider)
        : null;

    final home = ref.watch(setupNeededProvider) ? const SetupView() : const AppShell();

    // The boundary wraps the whole MaterialApp, not just `home`: a dialog or
    // snackbar lives in the Navigator's Overlay, a sibling of the home
    // route's own content rather than a descendant of it, so a boundary
    // placed only around `home` never sees one -- the capture comes back
    // showing whatever was behind it instead.
    return Screenshotter.boundary(
      // The Windows accent colour, which the settings may or may not be
      // asking for. Read either way: switching the source back should not
      // need a restart, and the builder is what supplies it.
      child: DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) {
          final systemAccent = darkDynamic?.primary ?? lightDynamic?.primary;
          final seed = preference.seed(systemAccent, nowPlaying: nowPlaying);
          return MaterialApp(
            title: 'marmelade',
            debugShowCheckedModeBanner: false,
            locale: Locale(appLanguage.code!),
            supportedLocales: supportedLanguages,
            localizationsDelegates: languageDelegates,
            builder: fitDialogs,
            themeMode: preference.mode,
            theme: buildTheme(
              seed: seed,
              brightness: Brightness.light,
              contrastLevel: preference.contrast.value,
              variant: preference.variant.variant,
              hueShift: preference.variant.hueShift,
            ),
            darkTheme: buildTheme(
              seed: seed,
              brightness: Brightness.dark,
              contrastLevel: preference.contrast.value,
              variant: preference.variant.variant,
              hueShift: preference.variant.hueShift,
            ),
            // Diagnostic: MARMELADE_NO_SEMANTICS=1 strips the accessibility
            // tree, to test whether a fault is the accessibility bridge's.
            home: Platform.environment['MARMELADE_NO_SEMANTICS'] == '1' ? ExcludeSemantics(child: home) : home,
          );
        },
      ),
    );
  }
}
