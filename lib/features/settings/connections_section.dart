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
import 'connections_activity.dart';
import 'settings_view.dart' show SettingsTabBody;
import '../../app/screen_size.dart';

/// Where the MCP adapter is, for the snippets. Overridden in tests.
final mcpAdapterPathProvider = Provider<String>((ref) => defaultMcpAdapterPath());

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

  const ConnectionsTab(this.label, this.icon);

  final String label;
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
        TabBar.secondary(
          controller: _controller,
          isScrollable: isCompact(context),
          tabAlignment: isCompact(context) ? TabAlignment.start : null,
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
                        message: 'Activity: ${waiting == 1 ? 'a change waits' : '$waiting changes wait'} for you',
                        child: Badge(label: Text('$waiting')),
                      ),
                    ],
                  ],
                ),
              ),
          ],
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
                    title: 'Control API',
                    subtitle:
                        'Lets apps on this computer -- Claude, ChatGPT, later a Stream '
                        'Deck -- search your library and control playback. Only programs '
                        'running on this PC can connect, and only with the token below.',
                    children: [
                      _SwitchTile(state: state),
                      if (state.phase == ControlPhase.listening) _ClientsTile(clients: state.clients),
                    ],
                  ),
                  _Section(
                    title: 'Access token',
                    subtitle: 'Clients read it, with the port, from the discovery file; you rarely need to copy it yourself.',
                    children: [_TokenTile(state: state), _DiscoveryTile(state: state)],
                  ),
                  const _Section(
                    title: 'Connect a client',
                    subtitle: 'Each client starts marmelade\'s MCP adapter, which talks to this app while it is running.',
                    children: [_ClientChips()],
                  ),
                ],
              ),
              SettingsTabBody(
                key: const Key('connections-permissions'),
                [
                  _Section(
                    title: 'What apps may do',
                    subtitle: 'Enforced by marmelade itself, whatever a client asks. Reading the library is always allowed while the API is on.',
                    children: [
                      for (final tier in PolicyTier.values) _PolicyTile(tier: tier, state: state),
                      const ListTile(
                        dense: true,
                        leading: Icon(Icons.info_outline),
                        title: Text('Ask me keeps a change for you to look at first.'),
                        subtitle: Text('It waits in Activity until you approve or reject it. Apply does it at once; '
                            'either way, what was done can be undone from Activity.'),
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
    ControlPhase.off => state.enabled ? 'Stopped' : 'Off',
    ControlPhase.starting => 'Starting…',
    ControlPhase.listening => 'Listening on 127.0.0.1:${state.port} · API v$apiVersion · ${controlInstance == DiscoveryInfo.debug ? 'debug instance' : 'release instance'}',
    ControlPhase.failed => 'Could not start: ${state.error ?? 'unknown error'}',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final failed = state.phase == ControlPhase.failed;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.hub_outlined),
          title: const Text('Let apps control marmelade'),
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
                label: const Text('Try again'),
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
      return const ListTile(
        leading: Icon(Icons.devices_other_outlined),
        title: Text('No apps connected'),
        subtitle: Text('An app shows here while it has events open, or for ten minutes after its last request.'),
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
                'since ${time.format(client.since)}',
                if (client.lastSeen.isAfter(client.since)) 'last request ${time.format(client.lastSeen)}',
                if (client.listening) 'listening for events',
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
        title: const Text('Make a new token?'),
        content: const Text(
          'Apps connected now are disconnected. Most pick up the new token by themselves the next time they '
          'connect; anything you set up by hand with the old one stops working.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Make a new token')),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(controlServiceProvider.notifier).regenerateToken();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('New token made')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final token = state.token;
    final shown = token.isEmpty ? 'Made the first time the API is switched on' : '${'•' * 20} ${token.substring(token.length - 4)}';
    return ListTile(
      leading: const Icon(Icons.key_outlined),
      title: const Text('Token'),
      subtitle: Text(shown, style: token.isEmpty ? null : const TextStyle(fontFamily: 'Consolas', letterSpacing: 1)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Copy token',
            onPressed: token.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: token));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Token copied')));
                  },
            icon: const Icon(Icons.copy_all_outlined),
          ),
          const SizedBox(width: 4),
          OutlinedButton(onPressed: token.isEmpty ? null : () => _regenerate(context, ref), child: const Text('Regenerate…')),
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
      title: const Text('Discovery file'),
      subtitle: Text(
        path == null ? 'Unknown' : '$path${exists ? '' : '\nWritten while the API is on, removed when it stops.'}',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: 'Show in folder',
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
    final theme = Theme.of(context);
    final adapterPath = ref.watch(mcpAdapterPathProvider);
    final adapterThere = File(adapterPath).existsSync();
    // Full width, like the other cards: left to itself, the card would
    // shrink to the chips.
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final client in McpClient.values)
                ActionChip(
                  avatar: Icon(iconOf(client), size: 18),
                  label: Text(client.label),
                  tooltip: 'How to connect ${client.label}',
                  onPressed: () => showDialog<void>(context: context, builder: (_) => _ConnectDialog(client: client)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            adapterThere
                ? 'Close these apps before updating marmelade: while one is running, Windows will not let the adapter be replaced.'
                : '$mcpAdapterFileName is not next to marmelade.exe in this build. Release downloads include it; '
                      'from source, build it with: dart compile exe mcp/bin/marmelade_mcp.dart -o "$adapterPath"',
            style: theme.textTheme.bodySmall?.copyWith(color: adapterThere ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error),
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
      outcome = SetupOutcome.problem(SetupProblem.failed, 'That did not work: $e');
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
    if (file == null) return const SetupOutcome.problem(SetupProblem.notFound, 'Cannot tell where that file goes on this PC.');
    final opened = await launchUrl(Uri.file(file.path));
    if (!opened) await Process.start('notepad.exe', [file.path]);
    return SetupOutcome.done('Opened ${file.path}');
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
      FilledButton.icon(onPressed: _busy ? null : _addToClaudeDesktop, icon: const Icon(Icons.add_link), label: const Text('Add to Claude Desktop')),
      OutlinedButton.icon(onPressed: _busy ? null : _openConfig, icon: const Icon(Icons.open_in_new), label: const Text('Open config file')),
    ],
    McpClient.claudeCode => [
      FilledButton.icon(onPressed: _busy ? null : _addToClaudeCode, icon: const Icon(Icons.play_arrow), label: const Text('Run')),
    ],
    McpClient.codex => [
      OutlinedButton.icon(onPressed: _busy ? null : _openConfig, icon: const Icon(Icons.open_in_new), label: const Text('Open config.toml')),
    ],
  };

  Widget _result(ThemeData theme) {
    final outcome = _outcome;
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Row(children: [SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 8), Text('Working…')]),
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
                child: OutlinedButton(onPressed: () => _addToClaudeCode(replace: true), child: const Text('Replace it')),
              ),
            if (outcome.problem == SetupProblem.clientRunning)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OutlinedButton(onPressed: _addToClaudeDesktop, child: const Text('I quit it, add now')),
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
      title: Text('Connect ${_client.label}'),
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
                      tooltip: _copied ? 'Copied' : 'Copy',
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
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}

// ------------------------------------------------------------------ policy

class _PolicyTile extends ConsumerWidget {
  const _PolicyTile({required this.tier, required this.state});

  final PolicyTier tier;
  final ControlState state;

  static String _label(PolicyTier tier) => switch (tier) {
    PolicyTier.playback => 'Playback',
    PolicyTier.collections => 'Playlists, tags and favourites',
    PolicyTier.notesNamesLinks => 'Notes, other names, links, lyrics, pictures',
    PolicyTier.renameKindCredits => 'Rename, kind, credits',
    PolicyTier.mergeSplitDelete => 'Merge, split, delete',
  };

  static String _detail(PolicyTier tier) => switch (tier) {
    PolicyTier.playback => 'Play, pause, skip, seek, volume and the queue.',
    PolicyTier.collections => 'Your own collections, not facts about the music.',
    PolicyTier.notesNamesLinks => 'Additions that change no name the library is organised by.',
    PolicyTier.renameKindCredits => 'Changes to who is who, and who is credited where.',
    PolicyTier.mergeSplitDelete => 'Merging duplicates; deleting playlists, tags and franchises. Always asks you first, and can be undone.',
  };

  static String _policyLabel(TierPolicy policy) => switch (policy) {
    TierPolicy.off => 'Off',
    TierPolicy.ask => 'Ask me',
    TierPolicy.apply => 'Apply',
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
