import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../l10n/tr.dart';
import '../updates/update_controller.dart' show updateDownloaderProvider;
import '../updates/update_download.dart';
import 'client_setup.dart' show RunProcess;
import 'connect_snippets.dart';

/// What can be said of the MCP adapter beside this app.
enum McpAdapterStatus {
  /// There, and made for this version.
  ready,

  /// Not there: a build from source does not make one, and an antivirus can
  /// take one away.
  missing,

  /// From another version of the app. Unpacking a new version by hand over an
  /// old one leaves this while an AI app has the adapter running.
  outdated,

  /// There, but Windows does not start it.
  broken,
}

/// What an adapter compiled without a version says instead of one. Somebody
/// made it by hand, and is left to know whether it fits.
const _unversioned = 'source';

/// Looks at the adapter at [path], which should be of [appVersion].
///
/// It is asked with `--version`. Adapters from before that option refuse it,
/// which is an answer too.
Future<McpAdapterStatus> checkMcpAdapter(
  String path,
  Future<String> appVersion, {
  RunProcess run = Process.run,
}) async {
  if (!File(path).existsSync()) return McpAdapterStatus.missing;
  try {
    final result = await run(path, const ['--version']).timeout(const Duration(seconds: 10));
    if (result.exitCode != 0) return McpAdapterStatus.outdated;
    final version = '${result.stdout}'.trim().split(' ').last;
    return version == _unversioned || version == await appVersion ? McpAdapterStatus.ready : McpAdapterStatus.outdated;
  } on TimeoutException {
    // A busy computer, or an antivirus having a look. Nothing says it is wrong.
    return McpAdapterStatus.ready;
  } on ProcessException {
    return McpAdapterStatus.broken;
  }
}

/// The adapter's name among a release's files. It ends differently from what
/// installed versions look for to update themselves (see `UpdatePlatform`).
String mcpAdapterAssetName(String version) => 'marmelade_mcp-$version-windows-x64.exe';

/// Puts the checked [download] at [path].
///
/// Windows does not let a running program be overwritten, but does let it be
/// renamed, so an adapter in use is moved aside, into the download's folder.
Future<void> placeMcpAdapter(File download, String path) async {
  final target = File(path);
  File? aside;
  try {
    if (await target.exists()) {
      aside = await target.rename(p.join(download.parent.path, 'old-${DateTime.now().microsecondsSinceEpoch}.exe'));
    }
    await download.rename(path);
  } on FileSystemException catch (error) {
    if (aside != null && !await target.exists()) await aside.rename(path);
    throw UpdateException(tr('{0} could not be put in place: {1}.', [p.basename(path), error.message]));
  }
}

/// Where the MCP adapter is. Overridden in tests.
final mcpAdapterPathProvider = Provider<String>((ref) => defaultMcpAdapterPath());

/// How the adapter is started to ask its version. Overridden in tests.
final runMcpAdapterProvider = Provider<RunProcess>((ref) => Process.run);

/// Looked at again each time the page that shows it is opened.
final mcpAdapterStatusProvider = FutureProvider.autoDispose<McpAdapterStatus>((ref) async {
  // There are no MCP clients to connect on a phone.
  if (Platform.isAndroid) return McpAdapterStatus.ready;
  return checkMcpAdapter(
    ref.watch(mcpAdapterPathProvider),
    ref.read(appVersionProvider.future),
    run: ref.read(runMcpAdapterProvider),
  );
});

/// Where downloading the adapter has got to.
class McpAdapterDownload {
  const McpAdapterDownload({this.progress, this.problem, this.done = false});

  /// From 0 to 1 while downloading, null otherwise.
  final double? progress;

  /// Why it did not work, in words for the person.
  final String? problem;

  /// Whether one was put in place since the app started.
  final bool done;

  bool get busy => progress != null;
}

/// Downloads this version's adapter from its own release, and puts it beside
/// the app.
class McpAdapterDownloader extends Notifier<McpAdapterDownload> {
  var _cancelled = false;

  @override
  McpAdapterDownload build() => const McpAdapterDownload();

  void cancel() => _cancelled = true;

  Future<void> download() async {
    if (state.busy) return;
    _cancelled = false;
    state = const McpAdapterDownload(progress: 0);

    final path = ref.read(mcpAdapterPathProvider);
    // The updater's folder: on the same drive, so that putting the file in
    // place is a rename, and emptied at the next start of what is in use now.
    final work = Directory(p.join(p.dirname(path), '.marmelade_update', 'adapter'));
    try {
      final service = await ref.read(updateServiceProvider.future);
      final asset = await service.fileOfThisVersion(mcpAdapterAssetName(service.currentVersion));
      try {
        await work.create(recursive: true);
      } on FileSystemException {
        throw UpdateException(tr('Marmelade is in a folder this account cannot change ({0}).', [p.dirname(path)]));
      }
      final file = await ref.read(updateDownloaderProvider).fetch(
        asset,
        work,
        isCancelled: () => _cancelled,
        onProgress: (progress) => state = McpAdapterDownload(progress: progress),
      );
      await placeMcpAdapter(file, path);

      ref.invalidate(mcpAdapterStatusProvider);
      final status = await checkMcpAdapter(
        path,
        ref.read(appVersionProvider.future),
        run: ref.read(runMcpAdapterProvider),
      );
      if (status != McpAdapterStatus.ready) {
        throw UpdateException(tr('{0} was downloaded, but does not run here. An antivirus may be blocking it.', [p.basename(path)]));
      }
      state = const McpAdapterDownload(done: true);
    } on UpdateCancelled {
      state = const McpAdapterDownload();
    } catch (error, stack) {
      AppLog.instance.error('could not get the MCP adapter', tag: 'control', error: error, stack: stack);
      state = McpAdapterDownload(
        problem: error is UpdateException ? error.message : tr('Something went wrong: {0}', [error]),
      );
    } finally {
      try {
        if (await work.exists()) await work.delete(recursive: true);
        // Only when empty: the updater may have something of its own there.
        await work.parent.delete();
      } on FileSystemException {
        // The old one is still running. The next start clears it away.
      }
    }
  }
}

final mcpAdapterDownloadProvider =
    NotifierProvider<McpAdapterDownloader, McpAdapterDownload>(McpAdapterDownloader.new);
