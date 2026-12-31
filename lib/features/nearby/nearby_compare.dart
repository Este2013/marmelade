import 'package:flutter/material.dart';

import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../data/nearby/shared_catalog.dart';
import '../../data/nearby/song_file.dart';
import '../../data/transfer/transfer_bundle.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_client.dart';
import '../../services/nearby/nearby_protocol.dart';
import '../../services/nearby/nearby_service.dart';
import '../../widgets/info_button.dart';
import 'nearby_common.dart';
import 'nearby_dialog.dart';

/// What this device and another one each have that the other lacks, and the
/// buttons to even it out.
class NearbyCompareView extends StatefulWidget {
  const NearbyCompareView({super.key, required this.session, required this.onBack});

  final NearbySession session;
  /// Leaves this device, with what went wrong if something did.
  final void Function([String? note]) onBack;

  @override
  State<NearbyCompareView> createState() => _NearbyCompareViewState();
}

class _NearbyCompareViewState extends State<NearbyCompareView> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _wanted = <int>{};
  final _toSend = <int>{};
  final _toRemove = <int>{};
  var _by = _GroupBy.album;
  late Set<int> _removable;

  /// While something is under way. [_progress] stays null while there is nothing
  /// to count.
  var _isBusy = false;
  NearbyProgress? _progress;
  var _lastShown = DateTime(0);

  /// How the last thing went.
  String? _outcome;

  NearbySession get _session => widget.session;

  /// What two people know about the same songs is not mixed without asking.
  bool get _canShare => _session.device.isMine;

  /// Making room is for a phone, and only somebody's own other device is a
  /// place to leave their songs.
  bool get _canRemove => _canShare && isTouch;

  late List<TransferTrack> _shared;

  void _look() {
    _removable = _canRemove ? _session.removable : const {};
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

  void _onProgress(NearbyProgress progress) {
    // Far more often than a screen can show.
    final now = DateTime.now();
    if (!mounted || now.difference(_lastShown) < const Duration(milliseconds: 100)) return;
    _lastShown = now;
    setState(() => _progress = progress);
  }

  Future<void> _run(Future<String> Function() step) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _progress = null;
      _outcome = null;
    });
    String outcome;
    try {
      outcome = await step();
    } catch (error, stack) {
      final stopped = error is NearbyException && error.problem == NearbyProblem.cancelled;
      if (!stopped) AppLog.instance.warn('a nearby transfer broke off', tag: 'nearby', error: error, stack: stack);
      outcome = isDiskFull(error)
          ? describeProblem(const NearbyException(NearbyProblem.full))
          : describeProblem(error);
    }
    if (!mounted) return;
    try {
      await _session.compare();
      final there = {for (final t in _session.comparison.onlyThere) t.id};
      final here = {for (final t in _session.comparison.onlyHere) t.id};
      _wanted.removeWhere((id) => !there.contains(id));
      _toSend.removeWhere((id) => !here.contains(id));
      _look();
      _toRemove.removeWhere((id) => !_removable.contains(id));
    } catch (error, stack) {
      AppLog.instance.warn('the libraries could not be compared again', tag: 'nearby', error: error, stack: stack);
      if (mounted) widget.onBack(outcome);
      return;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _outcome = outcome;
    });
  }

  void _get() => _run(() async => describeResult(await _session.get({..._wanted}, onProgress: _onProgress)));

  void _send() => _run(() async => describeResult(await _session.send({..._toSend}, onProgress: _onProgress)));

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
    await _run(() async {
      final gone = await _session.remove(songs);
      return [
        tr('{0} taken off, {1} freed.', [countOf(gone.songs, 'song'), sizeText(gone.bytes)]),
        if (gone.kept > 0) tr('{0} stayed.', [countOf(gone.kept, 'song')]),
      ].join(' ');
    });
  }

  void _take(Map<SharedEntry, Set<SharedField>> picked) =>
      _run(() async => describeUpdate(await _session.take(picked)));

  void _group(_GroupBy by) => setState(() => _by = by);

  void _share() => _run(() async => describeUpdate(await _session.share()));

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
                tooltip: tr('Back'),
                onPressed: _isBusy ? null : () => widget.onBack(),
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(name, style: Theme.of(context).textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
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
        if (_outcome case final outcome?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: NearbyNote(outcome, onDismiss: () => setState(() => _outcome = null)),
          ),
        Expanded(
          // What is open and picked stays when the lines around it come and go.
          key: const ValueKey('lists'),
          child: AbsorbPointer(
            absorbing: _isBusy,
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
                  onAction: _get,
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
                  onAction: _send,
                ),
                if (_canShare)
                  if (_shared.isEmpty)
                    _Shared(onShare: _session.shared.isEmpty ? null : _share)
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
                                onPressed: _share,
                                icon: const Icon(Icons.sync),
                                label: Text(tr('Update the details on both')),
                              ),
                            ),
                            InfoButton(title: tr('Update the details on both'), text: _aboutSharing),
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
                      onAction: _remove,
                    )
                else
                  NearbyCommonView(key: const ValueKey('common'), session: _session, onTake: _take),
              ],
            ),
          ),
        ),
        if (_isBusy) _ProgressBar(progress: _progress, onStop: _progress == null ? null : _session.cancel),
      ],
    );
  }
}

String get _aboutSharing => tr(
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
                  _aboutSharing,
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

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.progress, required this.onStop});

  final NearbyProgress? progress;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            value: progress == null || progress.ofBytes == 0 ? null : (progress.bytes / progress.ofBytes).clamp(0, 1).toDouble(),
          ),
          ListTile(
            title: Text(
              progress?.title ?? tr('Working…'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: progress == null
                ? null
                : Text([
                    tr('{0} of {1} songs', [progress.songs, progress.ofSongs]),
                    tr('{0} of {1}', [sizeText(progress.bytes), sizeText(progress.ofBytes)]),
                  ].join(' · ')),
            trailing: onStop == null ? null : TextButton(onPressed: onStop, child: Text(tr('Stop'))),
          ),
        ],
      ),
    );
  }
}

/// "12 MB", in the units of the language.
String sizeText(int bytes) => bytes >= 1024 * 1024 * 1024
    ? tr('{0} GB', [(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)])
    : tr('{0} MB', [(bytes / (1024 * 1024)).ceil()]);

/// What the songs are listed under.
enum _GroupBy { album, artist, franchise }

/// The songs of an album in the list, or of an artist or a franchise.
class _Group {
  _Group(this.title, this.artist, this.songs);

  final String title;
  final String artist;
  final List<TransferTrack> songs;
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

  final _GroupBy by;
  final void Function(_GroupBy) onGroup;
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
  final VoidCallback onAction;

  @override
  State<_SongPicker> createState() => _SongPickerState();
}

class _SongPickerState extends State<_SongPicker> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _search = TextEditingController();
  final _open = <String>{};
  late List<_Group> _groups;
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
    final bundle = widget.library.bundle;
    final artists = {for (final a in bundle.artists) a.id: a.name};
    final albums = {for (final a in bundle.albums) a.id: a};
    _artistOf = {
      for (final song in widget.songs)
        song.id: [
          for (final credit in song.credits)
            if (credit.role == 'mainArtist') ?artists[credit.artistId],
        ].join(', '),
    };
    final franchises = {for (final c in bundle.copyrights) c.id: c.name};
    final ofArtist = {for (final a in bundle.artists) a.id: ?a.copyrightId};
    final byAlbum = <String, _Group>{};
    for (final song in widget.songs) {
      final album = albums[song.albumId];
      if (widget.by != _GroupBy.album) {
        final title = widget.by == _GroupBy.artist
            ? (song.credits.where((c) => c.role == 'mainArtist').map((c) => artists[c.artistId]).nonNulls.firstOrNull ??
                tr('Unknown artist'))
            // The song's own, or else its album's, or that of a character on it.
            : (franchises[song.copyrightId ??
                    album?.copyrightId ??
                    [...song.subjects, for (final c in song.credits) c.artistId]
                        .map((id) => ofArtist[id])
                        .nonNulls
                        .firstOrNull] ??
                tr('No franchise'));
        byAlbum.putIfAbsent(title, () => _Group(title, '', [])).songs.add(song);
        continue;
      }
      final artist = album == null ? _artistOf[song.id]! : (artists[album.albumArtistId] ?? _artistOf[song.id]!);
      byAlbum
          .putIfAbsent(
            album == null ? 'artist $artist' : 'album ${album.id}',
            () => _Group(album?.title ?? tr('No album'), artist, []),
          )
          .songs
          .add(song);
    }
    int number(TransferTrack song) => (song.discNo ?? 0) * 1000 + (song.trackNo ?? 999);
    _groups = byAlbum.values.toList()
      ..sort((a, b) {
        final byArtist = normalizeKey(a.artist).compareTo(normalizeKey(b.artist));
        return byArtist != 0 ? byArtist : normalizeKey(a.title).compareTo(normalizeKey(b.title));
      });
    for (final group in _groups) {
      group.songs.sort((a, b) {
        final byNumber = number(a).compareTo(number(b));
        return byNumber != 0 ? byNumber : a.nameKey.compareTo(b.nameKey);
      });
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
          _Group(group.title, group.artist, songs),
    ];
    final shown = [for (final group in groups) ...group.songs];
    final rows = <(_Group, TransferTrack?)>[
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
              PopupMenuButton<_GroupBy>(
                tooltip: tr('Group by'),
                icon: const Icon(Icons.segment),
                initialValue: widget.by,
                onSelected: widget.onGroup,
                itemBuilder: (context) => [
                  for (final (by, label) in [
                    (_GroupBy.album, tr('Albums')),
                    (_GroupBy.artist, tr('Artists')),
                    (_GroupBy.franchise, tr('Franchises')),
                  ])
                    CheckedPopupMenuItem(value: by, checked: by == widget.by, child: Text(label)),
                ],
              ),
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
                  subtitle: _artistOf[song.id] == (widget.by == _GroupBy.artist ? group.title : group.artist)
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
