import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/features/settings/connections_section.dart';
import 'package:marmelade/services/control/client_setup.dart';
import 'package:marmelade/services/control/connect_snippets.dart';
import 'package:marmelade/services/control/control_server.dart';
import 'package:marmelade/services/control/control_service.dart';
import 'package:marmelade/services/control/mcp_adapter.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../support/phone_screen.dart';

/// A control service with no server behind it: the page's wiring is what is
/// under test here; the service itself has its own tests.
class _FakeControl extends ControlService {
  _FakeControl(this.initial);

  final ControlState initial;
  final switched = <bool>[];
  final policies = <(PolicyTier, TierPolicy)>[];

  @override
  ControlState build() => initial;

  @override
  Future<void> get ready async {}

  @override
  Future<void> setEnabled(bool on) async {
    switched.add(on);
    state = state.copyWith(
      enabled: on,
      phase: on ? ControlPhase.listening : ControlPhase.off,
      port: on ? 50123 : null,
      clearPort: !on,
      token: 'abcdefghijklmnopqrstuvwxyz0123456789-_AB',
    );
  }

  @override
  Future<void> setPolicy(PolicyTier tier, TierPolicy policy) async {
    policies.add((tier, policy));
    state = state.copyWith(policy: {...state.policy, tier: policy});
  }
}

/// Client setup that runs nothing and answers from a script.
class _FakeSetup extends ClientSetup {
  _FakeSetup() : super(environment: const {});

  final calls = <String>[];
  final answers = <SetupOutcome>[];

  @override
  String? claudeOnPath() => null;

  @override
  Future<String?> findClaudeCode() async => null;

  @override
  Future<SetupOutcome> addToClaudeCode({required String adapterPath, required String instance, bool replace = false}) async {
    calls.add(replace ? 'code:replace' : 'code');
    return answers.removeAt(0);
  }

  @override
  Future<SetupOutcome> addToClaudeDesktop({required String adapterPath, required String instance}) async {
    calls.add('desktop');
    return answers.removeAt(0);
  }
}

/// A download that goes no further than being asked for.
class _FakeDownload extends McpAdapterDownloader {
  _FakeDownload(this.initial);

  final McpAdapterDownload initial;
  final asked = <String>[];

  @override
  McpAdapterDownload build() => initial;

  @override
  Future<void> download() async => asked.add('download');

  @override
  void cancel() => asked.add('cancel');
}

void main() {
  const adapter = r'C:\Program Files\marmelade\marmelade_mcp.exe';
  late _FakeSetup setup;
  late _FakeDownload download;
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });
  tearDown(() => db.close());

  Future<_FakeControl> pump(
    WidgetTester tester, {
    ControlState state = const ControlState(loaded: true),
    double width = 1200,
    List<ChangeDto> changes = const [],
    McpAdapterStatus adapterStatus = McpAdapterStatus.ready,
    McpAdapterDownload downloading = const McpAdapterDownload(),
  }) async {
    download = _FakeDownload(downloading);
    final fake = _FakeControl(state);
    setup = _FakeSetup();
    await tester.binding.setSurfaceSize(Size(width, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // The Activity list reads the journal; an empty one here.
          databaseProvider.overrideWithValue(db),
          // Activity has a test of its own; an empty list keeps drift's
          // stream timers out of this one.
          controlActivityProvider.overrideWith((ref) => Stream.value(changes)),
          controlServiceProvider.overrideWith(() => fake),
          mcpAdapterPathProvider.overrideWithValue(adapter),
          mcpAdapterStatusProvider.overrideWith((ref) async => adapterStatus),
          mcpAdapterDownloadProvider.overrideWith(() => download),
          clientSetupProvider.overrideWithValue(setup),
        ],
        // As settings hosts it: the whole tab, which scrolls by itself and
        // has its tabs at the top.
        child: const MaterialApp(home: Scaffold(body: ConnectionsSection())),
      ),
    );
    await tester.pump();
    return fake;
  }

  testWidgets('off by default, and the switch turns it on', (tester) async {
    final fake = await pump(tester);
    expect(find.text('Off'), findsWidgets);

    await tester.tap(find.widgetWithText(SwitchListTile, 'Let apps control marmelade'));
    await tester.pump();
    expect(fake.switched, [true]);
    expect(find.textContaining('Listening on 127.0.0.1:50123'), findsOne);
    expect(find.text('No apps connected'), findsOne);
    expect(find.textContaining('-_AB'), findsOne,
        reason: 'the token is masked down to its last four characters');
    expect(find.textContaining('abcdefgh'), findsNothing);
  });

  testWidgets('connected apps are listed by the name they gave', (tester) async {
    final now = DateTime.now();
    await pump(tester,
        state: ControlState(
          loaded: true,
          enabled: true,
          phase: ControlPhase.listening,
          port: 50123,
          token: 'abcdefghijklmnopqrstuvwxyz',
          clients: [
            ConnectedClient(name: 'Claude Desktop', since: now, lastSeen: now, listening: false),
            ConnectedClient(name: 'Stream Deck', since: now, lastSeen: now, listening: true),
          ],
        ));
    expect(find.text('Claude Desktop'), findsWidgets);
    expect(find.text('Stream Deck'), findsOne);
    expect(find.textContaining('listening for events'), findsOne);
  });

  testWidgets('a failed start says why and offers to try again', (tester) async {
    await pump(tester,
        state: const ControlState(
            loaded: true, enabled: true, phase: ControlPhase.failed, error: 'port in use'));
    expect(find.textContaining('Could not start: port in use'), findsOne);
    expect(find.text('Try again'), findsOne);
  });

  /// Switches to one of the page's tabs, from the bar at its top.
  Future<void> show(WidgetTester tester, ConnectionsTab tab) async {
    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text(tab.label)));
    await tester.pumpAndSettle();
  }

  int selectedTab(WidgetTester tester) => tester.widget<TabBar>(find.byType(TabBar)).controller!.index;

  group('the tabs at the top', () {
    testWidgets('open on Connect apps, which holds the first three sections', (tester) async {
      await pump(tester);
      expect(selectedTab(tester), ConnectionsTab.connect.index);
      expect(
        [for (final tab in ConnectionsTab.values) find.descendant(of: find.byType(TabBar), matching: find.text(tab.label))],
        everyElement(findsOne),
      );
      expect(tester.getTopLeft(find.byType(TabBar)).dy, 0, reason: 'above the content, not under it');

      for (final title in ['Control API', 'Access token', 'Connect a client']) {
        expect(find.text(title), findsOne, reason: title);
      }
      expect(find.text('What apps may do'), findsNothing);
      expect(find.text('Tell me when an app changes something'), findsNothing);
    });

    testWidgets('Permissions holds what apps may do, and only that', (tester) async {
      await pump(tester);
      await show(tester, ConnectionsTab.permissions);

      expect(find.text('What apps may do'), findsOne);
      expect(find.text('Playback'), findsOne);
      expect(find.text('Control API'), findsNothing);
      expect(find.text('Tell me when an app changes something'), findsNothing);
    });

    testWidgets('Activity holds the list, and a page asked to show it opens there', (tester) async {
      await pump(tester);
      await show(tester, ConnectionsTab.activity);
      expect(find.text('Tell me when an app changes something'), findsOne);
      expect(find.text('Control API'), findsNothing);

      // Back to the first tab, then Review on a proposal's snack bar.
      await show(tester, ConnectionsTab.connect);
      final container = ProviderScope.containerOf(tester.element(find.byType(ConnectionsSection)));
      container.read(showActivityProvider.notifier).set(container.read(showActivityProvider) + 1);
      await tester.pumpAndSettle();
      expect(selectedTab(tester), ConnectionsTab.activity.index);
      expect(find.text('Tell me when an app changes something'), findsOne);
    });

    testWidgets('changes waiting for a decision are counted on Activity', (tester) async {
      ChangeDto change(int id, ChangeStatus status) => ChangeDto(
            id: id,
            client: 'Claude',
            status: status,
            tier: PolicyTier.renameKindCredits,
            createdAt: DateTime.utc(2026, 11, 27),
            ops: const [],
          );
      await pump(tester, changes: [
        change(1, ChangeStatus.pending),
        change(2, ChangeStatus.pending),
        change(3, ChangeStatus.applied),
      ]);
      await tester.pump();

      final badge = find.descendant(of: find.byType(TabBar), matching: find.byType(Badge));
      final shown = [
        for (final b in tester.widgetList<Badge>(badge))
          if (b.isLabelVisible) (b.label! as Text).data,
      ];
      expect(shown, ['2']);
      expect(find.ancestor(of: badge, matching: find.byType(Tab)), findsOne);
      expect(
        find.descendant(of: find.ancestor(of: badge, matching: find.byType(Tab)), matching: find.text('Activity')),
        findsOne,
        reason: 'on the Activity tab',
      );
    });

    testWidgets('the bar stays put while a tab scrolls', (tester) async {
      await pump(tester, width: 1200);
      await tester.binding.setSurfaceSize(const Size(1200, 500));
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(find.byType(TabBar));
      await tester.drag(find.byKey(const Key('connections-connect')), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(TabBar)), before);
    });
  });

  testWidgets('every tier can be set; playback never to "ask", merge never to "apply"', (tester) async {
    final fake = await pump(tester);
    await show(tester, ConnectionsTab.permissions);

    List<ButtonSegment<TierPolicy>> segmentsOf(String label) {
      final tile = find.ancestor(of: find.text(label), matching: find.byType(ListTile));
      final button = tester.widget<SegmentedButton<TierPolicy>>(
          find.descendant(of: tile, matching: find.byType(SegmentedButton<TierPolicy>)));
      return button.segments;
    }

    final playback = segmentsOf('Playback');
    expect({for (final s in playback) s.value: s.enabled},
        {TierPolicy.off: true, TierPolicy.ask: false, TierPolicy.apply: true});

    for (final label in ['Playlists, tags and favourites', 'Notes, other names, links, lyrics, pictures', 'Rename, kind, credits']) {
      expect(segmentsOf(label).every((s) => s.enabled), isTrue, reason: label);
    }
    expect({for (final s in segmentsOf('Merge, split, delete')) s.value: s.enabled},
        {TierPolicy.off: true, TierPolicy.ask: true},
        reason: 'always reviewed: Apply is not even offered');

    final off = find.descendant(
      of: find.ancestor(of: find.text('Playback'), matching: find.byType(ListTile)),
      matching: find.text('Off'),
    );
    await tester.tap(off);
    await tester.pump();
    expect(fake.policies, [(PolicyTier.playback, TierPolicy.off)]);
  });

  /// Opens a client's dialog from its chip.
  Future<void> open(WidgetTester tester, McpClient client) async {
    await tester.tap(find.widgetWithText(ActionChip, client.label));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOne);
  }

  testWidgets('the page has a chip per client and no snippet until one is picked', (tester) async {
    await pump(tester);
    for (final client in McpClient.values) {
      expect(find.widgetWithText(ActionChip, client.label), findsOne, reason: client.name);
    }
    expect(find.textContaining('mcpServers'), findsNothing);
    expect(find.text('Run'), findsNothing);
  });

  testWidgets('every client gets a snippet pointing at the adapter', (tester) async {
    await pump(tester);
    for (final client in McpClient.values) {
      await open(tester, client);
      final snippet = connectSnippet(client, adapterPath: adapter, instance: controlInstance);
      expect(find.text('Connect ${client.label}'), findsOne);
      expect(find.text(snippet.text), findsOne, reason: client.name);
      expect(find.text(snippet.where), findsOne, reason: client.name);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }
  });

  testWidgets('Run adds to Claude Code, and offers to replace an existing entry', (tester) async {
    await pump(tester);
    await open(tester, McpClient.claudeCode);

    setup.answers.add(const SetupOutcome.problem(
      SetupProblem.alreadyExists,
      'Claude Code already has a server called marmelade. Replace it with this one?',
      output: 'MCP server marmelade already exists in user config',
    ));
    await tester.tap(find.text('Run'));
    await tester.pump();
    expect(find.textContaining('already has a server'), findsOne);
    expect(find.text('MCP server marmelade already exists in user config'), findsOne,
        reason: 'what Claude Code printed is shown');

    setup.answers.add(const SetupOutcome.done('Added to Claude Code.', output: 'Added stdio MCP server marmelade'));
    await tester.tap(find.text('Replace it'));
    await tester.pump();
    expect(setup.calls, ['code', 'code:replace']);
    expect(find.text('Added to Claude Code.'), findsOne);
    expect(find.text('Replace it'), findsNothing);
  });

  testWidgets('Claude Desktop is asked to be quit first, then added', (tester) async {
    await pump(tester);
    await open(tester, McpClient.claudeDesktop);
    setup.answers.add(const SetupOutcome.problem(SetupProblem.clientRunning, 'Claude Desktop is running. Quit it completely.'));
    await tester.tap(find.text('Add to Claude Desktop'));
    await tester.pump();
    expect(find.textContaining('Quit it completely'), findsOne);

    setup.answers.add(const SetupOutcome.done('Added to Claude Desktop.'));
    await tester.tap(find.text('I quit it, add now'));
    await tester.pump();
    expect(setup.calls, ['desktop', 'desktop']);
    expect(find.text('Added to Claude Desktop.'), findsOne);
    expect(find.text('Open config file'), findsOne);
  });

  testWidgets('Codex gets a button that opens its config', (tester) async {
    await pump(tester);
    await open(tester, McpClient.codex);
    expect(find.text('Open config.toml'), findsOne);
    expect(find.text('Run'), findsNothing);
  });

  testWidgets('lays out at the narrowest window without overflowing', (tester) async {
    // The window's minimum is 860 logical pixels, less the navigation rail.
    await pump(tester,
        width: 760,
        state: const ControlState(
            loaded: true, enabled: true, phase: ControlPhase.listening, port: 50123, token: 'abcdefghijklmnop'));
    expect(tester.takeException(), isNull);
  });

  group('the MCP adapter', () {
    testWidgets('is not mentioned when it is there and fits', (tester) async {
      await pump(tester);
      await tester.pump();
      expect(find.textContaining('marmelade_mcp.exe'), findsNothing);
      expect(find.text('Download'), findsNothing);
    });

    testWidgets('can be downloaded when it is missing, does not fit, or does not start', (tester) async {
      for (final (status, title) in [
        (McpAdapterStatus.missing, 'marmelade_mcp.exe is missing'),
        (McpAdapterStatus.outdated, 'marmelade_mcp.exe is from another version'),
        (McpAdapterStatus.broken, 'marmelade_mcp.exe does not start'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await pump(tester, adapterStatus: status);
        await tester.pump();
        expect(find.text(title), findsOne);
        await tester.tap(find.text('Download'));
        expect(download.asked, ['download']);
      }
    });

    testWidgets('shows how far the download is, and stops it', (tester) async {
      await pump(tester, adapterStatus: McpAdapterStatus.missing, downloading: const McpAdapterDownload(progress: 0.4));
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.4);
      expect(find.text('Download'), findsNothing);
      await tester.tap(find.text('Stop'));
      expect(download.asked, ['cancel']);
    });

    testWidgets('says why a download did not work', (tester) async {
      await pump(tester, adapterStatus: McpAdapterStatus.missing, downloading: const McpAdapterDownload(problem: 'No network.'));
      await tester.pump();
      expect(find.text('No network.'), findsOne);
      expect(find.text('Try again'), findsOne);
    });

    testWidgets('says to restart the apps once it is in place', (tester) async {
      await pump(tester, downloading: const McpAdapterDownload(done: true));
      await tester.pump();
      expect(find.textContaining('Restart the apps'), findsOne);
      expect(find.text('Download'), findsNothing);
    });
  });

  group('snippets', () {
    test('Claude Desktop gets JSON with the path escaped', () {
      final snippet = connectSnippet(McpClient.claudeDesktop,
          adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(snippet.text, contains(r'"command": "C:\\Program Files\\marmelade\\marmelade_mcp.exe"'));
      expect(snippet.text, isNot(contains('args')));
    });

    test('a debug build points every snippet at the debug instance', () {
      for (final client in McpClient.values) {
        final snippet = connectSnippet(client, adapterPath: adapter, instance: DiscoveryInfo.debug);
        expect(snippet.text, contains('--instance'), reason: client.name);
        expect(snippet.text, contains('debug'), reason: client.name);
      }
    });

    test('Claude Code quotes a path with spaces; Codex keeps backslashes literal', () {
      final code = connectSnippet(McpClient.claudeCode, adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(code.text, 'claude mcp add marmelade --scope user -- "$adapter"');
      final codex = connectSnippet(McpClient.codex, adapterPath: adapter, instance: DiscoveryInfo.release);
      expect(codex.text, "[mcp_servers.marmelade]\ncommand = '$adapter'");
    });
  });

  // Last in the file: see loadPhoneFonts.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);

    testWidgets('its tabs fit', (tester) async {
      usePhoneScreen(tester, const Size(360, 2400));
      await pump(tester,
          state: const ControlState(loaded: true, enabled: true), width: 360, adapterStatus: McpAdapterStatus.outdated);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
