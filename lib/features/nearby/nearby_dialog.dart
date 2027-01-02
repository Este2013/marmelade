import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/screen_size.dart' show isCompact;
import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../data/db/database.dart';
import '../../data/nearby/incoming_songs.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_device.dart';
import '../../services/nearby/nearby_discovery.dart';
import '../../services/nearby/nearby_links.dart';
import '../../services/nearby/nearby_protocol.dart';
import '../../services/nearby/nearby_server.dart';
import '../../services/nearby/nearby_service.dart';
import '../../widgets/info_button.dart';
import '../library/add_music_folder.dart';
import 'nearby_compare.dart';
import 'nearby_running.dart' show ReconnectingChip;
import 'nearby_side_by_side.dart';
import 'nearby_without_wifi.dart';
import 'nearby_work.dart';

/// Finds the other devices around, and moves songs between them and this one.
Future<void> showNearbyDialog(BuildContext context) => showDialog<void>(
      context: context,
      // What goes on does not need it. The banner in the app leads back here.
      builder: (context) => isCompact(context)
          ? const Dialog.fullscreen(child: NearbyView())
          : const Dialog(
              clipBehavior: Clip.antiAlias,
              insetPadding: EdgeInsets.all(24),
              child: NearbyView(),
            ),
    );

/// What went wrong, for somebody who can do something about it.
String describeProblem(Object error) => switch (error is NearbyException ? error.problem : NearbyProblem.other) {
      NearbyProblem.unreachable => tr('It does not answer. Is Nearby devices open there, on the same Wi-Fi?'),
      NearbyProblem.notTheSame => tr('This is not the device you paired. If it was set up again, forget it and pair again.'),
      NearbyProblem.notPaired => tr('It no longer knows this device. Pair them again.'),
      NearbyProblem.declined => tr('The devices were not paired.'),
      NearbyProblem.busy => tr('It is busy with another device. Try again in a moment.'),
      NearbyProblem.noFolder => tr('There is no folder to put the songs in. Choose one on the device that receives them.'),
      NearbyProblem.otherVersion => tr('The two devices have different versions of Marmelade. Update both.'),
      NearbyProblem.full => tr('There is no room left on the device that receives.'),
      NearbyProblem.cancelled => tr('The transfer was stopped. What had arrived is kept.'),
      NearbyProblem.stopped => tr('The connection was ended on the other device.'),
      NearbyProblem.other => tr('That did not work.'),
    };

/// What ended, and by whom.
String describeNotice(NearbyNotice notice) => switch (notice.ending) {
      NearbyEnding.transfer => tr('{0} stopped the transfer.', [notice.device]),
      NearbyEnding.connection => tr('{0} ended the connection.', [notice.device]),
      NearbyEnding.lost => tr('{0} went away and did not come back.', [notice.device]),
      NearbyEnding.problem => '${notice.device}: ${describeProblem(NearbyException(notice.problem ?? NearbyProblem.other))}',
    };

/// How songs that came from another device went.
String describeArrival(NearbyArrival arrival) => switch (arrival.result) {
      null => tr('That did not work.'),
      final result when result.isCut => tr('{0} added before it ended.', [countOf(result.songs, 'song')]),
      final result => arrival.songs.expected == 0 ? describeUpdate(result) : describeResult(result),
    };

String describeResult(IncomingResult result) => [
      tr('{0} added.', [countOf(result.songs, 'song')]),
      if (result.failed > 0) tr('{0} could not be added.', [countOf(result.failed, 'song')]),
    ].join(' ');

/// What the songs that were on both devices learned.
String describeUpdate(IncomingResult result) {
  final what = [
    if (result.updated > 0) countOf(result.updated, 'song'),
    if (result.albums > 0) countOf(result.albums, 'album'),
    if (result.artists > 0) countOf(result.artists, 'artist'),
  ];
  return what.isEmpty ? tr('Both devices already know the same.') : tr('Details updated on {0}.', [what.join(', ')]);
}

class NearbyView extends ConsumerStatefulWidget {
  const NearbyView({super.key});

  @override
  ConsumerState<NearbyView> createState() => _NearbyViewState();
}

class _NearbyViewState extends ConsumerState<NearbyView> {
  /// Kept, since a page on its way out can no longer ask for it.
  late final NearbyService _service;

  /// The code this device asked to compare.
  ({DeviceIntro them, String code, Completer<({bool isMine})?> answer})? _asking;

  /// The device that is being connected to, by id.
  String? _busyWith;
  /// Whether there was room to show both libraries next to each other when the
  /// page opened. It stays that way, for a list not to jump.
  bool? _isWide;
  var _failed = false;

  /// What went wrong last. On the page, since a snack bar would be under it.
  String? _note;

  @override
  void initState() {
    super.initState();
    _service = ref.read(nearbyProvider.notifier);
    Future.microtask(() async {
      try {
        await _service.open();
      } catch (error, stack) {
        AppLog.instance.error('could not listen for nearby devices', tag: 'nearby', error: error, stack: stack);
        if (mounted) setState(() => _failed = true);
      }
    });
  }

  @override
  void dispose() {
    if (_asking case final asking? when !asking.answer.isCompleted) asking.answer.complete(null);
    unawaited(Future.microtask(_service.close));
    _scroll.dispose();
    super.dispose();
  }

  final _scroll = ScrollController();

  /// Notes and codes are at the top, and what led to them can be further down.
  void _toTop() {
    if (_scroll.hasClients) {
      unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
    }
  }

  void _say(String? text) {
    setState(() => _note = text);
    if (text != null) _toTop();
  }

  Future<void> _run(String id, Future<void> Function() step) async {
    if (_busyWith != null) return;
    setState(() {
      _busyWith = id;
      _note = null;
    });
    try {
      await step();
    } catch (error, stack) {
      AppLog.instance.warn('a nearby device could not be used', tag: 'nearby', error: error, stack: stack);
      if (mounted) _say(error is OwnWifiException ? describeWifiProblem(error) : describeProblem(error));
    }
    if (mounted) setState(() => _busyWith = null);
  }

  Future<void> _connect(PairedDevice device) => _run(device.id, () => _openSession(device));

  Future<void> _openSession(PairedDevice device, {FoundDevice? through}) async {
    final session = await _service.connect(device, through: through);
    // Closed meanwhile, and there is nothing yet to go on with.
    if (!mounted) return session.close();
    _isWide = null;
    ref.read(nearbyWorkProvider.notifier).start(session);
  }

  Future<void> _pair(FoundDevice device) => _run(device.intro.id, () => _pairWith(device)).whenComplete(() {
        if (mounted) setState(() => _asking = null);
      });

  Future<void> _pairWith(FoundDevice device) async {
    final paired = await _service.pair(device, (them, code) {
      final answer = Completer<({bool isMine})?>();
      if (!mounted) return Future.value();
      setState(() => _asking = (them: them, code: code, answer: answer));
      _toTop();
      return answer.future;
    });
    if (!mounted) return;
    setState(() => _asking = null);
    await _openSession(paired, through: device.isSlow ? device : null);
  }

  Future<void> _overBluetooth(BluetoothPeer peer) => _run(peer.address, () async {
        final FoundDevice found;
        try {
          found = await _service.callOverBluetooth(peer);
        } on NearbyException catch (error) {
          if (error.problem != NearbyProblem.unreachable) rethrow;
          if (mounted) _say(tr('{0} does not answer over Bluetooth. Open Nearby devices there, and tap Use Bluetooth.', [peer.name]));
          return;
        }
        if (!mounted) return;
        final paired = ref.read(nearbyProvider).paired.where((d) => d.id == found.intro.id).firstOrNull;
        await (paired == null ? _pairWith(found) : _openSession(paired, through: found));
      }).whenComplete(() {
        if (mounted) setState(() => _asking = null);
      });

  Future<void> _byAddress() async {
    final typed = await showDialog<String>(context: context, builder: (context) => const _AddressDialog());
    if (typed == null || !mounted) return;
    FoundDevice? found;
    await _run('address', () async => found = await _service.lookAt(typed));
    if (found case final found? when mounted) {
      final paired = ref.read(nearbyProvider).paired.where((d) => d.id == found.intro.id).firstOrNull;
      await (paired == null ? _pair(found) : _connect(paired.at('${found.host}:${found.port}')));
    }
  }

  Future<void> _chooseFolder() async {
    if (isTouch) {
      if (!await ensureMusicAccess() || !mounted) return;
      await _run('folder', _service.makeFolder);
    } else {
      await pickAndAddMusicFolder(context, ref);
      await _service.refreshFolder();
    }
  }

  Future<void> _forget(PairedDevice device) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Forget {0}?', [device.name])),
        content: Text(tr('You can pair it again later. No song is removed.')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Forget'))),
        ],
      ),
    );
    if (yes == true) await _service.forget(device);
  }

  @override
  Widget build(BuildContext context) {
    final work = ref.watch(nearbyWorkProvider);
    final isWide = work != null && (_isWide ??= isDesktop && MediaQuery.sizeOf(context).width >= 1000);
    void close() => Navigator.of(context).pop();
    final end = ref.read(nearbyWorkProvider.notifier).end;
    final page = work != null
          ? isWide
              ? NearbySideBySideView(key: ObjectKey(work), work: work, onBack: end, onClose: close)
              : NearbyCompareView(key: ObjectKey(work), work: work, onBack: end, onClose: close)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: InfoTitle(
                          tr('Nearby devices'),
                          style: Theme.of(context).textTheme.titleLarge,
                          text: tr('Open this page on both devices, on the same Wi-Fi. Pairing is done once. Songs travel encrypted, straight from one device to the other.'),
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Close'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: _list(ref.watch(nearbyProvider))),
              ],
            );
    if (isCompact(context)) return page;
    return SizedBox(width: isWide ? 1360 : 680, height: isWide ? 1000 : 720, child: page);
  }

  Widget _list(NearbyState state) {
    final colors = Theme.of(context).colorScheme;
    if (_failed) return Center(child: Text(tr('That did not work.')));

    final strangers = [
      for (final found in state.found)
        if (!state.paired.any((d) => d.id == found.intro.id)) found,
    ];
    final paired = [...state.paired]..sort((a, b) {
        final near = (_service.foundAs(b) != null ? 1 : 0) - (_service.foundAs(a) != null ? 1 : 0);
        return near != 0 ? near : a.name.compareTo(b.name);
      });

    ref.listen(nearbyProvider.select((s) => s.request), (_, request) {
      if (request != null) _toTop();
    });
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        if (_note case final note?) NearbyNote(note, onDismiss: () => _say(null)),
        if (state.notice case final notice?) NearbyNote(describeNotice(notice), onDismiss: _service.dismissNotice),
        if (_asking case final asking?)
          PairingCard(
            key: ValueKey(asking.code),
            name: asking.them.name,
            code: Future.value(asking.code),
            onAnswer: (answer) {
              if (!asking.answer.isCompleted) asking.answer.complete(answer);
            },
          ),
        if (state.request case final PairingRequest request?)
          PairingCard(
            key: ObjectKey(request),
            name: request.device.name,
            code: request.code,
            onAnswer: (answer) => answer == null ? request.decline() : request.accept(isMine: answer.isMine),
          ),
        if (state.visitor case final visitor?) _VisitorCard(visitor, onStop: () => unawaited(_service.stopVisit())),
        if (state.arrival case final arrival?) _ArrivalCard(arrival, onDismiss: _service.dismissArrival),
        for (final device in paired)
          ListTile(
            leading: Icon(_iconOf(device.platform)),
            title: Text(device.name),
            subtitle: Text(
              [
                if (!device.isMine) tr('Someone else\'s'),
                _service.foundAs(device) != null ? tr('Nearby') : tr('Not found yet'),
              ].join(' · '),
            ),
            enabled: _busyWith == null || _busyWith == device.id,
            onTap: () => _connect(device),
            trailing: _busyWith == device.id
                ? const _Spinner()
                : IconButton(
                    tooltip: tr('Forget this device'),
                    onPressed: () => _forget(device),
                    icon: const Icon(Icons.link_off),
                  ),
          ),
        for (final device in strangers)
          ListTile(
            leading: Icon(_iconOf(device.intro.platform)),
            title: Text(device.intro.name),
            subtitle: Text(tr('New here')),
            enabled: _busyWith == null || _busyWith == device.intro.id,
            onTap: () => _pair(device),
            trailing: _busyWith == device.intro.id
                ? const _Spinner()
                : TextButton(onPressed: _busyWith == null ? () => _pair(device) : null, child: Text(tr('Pair'))),
          ),
        if (state.found.isEmpty)
          ListTile(
            leading: const _Spinner(),
            title: Text(tr('Looking around…')),
            subtitle: Text(tr('Open Nearby devices on the other one too, on the same Wi-Fi.')),
          ),
        const Divider(height: 24),
        ListTile(
          leading: Icon(isDesktop ? Icons.computer_outlined : Icons.smartphone_outlined),
          title: Text(state.name.isEmpty ? tr('This device') : tr('This device is {0}', [state.name])),
          subtitle: state.addresses.isEmpty
              ? Text(state.isReady ? tr('Not on a network.') : tr('Getting ready…'))
              : Text(state.addresses.join(', ')),
        ),
        _FolderTile(state: state, busy: _busyWith == 'folder', onAdd: _chooseFolder, onPick: _service.useFolder),
        if (state.folder != null)
          SwitchListTile(
            secondary: const Icon(Icons.drive_file_move_outlined),
            title: Text(tr('In a subfolder for each device')),
            subtitle: Text(tr('Named transfer_from_ and the name of the device.')),
            value: state.subfolders,
            onChanged: _service.useSubfolders,
          ),
        ListTile(
          leading: const Icon(Icons.dialpad),
          title: Text(tr('Enter an address')),
          subtitle: Text(tr('For when the other device does not show up here.')),
          trailing: _busyWith == 'address' ? const _Spinner() : null,
          onTap: _busyWith == null ? _byAddress : null,
        ),
        NearbyWithoutWifi(
          state: state,
          canMakeWifi: _service.canMakeWifi,
          hasBluetooth: _service.hasBluetooth,
          busyWith: _busyWith,
          onWifi: () => _run('wifi', _service.startWifi),
          onStopWifi: () => unawaited(_service.stopWifi()),
          onBluetooth: () => _run('bluetooth', _service.lookOverBluetooth),
          onSettings: () => unawaited(_service.openBluetoothSettings()),
          onPeer: _overBluetooth,
        ),
        if (isDesktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              tr('If a phone cannot reach this computer, a firewall may be in the way. Start from here instead.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
      ],
    );
  }

  static IconData _iconOf(String platform) =>
      platform == 'android' || platform == 'ios' ? Icons.smartphone_outlined : Icons.computer_outlined;
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 24, height: 24, child: Padding(padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2)));
}

/// The digits both devices show, and what this person says about them.
class PairingCard extends StatefulWidget {
  const PairingCard({super.key, required this.name, required this.code, required this.onAnswer});

  final String name;
  final Future<String?> code;
  final void Function(({bool isMine})?) onAnswer;

  @override
  State<PairingCard> createState() => _PairingCardState();
}

class _PairingCardState extends State<PairingCard> {
  var _isMine = true;
  var _said = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.filled(
      color: theme.colorScheme.surfaceContainerLowest,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(tr('Pair with {0}', [widget.name]), style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            FutureBuilder(
              future: widget.code,
              builder: (context, code) => SelectionContainer.disabled(
                child: Text(
                  switch (code.data) {
                    final digits? => '${digits.substring(0, 3)} ${digits.substring(3)}',
                    null => '··· ···',
                  },
                  style: theme.textTheme.displaySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _said ? tr('Now confirm on {0} too.', [widget.name]) : tr('Is the same number on both screens?'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (_said)
              TextButton(onPressed: () => widget.onAnswer(null), child: Text(tr('Cancel')))
            else ...[
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(tr('My device'))),
                  ButtonSegment(value: false, label: Text(tr('Someone else\'s'))),
                ],
                selected: {_isMine},
                onSelectionChanged: (value) => setState(() => _isMine = value.single),
              ),
              const SizedBox(height: 8),
              Text(
                _isMine
                    ? tr('Hearts, ratings, playlists and play counts go along.')
                    : tr('Your hearts, ratings, playlists and play counts stay with you.'),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(onPressed: () => widget.onAnswer(null), child: Text(tr('No, cancel'))),
                  FilledButton(
                    onPressed: () {
                      setState(() => _said = true);
                      widget.onAnswer((isMine: _isMine));
                    },
                    child: Text(tr('Yes, pair')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A line about what just happened, until it is closed.
class NearbyNote extends StatelessWidget {
  const NearbyNote(this.text, {super.key, required this.onDismiss});

  final String text;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Card.filled(
        color: Theme.of(context).colorScheme.secondaryContainer,
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          title: Text(text, style: Theme.of(context).textTheme.bodyMedium),
          trailing: IconButton(tooltip: tr('Close'), onPressed: onDismiss, icon: const Icon(Icons.close)),
        ),
      );
}

/// A device that connected to this one, and is used from there.
class _VisitorCard extends StatelessWidget {
  const _VisitorCard(this.visitor, {required this.onStop});

  final NearbyVisitor visitor;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final status = visitor.status;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: const Icon(Icons.sync),
        title: Text(tr('Connected to {0}', [visitor.device.name])),
        subtitle: visitor.isLost
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: ReconnectingChip(device: visitor.device.name),
                ),
              )
            : Text(
                !status.isBusy
                    ? tr('Pick the songs there.')
                    : status.ofSongs > 0
                        ? tr('{0} of {1} songs', [status.songs, status.ofSongs])
                        : tr('Working…'),
              ),
        trailing: TextButton(onPressed: onStop, child: Text(status.isBusy ? tr('Stop') : tr('Disconnect'))),
      ),
    );
  }
}

class _ArrivalCard extends StatelessWidget {
  const _ArrivalCard(this.arrival, {required this.onDismiss});

  final NearbyArrival arrival;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final songs = arrival.songs;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          ListTile(
            leading: Icon(arrival.ended ? Icons.check_circle_outline : Icons.download_outlined),
            title: Text(tr('From {0}', [arrival.device.name])),
            subtitle: Text(
              !arrival.ended
                  ? tr('{0} of {1} songs', [songs.arrived, songs.expected])
                  : describeArrival(arrival),
            ),
            trailing: arrival.ended
                ? IconButton(tooltip: tr('Close'), onPressed: onDismiss, icon: const Icon(Icons.close))
                : null,
          ),
          if (!arrival.ended)
            LinearProgressIndicator(value: songs.expected == 0 ? null : songs.arrived / songs.expected),
        ],
      ),
    );
  }
}

/// Where songs from another device are put.
class _FolderTile extends ConsumerWidget {
  const _FolderTile({required this.state, required this.busy, required this.onAdd, required this.onPick});

  final NearbyState state;
  final bool busy;
  final VoidCallback onAdd;
  final void Function(LibraryFolder) onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(libraryFoldersProvider).value ?? const <LibraryFolder>[];
    final folder = state.folder;
    if (folder == null) {
      return ListTile(
        leading: const Icon(Icons.create_new_folder_outlined),
        title: Text(tr('Nowhere to put received songs')),
        subtitle: Text(isTouch ? tr('Make a Marmelade folder in this phone\'s Music folder.') : tr('Add a music folder first.')),
        trailing: busy ? const _Spinner() : null,
        enabled: state.isReady && !busy,
        onTap: onAdd,
      );
    }
    return ListTile(
      leading: const Icon(Icons.folder_outlined),
      title: Text(tr('Received songs go to')),
      subtitle: Text(folder.path),
      trailing: folders.length < 2
          ? null
          : PopupMenuButton<LibraryFolder>(
              tooltip: tr('Change folder'),
              icon: const Icon(Icons.edit_outlined),
              onSelected: onPick,
              itemBuilder: (context) => [
                for (final one in folders) PopupMenuItem(value: one, child: Text(one.path)),
              ],
            ),
    );
  }
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() {
    if (_controller.text.trim().isNotEmpty) Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('Enter an address')),
        content: TextField(
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: '192.168.1.20',
            helperText: tr('It is on the other device, on this same page.'),
            helperMaxLines: 2,
          ),
          onSubmitted: (_) => _done(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
          FilledButton(onPressed: _done, child: Text(tr('Connect'))),
        ],
      );
}
