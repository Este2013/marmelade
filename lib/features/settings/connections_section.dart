import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:intl/intl.dart' show DateFormat;
import 'package:marmelade_control/marmelade_control.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/control/client_setup.dart';
import '../../services/control/connect_snippets.dart';
import '../../services/control/control_server.dart';
import '../../services/control/control_service.dart';
import '../../services/control/mcp_adapter.dart';
import 'connections_activity.dart';
import 'settings_view.dart' show SettingsTabBody;
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';
import '../../widgets/mouse_scrolls_sideways.dart';

/// What connects clients for the person. Overridden in tests.
final clientSetupProvider = Provider<ClientSetup>((ref) => ClientSetup());

/// The Claude Code executable to name in the snippet, when a terminal would
/// not find `claude` by itself -- the copy inside Claude Desktop, typically.
/// Null when `claude` is on PATH, or when there is none.
final claudeCodeExecutableProvider = FutureProvider<String?>((ref) async {
  final setup = ref.watch(clientSetupProvider);
  if (setup.claudeOnPath() != null) return null;
  return setup.findClaudeCode();
});

/// The three parts of Settings > Connections, in the order of the tabs at its
/// top.
enum ConnectionsTab {
  connect('Connect apps', Icons.cable),
  permissions('Permissions', Icons.shield_outlined),
  activity('Activity', Icons.history);

  const ConnectionsTab(this._label, this.icon);

  final String _label;
  String get label => tr(_label);
  final IconData icon;
}

/// Settings > Connections: the control API that lets other programs on this
/// computer read the library and drive playback.
///
/// Everything a client is allowed to do is decided here, and only here: the
/// API has no route that changes any of it.
///
/// Three tabs, chosen from a bar at the top: setting a client up, what
/// clients may do, and what they did. One long page held all three, and the
/// part that grows -- Activity -- was always at the bottom of it, under
/// everything that is set once and left alone.
class ConnectionsSection extends ConsumerStatefulWidget {
  const ConnectionsSection({super.key});

  @override
  ConsumerState<ConnectionsSection> createState() => _ConnectionsSectionState();
}

class _ConnectionsSectionState extends ConsumerState<ConnectionsSection>
    with SingleTickerProviderStateMixin {
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    // Asked for before this page was ever built: the first look is Activity.
    _controller = TabController(
      length: ConnectionsTab.values.length,
      vsync: this,
      initialIndex: ref.read(showActivityProvider) > 0 ? ConnectionsTab.activity.index : 0,
    )..addListener(() {
        if (mounted) setState(() {});
      });
    // Review on a proposal's snack bar asks for Activity. Handled here as well
    // as in ActivitySection, which scrolls itself into view: that only helps
    // once its tab is the one showing.
    ref.listenManual(showActivityProvider, (_, _) {
      if (mounted) _controller.animateTo(ConnectionsTab.activity.index);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(controlServiceProvider);
    final waiting = [
      for (final change in ref.watch(controlActivityProvider).value ?? const <ChangeDto>[])
        if (change.status == ChangeStatus.pending) change,
    ].length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Secondary tabs, under Settings' own: the desktop way to split a page
        // that is itself a tab. A bar at the bottom read as the app's own
        // navigation rather than this page's.
        MouseScrollsSideways(
          child: TabBar.secondary(
            controller: _controller,
            isScrollable: isToolbarShort(context),
            tabAlignment: isToolbarShort(context) ? TabAlignment.start : null,
            tabs: [
              for (final tab in ConnectionsTab.values)
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(tab.icon, size: 18),
                      const SizedBox(width: 8),
                      Text(tab.label),
                      // Changes waiting for a decision, counted on the tab
                      // that has them, so they are not missed from the other two.
                      if (tab == ConnectionsTab.activity && waiting > 0) ...[
                        const SizedBox(width: 8),
                        Tooltip(
                          message: tr('Activity: {0} {0:change waits|changes wait} for you', [waiting]),
                          child: Badge(label: Text('$waiting')),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          // All three kept built, so each keeps its scroll position and a
          // dialog opened from one is not torn down by looking at another.
          // The ones not showing are offstage: out of the semantics tree and
          // out of hit testing. Not a TabBarView: no swiping between them.
          child: IndexedStack(
            index: _controller.index,
            children: [
              SettingsTabBody(
                key: const Key('connections-connect'),
                [
                  _Section(
                    title: tr('Control API'),
                    subtitle:
                        tr('Lets apps on this PC search your library and control playback.'),
                    children: [
                      _SwitchTile(state: state),
                      if (state.phase == ControlPhase.listening) _ClientsTile(clients: state.clients),
                    ],
                  ),
                  _Section(
                    title: tr('Access token'),
                    subtitle: tr('Apps find it by themselves. You rarely need to copy it.'),
                    children: [_TokenTile(state: state), _DiscoveryTile(state: state)],
                  ),
                  _Section(
                    title: tr('Connect a client'),
                    subtitle: tr('It works while Marmelade is running.'),
                    children: [_ClientChips()],
                  ),
                ],
              ),
              SettingsTabBody(
                key: const Key('connections-permissions'),
                [
                  _Section(
                    title: tr('What apps may do'),
                    subtitle: tr('Reading the library is always allowed while the API is on.'),
                    children: [
                      for (final tier in PolicyTier.values) _PolicyTile(tier: tier, state: state),
                      ListTile(
                        dense: true,
                        leading: Icon(Icons.info_outline),
                        title: Text(tr('Ask me keeps a change for you to look at first.')),
                        subtitle: Text(tr('Either way, it can be undone from Activity.')),
                      ),
                    ],
                  ),
                ],
              ),
              const SettingsTabBody(key: Key('connections-activity'), [ActivitySection()]),
            ],
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ switch

class _SwitchTile extends ConsumerWidget {
  const _SwitchTile({required this.state});

  final ControlState state;

  String get _status => switch (state.phase) {
    ControlPhase.off => state.enabled ? tr('Stopped') : tr('Off'),
    ControlPhase.starting => tr('Starting…'),
    ControlPhase.listening => tr('Listening on 127.0.0.1:{0} · API v{1} · {2}', [state.port, apiVersion, controlInstance == DiscoveryInfo.debug ? tr('debug instance') : tr('release instance')]),
    ControlPhase.failed => tr('Could not start: {0}', [state.error ?? tr('unknown error')]),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final failed = state.phase == ControlPhase.failed;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.hub_outlined),
          title: Text(tr('Let apps control marmelade')),
          subtitle: Semantics(
            liveRegion: true,
            child: Text(_status, style: failed ? TextStyle(color: theme.colorScheme.error) : null),
          ),
          value: state.enabled,
          onChanged: !state.loaded || state.phase == ControlPhase.starting
              ? null
              : (on) => ref.read(controlServiceProvider.notifier).setEnabled(on),
        ),
        if (failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: () => ref.read(controlServiceProvider.notifier).retry(),
                icon: const Icon(Icons.refresh),
                label: Text(tr('Try again')),
              ),
            ),
          ),
      ],
    );
  }
}

class _ClientsTile extends StatelessWidget {
  const _ClientsTile({required this.clients});

  final List<ConnectedClient> clients;

  @override
  Widget build(BuildContext context) {
    if (clients.isEmpty) {
      return ListTile(
        leading: Icon(Icons.devices_other_outlined),
        title: Text(tr('No apps connected')),
        subtitle: Text(tr('Apps used in the last ten minutes show here.')),
      );
    }
    final time = DateFormat.Hm();
    return Column(
      children: [
        for (final client in clients)
          ListTile(
            leading: Icon(client.listening ? Icons.sensors : Icons.devices_other_outlined),
            title: Text(client.name),
            subtitle: Text(
              [
                tr('since {0}', [time.format(client.since)]),
                if (client.lastSeen.isAfter(client.since)) tr('last request {0}', [time.format(client.lastSeen)]),
                if (client.listening) tr('listening for events'),
              ].join(' · '),
            ),
          ),
      ],
    );
  }
}

// ------------------------------------------------------------------- token

class _TokenTile extends ConsumerWidget {
  const _TokenTile({required this.state});

  final ControlState state;

  Future<void> _regenerate(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Make a new token?')),
        content: Text(
          tr('Apps connected now are disconnected. Most pick up the new token by themselves the next time they connect; anything you set up by hand with the old one stops working.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Make a new token'))),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(controlServiceProvider.notifier).regenerateToken();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('New token made'))));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final token = state.token;
    final shown = token.isEmpty ? tr('Made the first time the API is switched on') : '${'•' * 20} ${token.substring(token.length - 4)}';
    return ListTile(
      leading: const Icon(Icons.key_outlined),
      title: Text(tr('Token')),
      subtitle: Text(shown, style: token.isEmpty ? null : const TextStyle(fontFamily: 'Consolas', letterSpacing: 1)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: tr('Copy token'),
            onPressed: token.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: token));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Token copied'))));
                  },
            icon: const Icon(Icons.copy_all_outlined),
          ),
          const SizedBox(width: 4),
          OutlinedButton(onPressed: token.isEmpty ? null : () => _regenerate(context, ref), child: Text(tr('Regenerate…'))),
        ],
      ),
    );
  }
}

class _DiscoveryTile extends StatelessWidget {
  const _DiscoveryTile({required this.state});

  final ControlState state;

  @override
  Widget build(BuildContext context) {
    final path = state.discoveryPath;
    final exists = path != null && File(path).existsSync();
    return ListTile(
      leading: const Icon(Icons.description_outlined),
      title: Text(tr('Discovery file')),
      subtitle: Text(
        path == null ? tr('Unknown') : '$path${exists ? '' : tr('\nWritten while the API is on, removed when it stops.')}',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: tr('Show in folder'),
        onPressed: path == null || !exists ? null : () => launchUrl(Uri.file(File(path).parent.path)),
        icon: const Icon(Icons.folder_open_outlined),
      ),
    );
  }
}

// ----------------------------------------------------------------- clients

/// One chip per client; each opens its instructions in a dialog. The
/// instructions are long and only wanted once, so they stay out of the page.
class _ClientChips extends ConsumerWidget {
  const _ClientChips();

  static IconData iconOf(McpClient client) => switch (client) {
    McpClient.claudeDesktop => Icons.desktop_windows_outlined,
    McpClient.claudeCode => Icons.terminal,
    McpClient.codex => Icons.code,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Full width, like the other cards: left to itself, the card would
    // shrink to the chips.
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _AdapterCard(),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final client in McpClient.values)
                ActionChip(
                  avatar: Icon(iconOf(client), size: 18),
                  label: Text(client.label),
                  tooltip: tr('How to connect {0}', [client.label]),
                  onPressed: () => showDialog<void>(context: context, builder: (_) => _ConnectDialog(client: client)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Offers this version's MCP adapter when the one beside the app is missing or
/// of no use. Nothing otherwise.
class _AdapterCard extends ConsumerWidget {
  const _AdapterCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(mcpAdapterStatusProvider).value;
    final download = ref.watch(mcpAdapterDownloadProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (status == null || status == McpAdapterStatus.ready) {
      if (!download.done) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Semantics(
          liveRegion: true,
          child: Text(
            tr('{0} is in place. Restart the apps that were using it.', [mcpAdapterFileName]),
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.primary),
          ),
        ),
      );
    }

    final path = ref.watch(mcpAdapterPathProvider);
    final downloads = ref.read(mcpAdapterDownloadProvider.notifier);
    final small = theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            switch (status) {
              McpAdapterStatus.outdated => tr('{0} is from another version', [mcpAdapterFileName]),
              McpAdapterStatus.broken => tr('{0} does not start', [mcpAdapterFileName]),
              _ => tr('{0} is missing', [mcpAdapterFileName]),
            },
            style: theme.textTheme.titleSmall?.copyWith(color: scheme.onPrimaryContainer),
          ),
          const SizedBox(height: 4),
          Text(tr('These apps need it to reach Marmelade.'), style: small),
          if (path.contains(r'\build\windows\')) ...[
            const SizedBox(height: 4),
            SelectableText(
              tr('From source: {0}', ['dart compile exe mcp/bin/marmelade_mcp.dart -o "$path"']),
              style: small,
            ),
          ],
          if (download.problem case final problem?) ...[
            const SizedBox(height: 10),
            Semantics(liveRegion: true, child: Text(problem, style: small?.copyWith(fontWeight: FontWeight.w600))),
          ],
          const SizedBox(height: 12),
          if (download.progress case final progress?) ...[
            // Nothing to measure until GitHub has said which file it is.
            LinearProgressIndicator(value: progress == 0 ? null : progress),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: downloads.cancel, child: Text(tr('Stop'))),
          ] else
            FilledButton.icon(
              onPressed: downloads.download,
              icon: const Icon(Icons.download, size: 16),
              label: Text(download.problem == null ? tr('Download') : tr('Try again')),
            ),
        ],
      ),
    );
  }
}

/// How to connect one client: where it goes, the snippet, and the buttons
/// that do it for you, with what they did shown underneath.
class _ConnectDialog extends ConsumerStatefulWidget {
  const _ConnectDialog({required this.client});

  final McpClient client;

  @override
  ConsumerState<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends ConsumerState<_ConnectDialog> {
  McpClient get _client => widget.client;

  /// What the last button press did, shown under the snippet.
  SetupOutcome? _outcome;
  var _busy = false;
  var _copied = false;

  Future<void> _do(Future<SetupOutcome> Function(ClientSetup setup) step) async {
    setState(() {
      _busy = true;
      _outcome = null;
    });
    SetupOutcome outcome;
    try {
      outcome = await step(ref.read(clientSetupProvider));
    } catch (e) {
      outcome = SetupOutcome.problem(SetupProblem.failed, tr('That did not work: {0}', [e]));
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _outcome = outcome;
    });
  }

  Future<void> _addToClaudeCode({bool replace = false}) => _do(
    (setup) => setup.addToClaudeCode(adapterPath: ref.read(mcpAdapterPathProvider), instance: controlInstance, replace: replace),
  );

  Future<void> _addToClaudeDesktop() =>
      _do((setup) => setup.addToClaudeDesktop(adapterPath: ref.read(mcpAdapterPathProvider), instance: controlInstance));

  /// Opens the client's config in whatever opens that kind of file, or in
  /// Notepad when nothing does (a .toml has no default app on most PCs).
  Future<void> _openConfig() => _do((setup) async {
    final file = await setup.configFileFor(_client);
    if (file == null) return SetupOutcome.problem(SetupProblem.notFound, tr('Cannot tell where that file goes on this PC.'));
    final opened = await launchUrl(Uri.file(file.path));
    if (!opened) await Process.start('notepad.exe', [file.path]);
    return SetupOutcome.done(tr('Opened {0}', [file.path]));
  });

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  List<Widget> _actions() => switch (_client) {
    McpClient.claudeDesktop => [
      FilledButton.icon(onPressed: _busy ? null : _addToClaudeDesktop, icon: const Icon(Icons.add_link), label: Text(tr('Add to Claude Desktop'))),
      OutlinedButton.icon(onPressed: _busy ? null : _openConfig, icon: const Icon(Icons.open_in_new), label: Text(tr('Open config file'))),
    ],
    McpClient.claudeCode => [
      FilledButton.icon(onPressed: _busy ? null : _addToClaudeCode, icon: const Icon(Icons.play_arrow), label: Text(tr('Run'))),
    ],
    McpClient.codex => [
      OutlinedButton.icon(onPressed: _busy ? null : _openConfig, icon: const Icon(Icons.open_in_new), label: Text(tr('Open config.toml'))),
    ],
  };

  Widget _result(ThemeData theme) {
    final outcome = _outcome;
    if (_busy) {
      return Padding(
        padding: EdgeInsets.only(top: 12),
        child: Row(children: [SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 8), Text(tr('Working…'))]),
      );
    }
    if (outcome == null) return const SizedBox.shrink();
    final colour = outcome.ok ? theme.colorScheme.primary : theme.colorScheme.error;
    final output = outcome.output;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      // Announced when it appears: it is the only thing that changes after a
      // press, and a screen reader would otherwise say nothing.
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(outcome.message, style: theme.textTheme.bodyMedium?.copyWith(color: colour)),
            if (output != null && output.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(6)),
                padding: const EdgeInsets.all(8),
                child: SelectableText(output, style: const TextStyle(fontFamily: 'Consolas', fontSize: 12)),
              ),
            ],
            if (outcome.problem == SetupProblem.alreadyExists)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OutlinedButton(onPressed: () => _addToClaudeCode(replace: true), child: Text(tr('Replace it'))),
              ),
            if (outcome.problem == SetupProblem.clientRunning)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OutlinedButton(onPressed: _addToClaudeDesktop, child: Text(tr('I quit it, add now'))),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final adapterPath = ref.watch(mcpAdapterPathProvider);
    // Named in the command only when a terminal would not find `claude`.
    final claudeExecutable = _client == McpClient.claudeCode ? ref.watch(claudeCodeExecutableProvider).value : null;
    final snippet = connectSnippet(_client, adapterPath: adapterPath, instance: controlInstance, claudeExecutable: claudeExecutable);

    return AlertDialog(
      icon: Icon(_ClientChips.iconOf(_client)),
      title: Text(tr('Connect {0}', [_client.label])),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(snippet.where, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(snippet.text, style: const TextStyle(fontFamily: 'Consolas', fontSize: 13)),
                    ),
                    IconButton(
                      tooltip: _copied ? tr('Copied') : tr('Copy'),
                      onPressed: () => _copy(snippet.text),
                      icon: Icon(_copied ? Icons.check : Icons.copy_all_outlined),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: _actions()),
              _result(theme),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Close')))],
    );
  }
}

// ------------------------------------------------------------------ policy

class _PolicyTile extends ConsumerWidget {
  const _PolicyTile({required this.tier, required this.state});

  final PolicyTier tier;
  final ControlState state;

  static String _label(PolicyTier tier) => switch (tier) {
    PolicyTier.playback => tr('Playback'),
    PolicyTier.collections => tr('Playlists, tags and favourites'),
    PolicyTier.notesNamesLinks => tr('Notes, other names, links, lyrics, pictures'),
    PolicyTier.renameKindCredits => tr('Rename, kind, credits'),
    PolicyTier.mergeSplitDelete => tr('Merge, split, delete'),
  };

  static String _detail(PolicyTier tier) => switch (tier) {
    PolicyTier.playback => tr('Play, pause, skip, seek, volume and the queue.'),
    PolicyTier.collections => tr('Your own collections, not facts about the music.'),
    PolicyTier.notesNamesLinks => tr('Additions that change no name the library is organised by.'),
    PolicyTier.renameKindCredits => tr('Changes to who is who, and who is credited where.'),
    PolicyTier.mergeSplitDelete => tr('Merging duplicates; deleting playlists, tags and franchises. Always asks you first, and can be undone.'),
  };

  static String _policyLabel(TierPolicy policy) => switch (policy) {
    TierPolicy.off => tr('Off'),
    TierPolicy.ask => tr('Ask me'),
    TierPolicy.apply => tr('Apply'),
  };

  /// Playback has no Ask: there is nothing to review a play request against.
  /// Merge, split and delete have no Apply (not shown at all).
  bool _offered(TierPolicy policy) => switch (tier) {
    PolicyTier.playback => policy != TierPolicy.ask,
    _ => true,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = state.policyOf(tier);
    final live = state.loaded;
    final choice = SegmentedButton<TierPolicy>(
      segments: [
        for (final policy in TierPolicy.values)
          if (policy != TierPolicy.apply || tier.allowsApply)
            ButtonSegment(value: policy, label: Text(_policyLabel(policy)), enabled: live && _offered(policy)),
      ],
      selected: {current},
      showSelectedIcon: false,
      onSelectionChanged: live ? (picked) => ref.read(controlServiceProvider.notifier).setPolicy(tier, picked.first) : null,
    );
    // Under the words on a phone, not squeezing them beside it.
    final phone = isCompact(context);
    return ListTile(
      title: Text(_label(tier)),
      subtitle: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(_detail(tier)), const SizedBox(height: 8), choice],
            )
          : Text(_detail(tier)),
      trailing: phone ? null : choice,
    );
  }
}

/// A titled group of settings, the same shape as the other tabs' sections.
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
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.surfaceContainer,
          child: Column(children: children),
        ),
      ],
    );
  }
}
