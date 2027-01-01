import 'package:flutter/material.dart';

import '../../core/os/platform_support.dart';
import '../../data/nearby/shared_catalog.dart';
import '../../data/nearby/song_file.dart';
import '../../data/transfer/transfer_bundle.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_service.dart';
import '../../widgets/info_button.dart';
import 'nearby_common.dart';
import 'nearby_dialog.dart';
import 'nearby_running.dart';
import 'nearby_work.dart';
import 'song_groups.dart';

/// What this device and another one each have that the other lacks, and the
/// buttons to even it out.
class NearbyCompareView extends StatefulWidget {
  const NearbyCompareView({super.key, required this.work, required this.onBack, required this.onClose});

  final NearbyWork work;

  /// Ends the connection.
  final VoidCallback onBack;

  /// Closes the page, and lets everything go on.
  final VoidCallback onClose;

  @override
  State<NearbyCompareView> createState() => _NearbyCompareViewState();
}

class _NearbyCompareViewState extends State<NearbyCompareView>
    with SingleTickerProviderStateMixin, NearbyRunner {
  late final TabController _tabs;
  Set<int> get _wanted => work.wanted;
  Set<int> get _toSend => work.toSend;
  Set<int> get _toRemove => work.toRemove;
  var _by = GroupBy.album;
  late Set<int> _removable;

  @override
  NearbyWork get work => widget.work;

  NearbySession get _session => work.session;

  /// What two people know about the same songs is not mixed without asking.
  bool get _canShare => _session.device.isMine;

  /// Making room is for a phone, and only somebody's own other device is a
  /// place to leave their songs.
  bool get _canRemove => _canShare && isTouch;

  late List<TransferTrack> _shared;

  void _look() {
    _removable = _canRemove ? _session.removable : const {};
    _toRemove.removeWhere((id) => !_removable.contains(id));
    _shared = [
      for (final t in _session.here.bundle.tracks)
        if (_removable.contains(t.id)) t,
    ];
  }

  @override
  void initState() {
    super.initState();
    _look();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  void compared() {
    _look();
  }

  void _get() => work.run(() async => describeResult(await _session.get({..._wanted}, onProgress: work.onProgress)), goesOn: true);

  void _send() => work.run(() async => describeResult(await _session.send({..._toSend}, onProgress: work.onProgress)), goesOn: true);

  Future<void> _remove() async {
    final songs = {..._toRemove};
    final name = _session.device.name;
    final bytes = songs.fold(0, (sum, id) => sum + (_session.here.files[id]?.sizeBytes ?? 0));
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Take {0} off this device?', [countOf(songs.length, 'song')])),
        content: Text(tr('This frees {0}. The songs stay on {1}, and in your library here with everything about them, marked "Not on this device".', [sizeText(bytes), name])),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Take off'))),
        ],
      ),
    );
    if (yes != true) return;
    await work.run(() async {
      final gone = await _session.remove(songs);
      return [
        tr('{0} taken off, {1} freed.', [countOf(gone.songs, 'song'), sizeText(gone.bytes)]),
        if (gone.kept > 0) tr('{0} stayed.', [countOf(gone.kept, 'song')]),
      ].join(' ');
    });
  }

  void _take(Map<SharedEntry, Set<SharedField>> picked) =>
      work.run(() async => describeUpdate(await _session.take(picked)));

  void _group(GroupBy by) => setState(() => _by = by);

  void _share() => work.run(() async => describeUpdate(await _session.share()));

  @override
  Widget build(BuildContext context) {
    final comparison = _session.comparison;
    final name = _session.device.name;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: tr('End the connection'),
                onPressed: isBusy && !isLost ? null : widget.onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(name, style: Theme.of(context).textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (isLost) ...[ReconnectingChip(device: name), const SizedBox(width: 8)],
              IconButton(
                tooltip: tr('Close. Everything goes on.'),
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        if (_session.isSlow)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              tr('Over Bluetooth. Most of a minute for each song.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: tr('Only there ({0})', [comparison.onlyThere.length])),
            Tab(text: tr('Only here ({0})', [comparison.onlyHere.length])),
            Tab(
              text: _canShare
                  ? tr('On both ({0})', [_session.shared.length])
                  : tr('In common ({0})', [_session.inCommon.length]),
            ),
          ],
        ),
        if (outcome case final outcome?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: NearbyNote(outcome, onDismiss: work.dismissOutcome),
          ),
        Expanded(
          // What is open and picked stays when the lines around it come and go.
          key: const ValueKey('lists'),
          child: AbsorbPointer(
            absorbing: isBusy,
            child: TabBarView(
              controller: _tabs,
              children: [
                _SongPicker(
                  key: const ValueKey('there'),
                  by: _by,
                  onGroup: _group,
                  library: _session.there,
                  songs: comparison.onlyThere,
                  picked: _wanted,
                  empty: tr('This device has everything {0} has.', [name]),
                  action: tr('Copy here'),
                  icon: Icons.download_outlined,
                  onChange: () => setState(() {}),
                  onAction: isLost ? null : _get,
                ),
                _SongPicker(
                  key: const ValueKey('here'),
                  by: _by,
                  onGroup: _group,
                  library: _session.here,
                  songs: comparison.onlyHere,
                  picked: _toSend,
                  empty: tr('{0} has everything this device has.', [name]),
                  action: tr('Send'),
                  icon: Icons.upload_outlined,
                  onChange: () => setState(() {}),
                  onAction: isLost ? null : _send,
                ),
                if (_canShare)
                  if (_shared.isEmpty)
                    _Shared(onShare: _session.shared.isEmpty || isLost ? null : _share)
                  else
                    _SongPicker(
                      key: const ValueKey('both'),
                      by: _by,
                      onGroup: _group,
                      header: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: isLost ? null : _share,
                                icon: const Icon(Icons.sync),
                                label: Text(tr('Update the details on both')),
                              ),
                            ),
                            InfoButton(title: tr('Update the details on both'), text: aboutSharing),
                          ],
                        ),
                      ),
                      library: _session.here,
                      songs: _shared,
                      picked: _toRemove,
                      empty: '',
                      hint: tr('Pick songs to make room.'),
                      action: tr('Take off'),
                      icon: Icons.phonelink_erase,
                      onChange: () => setState(() {}),
                      onAction: isLost ? null : _remove,
                    )
                else
                  NearbyCommonView(key: const ValueKey('common'), session: _session, onTake: _take),
              ],
            ),
          ),
        ),
        if (isBusy) NearbyProgressBar(progress: progress, onStop: progress == null ? null : _session.stopTransfer),
      ],
    );
  }
}

String get aboutSharing => tr(
    'Each device learns the tags, artists, pictures, hearts, lyrics and playlists it lacks. Where they differ, each keeps its own. Nothing is removed.');

class _Shared extends StatelessWidget {
  const _Shared({required this.onShare});

  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              children: [
                const Icon(Icons.sync, size: 40),
                const SizedBox(height: 16),
                Text(
                  aboutSharing,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onShare,
                  icon: const Icon(Icons.sync),
                  label: Text(tr('Update the details on both')),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Songs to tick, album by album.
class _SongPicker extends StatefulWidget {
  const _SongPicker({
    super.key,
    required this.by,
    required this.onGroup,
    this.header,
    this.hint,
    required this.library,
    required this.songs,
    required this.picked,
    required this.empty,
    required this.action,
    required this.icon,
    required this.onChange,
    required this.onAction,
  });

  final GroupBy by;
  final void Function(GroupBy) onGroup;
  final Widget? header;

  /// Said while nothing is picked.
  final String? hint;
  final LibrarySnapshot library;
  final List<TransferTrack> songs;
  final Set<int> picked;
  final String empty;
  final String action;
  final IconData icon;
  final VoidCallback onChange;
  final VoidCallback? onAction;

  @override
  State<_SongPicker> createState() => _SongPickerState();
}

class _SongPickerState extends State<_SongPicker> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _search = TextEditingController();
  final _open = <String>{};
  late List<SongGroup> _groups;
  late Map<int, String> _artistOf;

  @override
  void initState() {
    super.initState();
    _group();
  }

  @override
  void didUpdateWidget(_SongPicker old) {
    super.didUpdateWidget(old);
    if (!identical(old.songs, widget.songs) || old.by != widget.by) _group();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _group() {
    final labels = SongLabels(widget.library.bundle);
    _artistOf = {for (final song in widget.songs) song.id: labels.artistOf(song)};
    final places = <String, SongGroup>{};
    for (final song in widget.songs) {
      final place = labels.placeOf(song, widget.by);
      places.putIfAbsent(place.key, () => SongGroup(place.title, place.artist, [])).songs.add(song);
    }
    _groups = places.values.toList()..sort((a, b) => comparePlaces((a.title, a.artist), (b.title, b.artist)));
    for (final MapEntry(:key, value: group) in places.entries) {
      group.songs.sort(key == SongLabels.noAlbum ? byArtist((song) => _artistOf[song.id]) : compareSongs);
    }
  }

  int _bytes(Iterable<int> ids) =>
      ids.fold(0, (sum, id) => sum + (widget.library.files[id]?.sizeBytes ?? 0));

  void _tick(Iterable<TransferTrack> songs, bool on) {
    for (final song in songs) {
      on ? widget.picked.add(song.id) : widget.picked.remove(song.id);
    }
    widget.onChange();
  }

  bool? _ticked(Iterable<TransferTrack> songs) {
    final count = songs.where((s) => widget.picked.contains(s.id)).length;
    return count == 0 ? false : (count == songs.length ? true : null);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    if (widget.songs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_outline, size: 40),
              const SizedBox(height: 16),
              Text(widget.empty, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }

    final words = normalizeKey(_search.text);
    bool found(String text) => normalizeKey(text).contains(words);
    final groups = [
      for (final group in _groups)
        if (words.isEmpty || found(group.title) || found(group.artist))
          group
        else if ([
          for (final s in group.songs)
            if (found(s.title) || found(_artistOf[s.id]!)) s,
        ]
            case final songs when songs.isNotEmpty)
          SongGroup(group.title, group.artist, songs),
    ];
    final shown = [for (final group in groups) ...group.songs];
    final rows = <(SongGroup, TransferTrack?)>[
      for (final group in groups) ...[
        (group, null),
        if (_open.contains('${group.artist}|${group.title}'))
          for (final song in group.songs) (group, song),
      ],
    ];
    final picked = widget.picked;

    return Column(
      children: [
        ?widget.header,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.search),
                    hintText: tr('Artist, album or song'),
                  ),
                ),
              ),
              GroupByButton(by: widget.by, onPick: widget.onGroup),
            ],
          ),
        ),
        CheckboxListTile(
          controlAffinity: ListTileControlAffinity.leading,
          tristate: true,
          value: shown.isEmpty ? false : _ticked(shown),
          onChanged: shown.isEmpty ? null : (_) => _tick(shown, _ticked(shown) != true),
          title: Text(tr('All {0}', [countOf(shown.length, 'song')])),
          secondary: Text(sizeText(_bytes(shown.map((s) => s.id))), style: theme.textTheme.bodySmall),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final (group, song) = rows[index];
              if (song != null) {
                return CheckboxListTile(
                  key: ValueKey(song.id),
                  contentPadding: const EdgeInsets.only(left: 40, right: 16),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: picked.contains(song.id),
                  onChanged: (on) => _tick([song], on ?? false),
                  title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: _artistOf[song.id] == (widget.by == GroupBy.artist ? group.title : group.artist)
                      ? null
                      : Text(_artistOf[song.id]!, maxLines: 1, overflow: TextOverflow.ellipsis),
                );
              }
              final key = '${group.artist}|${group.title}';
              final isOpen = _open.contains(key);
              return ListTile(
                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                leading: Checkbox(
                  tristate: true,
                  value: _ticked(group.songs),
                  onChanged: (_) => _tick(group.songs, _ticked(group.songs) != true),
                ),
                title: Text(group.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [if (group.artist.isNotEmpty) group.artist, countOf(group.songs.length, 'song')].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Icon(isOpen ? Icons.expand_less : Icons.expand_more),
                onTap: () => setState(() => isOpen ? _open.remove(key) : _open.add(key)),
              );
            },
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  picked.isEmpty
                      ? (widget.hint ?? tr('Pick what to copy.'))
                      : '${countOf(picked.length, 'song')} · ${sizeText(_bytes(picked))}',
                ),
              ),
              FilledButton.icon(
                onPressed: picked.isEmpty ? null : widget.onAction,
                icon: Icon(widget.icon),
                label: Text(widget.action),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
