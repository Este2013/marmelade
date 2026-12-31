import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../data/db/database.dart';
import '../../data/db/sqlite_diagnostics.dart';
import '../../data/indexer/library_indexer.dart';
import '../../services/feedback/issue_report.dart';
import '../library/add_music_folder.dart';
import '../library/music_access.dart';
import '../library/scan_dialog.dart' show scanPhaseLabel;
import '../../widgets/time_text.dart';
import 'appearance_section.dart';
import 'connections_section.dart';
import 'duplicates_dialog.dart';
import 'feedback_dialog.dart';
import 'handle_warnings_section.dart';
import 'log_view.dart';
import 'report_dialog.dart';
import 'transfer_section.dart';
import 'updates_tile.dart';
import '../../app/screen_size.dart';
import '../../widgets/control_tile.dart';
import '../../widgets/info_button.dart';
import '../../l10n/tr.dart';

/// Where the project lives, shown in settings and used by the updater.
const repositoryUrl = 'https://github.com/Este2013/marmelade';

/// One of settings' tabs, stable enough for another page to ask for by name
/// -- the "add a folder" empty state wants Library specifically, not
/// whichever tab settings happened to open on last.
enum SettingsTab { appearance, library, transfer, connections, feedback, about }

/// One tab of the settings page.
///
/// [sections] are laid out in one centred scroll ([SettingsTabBody]) unless
/// [page] is given, which is the whole tab as it lays itself out: a tab with
/// tabs of its own at the bottom, which cannot sit inside a scroll.
typedef _SettingsTabInfo = ({SettingsTab id, IconData icon, String label, List<Widget> sections, Widget? page});

/// Grouped so each tab answers one question -- how does it look, what is in
/// my library, how do I move it, what else may touch it, is anything wrong,
/// what version is this --
/// rather than being one long scroll nobody remembers the order of.
///
/// Appearance leads because it is what most people touch first and most
/// often; the order otherwise follows [SettingsTab]'s own.
final _tabs = <_SettingsTabInfo>[
  (id: SettingsTab.appearance, icon: Icons.palette_outlined, label: tr('Appearance'), sections: const [AppearanceSection()], page: null),
  (id: SettingsTab.library, icon: Icons.library_music_outlined, label: tr('Library'), sections: const [_LibraryTab()], page: null),
  (id: SettingsTab.transfer, icon: Icons.sync_outlined, label: tr('Transfer'), sections: const [TransferSection()], page: null),
  // Runs a server for programs on this computer, and sets them up through
  // PowerShell: nothing a phone has a use for.
  if (isDesktop)
    (id: SettingsTab.connections, icon: Icons.hub_outlined, label: tr('Connections'), sections: const [], page: const ConnectionsSection()),
  (id: SettingsTab.feedback, icon: Icons.feedback_outlined, label: tr('Feedback'), sections: const [_FeedbackSection(), _DiagnosticsSection(), _ToolsSection()], page: null),
  (id: SettingsTab.about, icon: Icons.info_outline, label: tr('About'), sections: const [_AboutSection()], page: null),
];

/// A one-shot request to open settings on a particular tab, next time it is
/// looked at.
///
/// Settings' root page is built once and then kept alive behind the shell's
/// `IndexedStack` -- switching sections only changes which one is visible --
/// so a constructor argument handed in when navigating there would only ever
/// take effect the very first time settings was opened this session. A
/// provider [SettingsView] itself watches works regardless of whether it is
/// already mounted: something that wants a specific tab (the "add a folder"
/// empty state, wanting Library) sets this immediately before selecting the
/// settings section, and the page consumes it and puts itself back to null.
final settingsTabRequestProvider = NotifierProvider<ViewSetting<SettingsTab?>, SettingsTab?>(() => ViewSetting(null));

int _indexOf(SettingsTab? tab) => tab == null ? 0 : _tabs.indexWhere((t) => t.id == tab).clamp(0, _tabs.length - 1);

/// Settings, organised into tabs so a section is a click away rather than a
/// scroll -- the alternative this replaced was one column holding folders,
/// appearance, transfer, library stats, diagnostics and the changelog end to
/// end, which made "where was that setting" its own small chore.
class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({super.key, this.onOpenReview});

  /// Opens the credits waiting for a decision. Null where there is no page to
  /// open them on.
  final VoidCallback? onOpenReview;

  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> with SingleTickerProviderStateMixin {
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    // Covers the very first time this page is built; ref.listen in build
    // covers every time after, while it is already mounted and merely being
    // shown again. Consumed either way, so a later plain visit does not
    // keep jumping back to a tab that was only ever asked for once.
    final requested = ref.read(settingsTabRequestProvider);
    _controller = TabController(length: _tabs.length, vsync: this, initialIndex: _indexOf(requested));
    if (requested != null) {
      Future.microtask(() => ref.read(settingsTabRequestProvider.notifier).set(null));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsTabRequestProvider, (_, requested) {
      if (requested == null) return;
      _controller.animateTo(_indexOf(requested));
      ref.read(settingsTabRequestProvider.notifier).set(null);
    });

    return Column(
      children: [
        TabBar(
          controller: _controller,
          // Five names do not fit across a phone.
          isScrollable: isCompact(context),
          tabAlignment: isCompact(context) ? TabAlignment.start : null,
          // Filling the width rather than shrinking to each label -- five
          // tabs sized to their own text left a lot of the bar looking like
          // dead space, and one whose target is however wide its own name
          // happens to be is a smaller, less consistent target than its
          // neighbours.
          tabs: [for (final tab in _tabs) Tab(icon: Icon(tab.icon), text: tab.label)],
        ),
        const Divider(height: 1),
        Expanded(
          child: TabBarView(controller: _controller, children: [for (final tab in _tabs) tab.page ?? SettingsTabBody(tab.sections)]),
        ),
      ],
    );
  }
}

/// How wide a settings tab's content may grow. Past this, lines of text and
/// rows of tiles get too long to read across on a maximised window.
const settingsContentMaxWidth = 1000.0;

/// One tab's sections, laid out the same way the single scroll used to,
/// centred and no wider than [settingsContentMaxWidth].
///
/// The margins are padding inside the scroll view rather than a narrower
/// scroll view, so the scrollbar stays at the window's edge and the wheel
/// works anywhere over the tab, not only over the content.
///
/// Public for a tab that has tabs of its own (Connections), so each of those
/// scrolls the same way.
class SettingsTabBody extends StatelessWidget {
  const SettingsTabBody(this.sections, {super.key});

  final List<Widget> sections;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = ((constraints.maxWidth - settingsContentMaxWidth) / 2).clamp(isCompact(context) ? 12.0 : 24.0, double.infinity);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, 20, side, 32),
        children: [
          for (final (index, section) in sections.indexed) ...[if (index > 0) const SizedBox(height: 28), section],
        ],
      );
    },
  );
}

/// The log, and a way to get at it.
///
/// Worth a place in the UI rather than only on disk: when the app misbehaves,
/// "no errors in the terminal" is not the same as "nothing went wrong", and the
/// log is the only thing that survives a hard exit.
class _DiagnosticsSection extends ConsumerStatefulWidget {
  const _DiagnosticsSection();

  @override
  ConsumerState<_DiagnosticsSection> createState() => _DiagnosticsSectionState();
}

class _DiagnosticsSectionState extends ConsumerState<_DiagnosticsSection> {
  var _expanded = false;

  /// Read from disk on demand rather than on every build: a full session log
  /// can be thousands of lines, and nothing here needs to notice a new line
  /// arriving before the next time this is asked to reload.
  List<String>? _lines;

  void _reload() => setState(() => _lines = AppLog.instance.readAllLines());

  @override
  Widget build(BuildContext context) {
    final log = AppLog.instance;
    final file = log.file;
    final lines = _expanded ? (_lines ??= log.readAllLines()) : const <String>[];
    final level = LogLevel.of(ref.watch(logLevelProvider));

    return _Section(
      title: tr('Diagnostics'),
      subtitle: tr('What the app wrote down since it started.'),
      children: [
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: Text(file == null ? tr('Logging to nowhere') : tr('Session log')),
          subtitle: file == null
              ? Text(tr('A log file could not be opened.'))
              : isTouch
                  ? Text(tr('Read or share it'))
                  : Text(file.path, maxLines: 2, overflow: TextOverflow.ellipsis),
          onTap: isTouch && file != null ? () => showLogDialog(context) : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The path is of no use where nothing else can open it.
              if (isDesktop) IconButton(
                tooltip: tr('Copy path'),
                onPressed: file == null
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: file.path));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Log path copied'))));
                      },
                icon: const Icon(Icons.copy_all_outlined),
              ),
              // On a phone the log is among the app's private files, which no
              // file manager can open. It can only be handed over.
              if (isDesktop)
                IconButton(tooltip: tr('Show in folder'), onPressed: file == null ? null : () => launchUrl(Uri.file(file.parent.path)), icon: const Icon(Icons.folder_open_outlined))
              else
                IconButton(tooltip: tr('Share the log'), onPressed: file == null ? null : () => shareFile(file), icon: const Icon(Icons.share_outlined)),
            ],
          ),
        ),
        ControlTile(
          leading: const Icon(Icons.tune),
          title: Text(tr('Log level')),
          subtitle: Text(tr('How much gets written from now on.')),
          control: DropdownButton<LogLevel>(
            value: level,
            items: [for (final option in LogLevel.values) DropdownMenuItem(value: option, child: Text(option.label))],
            onChanged: (value) {
              if (value == null) return;
              // Applied immediately, not only on the next launch: someone
              // turning this up is usually about to reproduce something right
              // now, not next time they open the app.
              log.minLevel = value;
              ref.read(logLevelProvider.notifier).set(value.name);
            },
          ),
        ),
        if (isDesktop) ListTile(
          leading: const Icon(Icons.terminal),
          title: Text(tr('This session\'s log')),
          subtitle: Text(
            _expanded
                ? tr('{0} · newest last', [pluralize(lines.length, 'line')])
                : tr('Read it here'),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_expanded) IconButton(tooltip: tr('Reload from disk'), onPressed: _reload, icon: const Icon(Icons.refresh)),
              Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            ],
          ),
          onTap: () => setState(() {
            _expanded = !_expanded;
            if (_expanded) _lines = log.readAllLines();
          }),
        ),
        if (_expanded)
          Container(
            height: 400,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: LogLines(lines),
          ),
      ],
    );
  }
}

/// Ways to tell the project something.
class _FeedbackSection extends ConsumerWidget {
  const _FeedbackSection();

  /// The draft that waits, or what the tile is for.
  static String _draftOr(WidgetRef ref, IssueKind kind, String otherwise) {
    final draft = ref.watch(reportDraftProvider(kind)).value;
    if (draft == null || draft.isEmpty || draft.handedOver) return otherwise;
    final title = draft.title.trim();
    return title.isEmpty ? tr('You have a draft.') : tr('Draft: {0}', [title]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Section(
    title: tr('Feedback'),
    subtitle: tr('You see everything before it goes anywhere.'),
    children: [
      ListTile(
        leading: const Icon(Icons.bug_report_outlined),
        title: Text(tr('Report a bug')),
        subtitle: Text(_draftOr(ref, IssueKind.bug, tr('With the log, so it can be found.')), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showReportDialog(context, IssueKind.bug),
      ),
      ListTile(
        leading: const Icon(Icons.lightbulb_outline),
        title: Text(tr('Request a feature')),
        subtitle: Text(_draftOr(ref, IssueKind.feature, tr('What it should do, or do better.')), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showReportDialog(context, IssueKind.feature),
      ),
      ListTile(
        leading: const Icon(Icons.forum_outlined),
        title: Text(tr('Follow your feedback')),
        subtitle: Text(tr('What became of your reports.')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showFeedbackDialog(context),
      ),
    ],
  );
}

/// Quick tests and one-off maintenance, under the log.
///
/// A place for things to press rather than settings to leave: nothing here runs
/// on its own, so a tool can be added without anybody having to wonder what it
/// does in the background. Each one is a tile with a Run button that says, in
/// the tile, what it did -- a tool that finds nothing to do looks exactly like a
/// button that does not work unless it says so.
class _ToolsSection extends StatelessWidget {
  const _ToolsSection();

  @override
  Widget build(BuildContext context) => _Section(
    title: tr('Tools'),
    subtitle: tr('Nothing here runs unless you press it.'),
    children: [_OptimizeTile()],
  );
}

/// Asks SQLite to gather the statistics it plans queries by.
///
/// The app never did, and on a very large library that can leave the page of an
/// artist with thousands of songs slow to open -- see
/// [MarmeladeDatabase.optimize] for why. It is a button, not something done on
/// every start: it changes nothing a person entered, costs milliseconds, and
/// only needs repeating after the library has grown a great deal.
class _OptimizeTile extends ConsumerStatefulWidget {
  const _OptimizeTile();

  @override
  ConsumerState<_OptimizeTile> createState() => _OptimizeTileState();
}

class _OptimizeTileState extends ConsumerState<_OptimizeTile> {
  var _running = false;

  /// What the last run said, kept on the tile until the next one.
  String? _outcome;
  var _failed = false;

  Future<void> _run() async {
    setState(() {
      _running = true;
      _outcome = null;
    });
    try {
      final result = await ref.read(databaseProvider).optimize();
      if (!mounted) return;
      setState(() {
        _failed = false;
        _outcome = result.wasUpToDate
            ? tr('Nothing to do -- the statistics were already up to date.')
            : tr('Updated the statistics of {0} in {1} ms.', [pluralize(result.tables.length, 'table'), result.elapsed.inMilliseconds]);
      });
    } catch (error, stack) {
      AppLog.instance.error('optimise failed', tag: 'database', error: error, stack: stack, fields: describeDatabaseError(error));
      if (!mounted) return;
      setState(() {
        _failed = true;
        _outcome = tr('Could not optimise the database: {0}', [error]);
      });
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outcome = _outcome;

    return ListTile(
      leading: const Icon(Icons.speed_outlined),
      title: InfoTitle(
        tr('Optimise database'),
        text: tr('Lets the library learn its own shape, so that big pages open quickly, like an artist with thousands of songs. Worth doing once on a large library. Your music, tags and settings stay as they are.'),
        scene: InfoScene.sorting,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Makes big pages open faster.')),
          if (outcome != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              // Announced when it appears: the result is the only thing that
              // changes on this tile, and a screen reader would not otherwise
              // say a word about it.
              child: Semantics(
                liveRegion: true,
                child: Text(
                  outcome,
                  style: theme.textTheme.bodySmall?.copyWith(color: _failed ? theme.colorScheme.error : theme.colorScheme.primary),
                ),
              ),
            ),
        ],
      ),
      trailing: _running
          ? SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: tr('Optimising')))
          : OutlinedButton(onPressed: _run, child: Text(tr('Run'))),
    );
  }
}

/// A titled group of settings.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.subtitle});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        if (subtitle != null) ...[const SizedBox(height: 4), Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))],
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.surfaceContainer,
          child: Column(children: children),
        ),
      ],
    );
  }
}

/// The Library tab: what needs a decision first, then the folders, then the
/// counts.
///
/// Warnings lead, when there are any, because that is where the one at the top
/// of the app sends you -- and they are laid out here rather than as one more
/// entry in the tab's list of sections because they come and go: a gap left
/// where a section was would be a tab that looks broken whenever the library is
/// healthy.
class _LibraryTab extends ConsumerWidget {
  const _LibraryTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final warnings = ref.watch(libraryWarningsProvider);
    final showWarnings = warnings.any ||
        warnings.ignoredEmptyAlbums > 0 ||
        warnings.missing.ignored > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showWarnings) ...const [HandleWarningsSection(), SizedBox(height: 28)],
        const _LibrarySection(),
        const SizedBox(height: 28),
        const _StatisticsSection(),
      ],
    );
  }
}

/// Watched folders, and the scan controls.
class _LibrarySection extends ConsumerWidget {
  const _LibrarySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(libraryFoldersProvider);
    final progress = ref.watch(indexProgressProvider);
    final jobs = ref.read(indexProgressProvider.notifier);

    return _Section(
      title: tr('Music folders'),
      subtitle: tr('Where Marmelade looks for songs.'),
      children: [
        ...?folders.value?.map((folder) => _FolderTile(folder: folder)),
        if (folders.value?.isEmpty ?? true) ListTile(leading: Icon(Icons.folder_off_outlined), title: Text(tr('No folders yet')), subtitle: Text(tr('Add one to start.'))),
        if (progress != null) _ScanProgressTile(progress: progress),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                FilledButton.icon(onPressed: progress != null ? null : () => pickAndAddMusicFolder(context, ref), icon: const Icon(Icons.create_new_folder_outlined), label: Text(tr('Add folder'))),
                OutlinedButton.icon(
                  onPressed: progress != null || (folders.value?.isEmpty ?? true) ? null : () => _refresh(context, jobs),
                  icon: const Icon(Icons.refresh),
                  label: Text(tr('Refresh library')),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.join_full_outlined),
          title: Text(tr('Find duplicates')),
          subtitle: Text(tr('Songs you have more than once.')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showDuplicatesDialog(context),
        ),
      ],
    );
  }

  Future<void> _refresh(BuildContext context, IndexJobController jobs) async {
    if (!await allowMusicAccess(context)) return;
    final outcomes = await jobs.refreshAll();
    if (!context.mounted) return;
    showScanOutcome(context, outcomes);
  }
}

class _FolderTile extends ConsumerWidget {
  const _FolderTile({required this.folder});

  final LibraryFolder folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final db = ref.watch(databaseProvider);

    return ListTile(
      leading: Icon(folder.enabled ? Icons.folder_outlined : Icons.folder_off_outlined, color: folder.enabled ? null : theme.disabledColor),
      title: Text(folder.displayName ?? folder.path, maxLines: isCompact(context) ? 3 : 1, overflow: TextOverflow.ellipsis),
      subtitle: Text([pluralize(folder.trackedFileCount, 'file'), if (folder.lastScanDurationMs != null) tr('scanned in {0} ms', [folder.lastScanDurationMs]), if (!folder.enabled) 'disabled'].join(' · ')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: folder.enabled,
            onChanged: (value) => (db.update(db.libraryFolders)..where((t) => t.id.equals(folder.id))).write(LibraryFoldersCompanion(enabled: Value(value))),
          ),
          IconButton(tooltip: tr('Remove from library'), onPressed: () => _confirmRemove(context, ref, db), icon: const Icon(Icons.delete_outline)),
        ],
      ),
    );
  }

  /// Removing a folder leaves its songs without a file, so it asks first.
  Future<void> _confirmRemove(BuildContext context, WidgetRef ref, MarmeladeDatabase db) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Remove this folder?')),
        content: Text(
          tr('Your music files are left alone. The {0} from {1} cannot play until the folder is added again.\n\nTo look for new files, use "Refresh library" instead.', [pluralize(folder.trackedFileCount, 'track'), folder.path]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Remove'))),
        ],
      ),
    );
    if (confirmed != true) return;
    await (db.delete(db.libraryFolders)..where((t) => t.id.equals(folder.id))).go();
  }
}

/// A progress row shown while a scan runs.
class _ScanProgressTile extends StatelessWidget {
  const _ScanProgressTile({required this.progress});

  final IndexProgress progress;

  @override
  Widget build(BuildContext context) {
    final label = scanPhaseLabel(progress.phase);

    return ListTile(
      leading: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
      title: Text(label),
      subtitle: progress.total == 0
          ? (progress.detail == null ? null : Text(progress.detail!))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 6),
                LinearProgressIndicator(value: progress.fraction),
                const SizedBox(height: 4),
                Text(tr('{0} of {1}', [progress.completed, progress.total])),
              ],
            ),
    );
  }
}

/// Library counts, and anything waiting for the user's attention.
class _StatisticsSection extends ConsumerWidget {
  const _StatisticsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = ref.watch(libraryCountsProvider);
    final data = counts.value;
    // The badge's count rather than the one in [data], which counts a credit
    // once per song and does not follow decisions as they are made.
    final pendingCredits = ref.watch(pendingCreditCountProvider).value ?? 0;
    // The tabs are built once and shared, so what the page was given is read
    // from the page.
    final onOpenReview = context.findAncestorWidgetOfExactType<SettingsView>()?.onOpenReview;

    return _Section(
      title: tr('Library'),
      children: [
        if (data == null)
          ListTile(title: Text(tr('Counting...')))
        else ...[
          ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: Text(
              '${pluralize(data.tracks, 'track')} · '
              '${pluralize(data.albums, 'album')} · '
              '${pluralize(data.artists, 'artist')}',
            ),
            subtitle: Text(
              tr('{0} · {1} of music', [pluralize(data.files, 'file'), formatDurationLong(data.totalDuration)]),
            ),
          ),
          // Missing files used to be listed here. They are a warning, with
          // things to do about them, so they live under Handle warnings.
          if (pendingCredits > 0)
            ListTile(
              leading: const Icon(Icons.help_outline),
              title: Text(tr('{0} to review', [pluralize(pendingCredits, 'credit')])),
              subtitle: Text(isTouch ? tr('Tap to resolve') : tr('Click to resolve')),
              trailing: const Icon(Icons.chevron_right),
              onTap: onOpenReview,
            ),
        ],
        const _SearchIndexTile(),
        const _ImageCacheTile(),
      ],
    );
  }
}

/// What search knows about, and a way to make it agree with the library again.
///
/// The index is kept up to date as things change, which means a bug in that
/// bookkeeping leaves search quietly wrong -- finding a name nobody has used
/// for months, or missing one that is right there. Rebuilding is a handful of
/// bulk statements, so the repair is cheap; not having one at all is what makes
/// a stale index permanent.
class _SearchIndexTile extends ConsumerStatefulWidget {
  const _SearchIndexTile();

  @override
  ConsumerState<_SearchIndexTile> createState() => _SearchIndexTileState();
}

class _SearchIndexTileState extends ConsumerState<_SearchIndexTile> {
  var _rebuilding = false;

  Future<void> _rebuild() async {
    setState(() => _rebuilding = true);
    try {
      // SearchIndexer.rebuildAll already recovers on its own from a
      // corrupted index -- recreating the tables and rebuilding again --
      // so reaching this catch means that retry also failed.
      await ref.read(searchIndexerProvider).rebuildAll();
      ref.invalidate(searchIndexCountsProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Search index rebuilt'))));
    } catch (error, stack) {
      AppLog.instance.error('search index rebuild failed', tag: 'search', error: error, stack: stack, fields: describeDatabaseError(error));
      if (!mounted) return;
      final corrupt = isDatabaseCorruption(error);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(corrupt ? tr('The search index could not be repaired') : tr('Rebuild failed')),
          content: Text(
            corrupt
                ? tr('The search index is corrupted on disk, and recreating it from scratch just now did not fix it. Your library itself is untouched -- this is only the search index. Closing and reopening marmelade may help; check the log if it keeps happening.')
                : '$error',
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK'))],
        ),
      );
    } finally {
      if (mounted) setState(() => _rebuilding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = ref.watch(searchIndexCountsProvider).value;

    return ListTile(
      leading: const Icon(Icons.manage_search),
      title: Text(tr('Search index')),
      subtitle: Text(switch (counts) {
        null => tr('Counting...'),
        final c when c.trigrams == 0 => tr('No search inside words'),
        final c => pluralize(c.tokens, 'entry', 'entries'),
      }),
      trailing: _rebuilding
          ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
          : IconButton(tooltip: tr('Rebuild from the library'), onPressed: _rebuild, icon: const Icon(Icons.refresh)),
    );
  }
}

/// Forces artwork to redecode from disk.
///
/// Artwork itself is never resized on disk -- [Artwork] decodes straight
/// from the original file at whatever width the widget needs -- so this
/// cannot fix a cover that is genuinely low-resolution in the library. What
/// it clears is Flutter's own decoded-bitmap cache, which is worth trying
/// first regardless: a page that only ever saw a cover small (a grid tile,
/// a search result) can be holding onto that small decode, and this is the
/// only way to make it let go without restarting the app.
class _ImageCacheTile extends StatefulWidget {
  const _ImageCacheTile();

  @override
  State<_ImageCacheTile> createState() => _ImageCacheTileState();
}

class _ImageCacheTileState extends State<_ImageCacheTile> {
  var _clearing = false;

  Future<void> _clear() async {
    setState(() => _clearing = true);
    final cache = PaintingBinding.instance.imageCache;
    final cleared = cache.currentSize;
    cache.clear();
    cache.clearLiveImages();
    if (!mounted) return;
    setState(() => _clearing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cleared == 0
              ? tr('Nothing was cached')
              : tr('Cleared {0} -- reopen a page to see it redecode', [pluralize(cleared, 'cached image')]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.image_not_supported_outlined),
      title: InfoTitle(
        tr('Delete image cache'),
        text: tr('Has every cover loaded again. It cannot help one whose picture is small to begin with.'),
        scene: InfoScene.sharpness,
      ),
      subtitle: Text(tr('For covers that look blurry.')),
      trailing: _clearing
          ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
          : IconButton(tooltip: tr('Clear'), onPressed: _clear, icon: const Icon(Icons.delete_outline)),
    );
  }
}

/// Version, repository link and the debug entry points.
class _AboutSection extends ConsumerWidget {
  const _AboutSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _Section(
      title: tr('About'),
      children: [
        ListTile(
          leading: Icon(Icons.emoji_food_beverage_outlined),
          title: Text('Marmelade'),
          subtitle: Text('we do be jamming'),
          trailing: Icon(Icons.info_outline),
          onTap: () => showAboutDialog(
            context: context,
            applicationVersion: ref.watch(appVersionProvider).value,
            applicationName: 'Marmelade',
            applicationIcon: Padding(padding: EdgeInsets.symmetric(vertical: 8.0), child: Icon(Icons.music_note, size: 40)),
            children: [Text(tr('A practical (and pretty!) music player to jam to.'))],
          ),
        ),
        const UpdatesTile(),
        ListTile(
          leading: const Icon(Icons.code),
          title: Text(tr('Source code')),
          subtitle: Text(tr('Este2013/marmelade on GitHub')),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => launchUrl(Uri.parse(repositoryUrl)),
        ),
      ],
    );
  }
}
