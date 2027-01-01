import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/nearby/shared_catalog.dart';
import '../../data/nearby/song_editor.dart';
import '../../data/nearby/song_file.dart';
import '../../data/transfer/transfer_bundle.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';
import '../../services/audio/player_controller.dart';
import '../../widgets/info_button.dart';
import '../../widgets/selection.dart' show ClickIntent, clickIntent;
import 'nearby_common.dart';
import 'nearby_compare.dart' show aboutSharing;
import 'nearby_dialog.dart';
import 'nearby_running.dart';
import 'nearby_work.dart';
import 'nearby_settle.dart';
import 'song_edit_dialog.dart';
import 'song_groups.dart';
import 'song_preview.dart';

/// Both libraries next to each other, where there is room for it: this device on
/// the left, the other one on the right, and between them the arrows that say
/// what goes where. Nothing moves until "Sync".
class NearbySideBySideView extends ConsumerStatefulWidget {
  const NearbySideBySideView({super.key, required this.work, required this.onBack, required this.onClose});

  final NearbyWork work;

  /// Ends the connection.
  final VoidCallback onBack;

  /// Closes the page, and lets everything go on.
  final VoidCallback onClose;

  @override
  ConsumerState<NearbySideBySideView> createState() => _NearbySideBySideViewState();
}

/// A song on one side or on both.
class _Line {
  const _Line({this.here, this.there, this.differs = false});

  final TransferTrack? here;
  final TransferTrack? there;

  /// Whether the two say something different about it.
  final bool differs;

  TransferTrack get any => (here ?? there)!;
  (int?, int?) get ids => (here?.id, there?.id);
}

class _Block {
  _Block(this.key, this.title, this.artist);

  final String key;
  final String title;
  final String artist;

  /// What the other device calls it, where it has some of it.
  ({String title, String artist})? there;
  final lines = <_Line>[];
}

enum _Show { all, onlyHere, onlyThere, both }

class _NearbySideBySideViewState extends ConsumerState<NearbySideBySideView>
    with SingleTickerProviderStateMixin, NearbyRunner {
  late final _tabs = TabController(length: 2, vsync: this)..addListener(() => setState(() {}));
  final _search = TextEditingController();
  final _settleSearch = TextEditingController();
  final _open = <String>{};
  var _by = GroupBy.album;
  var _show = _Show.all;

  /// Our songs that go there, and theirs that come here.
  Set<int> get _toSend => work.toSend;
  Set<int> get _wanted => work.wanted;
  SettleChoices get _choices => work.choices;

  /// The row a click with Shift counts from: its block, and its song unless it is
  /// the block itself. And which way it went, and whether that was picked.
  ({String block, (int?, int?)? line, bool left, bool right, bool on})? _anchor;

  PlayerController? _player;
  ProviderSubscription<bool>? _playing;

  /// Whether the player was playing and goes on afterwards.
  var _goesOn = false;
  late final _preview = SongPreview(
    session: session,
    engine: ref.read(previewEngineProvider),
    onStart: _quiet,
    onEnd: () {
      if (_goesOn) unawaited(_player?.resume());
      _goesOn = false;
    },
  )..addListener(() => setState(() {}));

  late List<_Block> _blocks;
  late List<_Block> _shown;
  late List<(_Block, _Line?)> _rows;
  late Map<int, String> _artistHere;
  late Map<int, String> _artistThere;
  late int _bothCount;

  @override
  NearbyWork get work => widget.work;

  @override
  void initState() {
    super.initState();
    _preview;
    _group();
  }

  @override
  void dispose() {
    _playing?.close();
    _preview.dispose();
    _tabs.dispose();
    _search.dispose();
    _settleSearch.dispose();
    super.dispose();
  }

  @override
  void compared() {
    _group();
  }

  // --------------------------------------------------------------- the lists

  void _group() {
    final ours = SongLabels(session.here.bundle);
    final theirs = SongLabels(session.there.bundle);
    final hereById = {for (final t in session.here.bundle.tracks) t.id: t};
    final thereById = {for (final t in session.there.bundle.tracks) t.id: t};
    final differing = {for (final e in session.conflicts) if (e.kind == SharedKind.song) e.ours};
    _artistHere = {for (final t in session.here.bundle.tracks) t.id: ours.artistOf(t)};
    _artistThere = {for (final t in session.there.bundle.tracks) t.id: theirs.artistOf(t)};

    final blocks = <String, _Block>{};
    // By name, since the two number their albums differently.
    String nameOf(({String key, String title, String artist}) place) =>
        '${normalizeKey(place.artist)}|${normalizeKey(place.title)}';
    _Block block(String key, ({String key, String title, String artist}) place) =>
        blocks.putIfAbsent(key, () => _Block(key, place.title, place.artist));

    // An album can have another name there. The songs on both tell which it is.
    final same = <String, String>{};
    final seen = <int>{};
    for (final MapEntry(key: their, value: our) in session.shared.entries) {
      final (here, there) = (hereById[our], thereById[their]);
      if (here == null || there == null || !seen.add(our)) continue;
      final place = ours.placeOf(here, _by);
      final theirPlace = theirs.placeOf(there, _by);
      // Only for two that are albums. No album is not another name of one.
      if (place.key != SongLabels.noAlbum && theirPlace.key != SongLabels.noAlbum) {
        same.putIfAbsent(theirPlace.key, () => nameOf(place));
        block(nameOf(place), place).there ??= (title: theirPlace.title, artist: theirPlace.artist);
      }
      block(nameOf(place), place).lines.add(_Line(here: here, there: there, differs: differing.contains(our)));
    }
    _bothCount = seen.length;
    for (final song in session.comparison.onlyHere) {
      final place = ours.placeOf(song, _by);
      block(nameOf(place), place).lines.add(_Line(here: song));
    }
    for (final song in session.comparison.onlyThere) {
      final place = theirs.placeOf(song, _by);
      block(same[place.key] ?? nameOf(place), place)
        ..there ??= (title: place.title, artist: place.artist)
        ..lines.add(_Line(there: song));
    }
    _blocks = blocks.values.toList()..sort((a, b) => comparePlaces((a.title, a.artist), (b.title, b.artist)));
    for (final block in _blocks) {
      if (block.key == nameOf((key: SongLabels.noAlbum, title: tr('No album'), artist: '')) && _by == GroupBy.album) {
        block.lines.sort((a, b) {
          final names = normalizeKey(_artistOf(a)).compareTo(normalizeKey(_artistOf(b)));
          return names != 0 ? names : a.any.nameKey.compareTo(b.any.nameKey);
        });
      } else {
        block.lines.sort((a, b) => compareSongs(a.any, b.any));
      }
    }
    _filter();
  }

  void _filter() {
    final words = normalizeKey(_search.text);
    bool found(String text) => normalizeKey(text).contains(words);
    bool wanted(_Line line) => switch (_show) {
          _Show.all => true,
          _Show.onlyHere => line.there == null,
          _Show.onlyThere => line.here == null,
          _Show.both => line.here != null && line.there != null,
        };
    _shown = [
      for (final block in _blocks)
        if ([
          for (final line in block.lines)
            if (wanted(line) &&
                (words.isEmpty ||
                    found(block.title) ||
                    found(block.artist) ||
                    found(block.there?.title ?? '') ||
                    found(block.there?.artist ?? '') ||
                    found(line.any.title) ||
                    found(_artistOf(line))))
              line,
        ]
            case final lines when lines.isNotEmpty)
          _Block(block.key, block.title, block.artist)
            ..there = block.there
            ..lines.addAll(lines),
    ];
    _layOut();
  }

  void _layOut() => _rows = [
        for (final block in _shown) ...[
          (block, null),
          if (_open.contains(block.key))
            for (final line in block.lines) (block, line),
        ],
      ];

  String _artistOf(_Line line) =>
      (line.here == null ? _artistThere[line.there!.id] : _artistHere[line.here!.id]) ?? '';

  // ----------------------------------------------------------------- picking

  static Iterable<int> _onlyHere(Iterable<_Line> lines) =>
      lines.where((l) => l.there == null).map((l) => l.here!.id);
  static Iterable<int> _onlyThere(Iterable<_Line> lines) =>
      lines.where((l) => l.here == null).map((l) => l.there!.id);

  /// Picks the songs of a row, or lets go of them when all of them were picked.
  /// With Shift, the rows from the one clicked before up to here do what that one
  /// did. [left] and [right] are the ways that are meant.
  void _click(_Block block, _Line? line, {bool left = false, bool right = false}) {
    final to = (block: block.key, line: line?.ids);
    final from = _anchor;
    if (clickIntent() == ClickIntent.extend && from != null) {
      int place(String block, (int?, int?)? line) =>
          _rows.indexWhere((row) => row.$1.key == block && row.$2?.ids == line);
      var (a, b) = (place(from.block, from.line), place(to.block, to.line));
      if (a >= 0 && b >= 0) {
        if (a > b) (a, b) = (b, a);
        final lines = {
          for (var i = a; i <= b; i++)
            if (_rows[i] case (final block, final line))
              if (line != null)
                line
              // The songs of an open album are rows of their own.
              else if (i == a && a == b || i == b || !_open.contains(block.key))
                ...block.lines,
        };
        setState(() {
          void pick(Set<int> picked, Iterable<int> ids) =>
              from.on ? picked.addAll(ids.toList()) : picked.removeAll(ids.toList());
          if (from.left || left) pick(_wanted, _onlyThere(lines));
          if (from.right || right) pick(_toSend, _onlyHere(lines));
        });
        return;
      }
    }
    final lines = line == null ? block.lines : [line];
    final there = left ? _onlyThere(lines).toList() : const <int>[];
    final here = right ? _onlyHere(lines).toList() : const <int>[];
    if (there.isEmpty && here.isEmpty) return;
    final on = !(there.every(_wanted.contains) && here.every(_toSend.contains));
    setState(() {
      on ? _wanted.addAll(there) : _wanted.removeAll(there);
      on ? _toSend.addAll(here) : _toSend.removeAll(here);
      _anchor = (block: to.block, line: to.line, left: left, right: right, on: on);
    });
  }

  void _toggle(Set<int> picked, Iterable<int> ids) => setState(
        () => ids.every(picked.contains) ? picked.removeAll(ids.toList()) : picked.addAll(ids.toList()),
      );

  // ------------------------------------------------------- listen, edit, delete

  double _quiet() {
    final player = ref.read(playerProvider.notifier);
    _player = player;
    final now = ref.read(playerProvider);
    if (now.isPlaying) {
      _goesOn = true;
      unawaited(player.pause());
    }
    // Started again with a key of the keyboard, say: one at a time.
    _playing ??= ref.listenManual(playerProvider.select((s) => s.isPlaying), (_, isPlaying) {
      if (!isPlaying || _preview.song == null) return;
      _goesOn = false;
      unawaited(_preview.stop());
    });
    return now.volume;
  }

  Future<void> _edit(_Line line, {required bool there}) async {
    final song = (there ? line.there : line.here)!;
    final other = there ? line.here : line.there;
    final names = [tr('this device'), session.device.name];
    final device = names[there ? 1 : 0];
    final otherDevice = names[there ? 0 : 1];
    final answer = await showSongEditDialog(
      context,
      song: song,
      library: (there ? session.there : session.here).bundle,
      device: device,
      alsoOn: other != null && (there || (session.canEditThere && !isLost)) ? otherDevice : null,
      onDelete: [
        tr('The file goes from {0}, and with it the plays, heart, lyrics and place in playlists there. This cannot be undone.', [device]),
        other == null
            ? tr('It is not on {0}, so this may be the only copy.', [otherDevice])
            : tr('It stays on {0}.', [otherDevice]),
        if (there && session.device.platform == 'android') tr('Android may ask on {0} first, so keep it at hand.', [device]),
      ].join('\n\n'),
    );
    if (answer == null || !mounted) return;
    if (_preview.song != null && (answer.delete || session.isSlow)) await _preview.stop();
    await work.run(() async {
      if (answer.delete) {
        return await session.delete(song.id, there: there)
            ? tr('"{0}" was deleted from {1}.', [song.title, device])
            : tr('"{0}" was not deleted from {1}.', [song.title, device]);
      }
      var done = await session.edit(song.id, answer.changes, there: there);
      if (answer.onBoth && other != null) done = await session.edit(other.id, answer.changes, there: !there) && done;
      return done ? tr('"{0}" was changed.', [answer.changes.read<String>(SongChanges.title) ?? song.title]) : tr('That song is not there any more.');
    }, onlyHere: !there && !answer.onBoth);
  }

  Future<void> _sync() => work.run(() async {
        // Over Bluetooth it would be in the way. Gone with the page already when
        // this goes on by itself.
        if (mounted && (_preview.isLoading || session.isSlow)) await _preview.stop();
        final said = <String>[];
        // The words first: they are quick, and a transfer can be stopped.
        if (_choices.count > 0) {
          final (theirs, ours) = _choices.split(session.conflicts);
          said.add(describeUpdate(await session.settle(theirs: theirs, ours: ours)));
          _choices.clear();
        }
        String failed(int count) => count == 0 ? '' : ' ${tr('{0} could not be added.', [countOf(count, 'song')])}';
        if (_wanted.isNotEmpty) {
          final got = await session.get({..._wanted}, onProgress: work.onProgress);
          said.add('${tr('{0} copied here.', [countOf(got.songs, 'song')])}${failed(got.failed)}');
        }
        if (_toSend.isNotEmpty) {
          final sent = await session.send({..._toSend}, onProgress: work.onProgress);
          said.add('${tr('{0} sent to {1}.', [countOf(sent.songs, 'song'), session.device.name])}${failed(sent.failed)}');
        }
        return said.join(' ');
      }, goesOn: true);

  // ------------------------------------------------------------------ screen

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isMine = session.device.isMine;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 16, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: tr('End the connection'),
                onPressed: isBusy && !isLost ? null : widget.onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(session.device.name, style: theme.textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (isLost) ...[ReconnectingChip(device: session.device.name), const SizedBox(width: 12)],
              if (session.isSlow)
                Text(tr('Over Bluetooth. Most of a minute for each song.'), style: theme.textTheme.bodySmall),
              IconButton(
                tooltip: tr('Close. Everything goes on.'),
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: tr('Songs')),
            Tab(
              text: isMine
                  ? tr('Differences ({0})', [session.conflicts.length])
                  : tr('In common ({0})', [session.inCommon.length]),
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
                _songs(theme),
                if (isMine)
                  NearbySettleView(
                    session: session,
                    choices: _choices,
                    search: _settleSearch,
                    onChange: () => setState(() {}),
                    header: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton.icon(
                          onPressed: session.shared.isEmpty || isLost
                              ? null
                              : () => work.run(() async => describeUpdate(await session.share())),
                          icon: const Icon(Icons.sync),
                          label: Text(tr('Update the details on both')),
                        ),
                        InfoButton(title: tr('Update the details on both'), text: aboutSharing),
                      ],
                    ),
                  )
                else
                  NearbyCommonView(
                    session: session,
                    onTake: (picked) => work.run(() async => describeUpdate(await session.take(picked))),
                  ),
              ],
            ),
          ),
        ),
        if (_preview.song case final song?)
          SongPreviewBar(preview: _preview, artist: (_preview.isThere ? _artistThere : _artistHere)[song.id] ?? ''),
        if (isBusy)
          NearbyProgressBar(progress: progress, onStop: progress == null ? null : session.stopTransfer)
        // What is in common has a button of its own.
        else if (isMine || _tabs.index == 0)
          _bar(theme),
      ],
    );
  }

  Widget _bar(ThemeData theme) {
    Widget part(IconData icon, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(text)],
        );
    String amount(Set<int> ids, LibrarySnapshot from) =>
        '${countOf(ids.length, 'song')} · ${sizeText(ids.fold(0, (sum, id) => sum + (from.files[id]?.sizeBytes ?? 0)))}';
    final isEmpty = _wanted.isEmpty && _toSend.isEmpty && _choices.count == 0;
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: isEmpty
                  ? Text(tr('Nothing picked yet. The arrows say what goes where.'))
                  : Wrap(
                      spacing: 24,
                      runSpacing: 4,
                      children: [
                        if (_wanted.isNotEmpty) part(Icons.arrow_back, amount(_wanted, session.there)),
                        if (_toSend.isNotEmpty) part(Icons.arrow_forward, amount(_toSend, session.here)),
                        if (_choices.count > 0) part(Icons.rule, countOf(_choices.count, 'difference')),
                      ],
                    ),
            ),
            FilledButton.icon(
              onPressed: isEmpty || isLost ? null : _sync,
              icon: const Icon(Icons.sync),
              label: Text(tr('Sync')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _songs(ThemeData theme) {
    final comparison = session.comparison;
    final all = [for (final block in _shown) ...block.lines];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(_filter),
                      decoration: InputDecoration(
                        isDense: true,
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.search),
                        hintText: tr('Artist, album or song'),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              for (final (show, label) in [
                (_Show.all, tr('All')),
                (_Show.onlyHere, tr('Only here ({0})', [comparison.onlyHere.length])),
                (_Show.onlyThere, tr('Only there ({0})', [comparison.onlyThere.length])),
                (_Show.both, tr('On both ({0})', [_bothCount])),
              ])
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _show == show,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _show = show;
                      _filter();
                    }),
                  ),
                ),
              GroupByButton(
                by: _by,
                onPick: (by) => setState(() {
                  _by = by;
                  _open.clear();
                  _group();
                }),
              ),
            ],
          ),
        ),
        ColoredBox(
          color: theme.colorScheme.surfaceContainerHighest,
          child: _SideRow(
            height: 56,
            left: _deviceHead(theme, tr('This device'), session.here, Icons.computer_outlined),
            middle: _arrows(all),
            right: _deviceHead(
              theme,
              session.device.name,
              session.there,
              const {'android', 'ios'}.contains(session.device.platform) ? Icons.smartphone_outlined : Icons.computer_outlined,
            ),
          ),
        ),
        Expanded(
          child: _rows.isEmpty
              ? Center(child: Text(tr('Nothing to show here.')))
              : ListView.builder(
                  key: const PageStorageKey('songs'),
                  itemCount: _rows.length,
                  itemBuilder: (context, index) {
                    final (block, line) = _rows[index];
                    return line == null ? _blockRow(theme, block) : _lineRow(theme, block, line);
                  },
                ),
        ),
      ],
    );
  }

  Widget _deviceHead(ThemeData theme, String name, LibrarySnapshot library, IconData icon) => Row(
        children: [
          Icon(icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  '${countOf(library.files.length, 'song')} · ${sizeText(library.files.values.fold(0, (sum, f) => sum + f.sizeBytes))}',
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      );

  /// The arrows of some songs: to the left for those only there, to the right
  /// for those only here.
  Widget _arrows(List<_Line> lines, {_Block? block, _Line? line}) {
    final isHead = block == null;
    Widget arrow(IconData icon, String tooltip, Set<int> picked, List<int> ids) {
      if (ids.isEmpty) return const SizedBox(width: 36);
      final count = ids.where(picked.contains).length;
      final button = count == ids.length
          ? IconButton.filled
          : count > 0
              ? IconButton.filledTonal
              : IconButton.new;
      return SizedBox.square(
        dimension: 36,
        child: button(
          tooltip: isHead ? tr('{0}, everything shown', [tooltip]) : tooltip,
          iconSize: 20,
          padding: EdgeInsets.zero,
          onPressed: () => block == null
              ? _toggle(picked, ids)
              : _click(block, line, left: identical(picked, _wanted), right: identical(picked, _toSend)),
          icon: Icon(icon),
        ),
      );
    }

    final here = _onlyHere(lines).toList();
    final there = _onlyThere(lines).toList();
    if (here.isEmpty && there.isEmpty) return _onBoth(lines);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        arrow(Icons.arrow_back, tr('Copy here'), _wanted, there),
        const SizedBox(width: 8),
        arrow(Icons.arrow_forward, tr('Send to {0}', [session.device.name]), _toSend, here),
      ],
    );
  }

  Widget _onBoth(List<_Line> lines) {
    final colors = Theme.of(context).colorScheme;
    final differing = [for (final line in lines) if (line.differs) line];
    if (differing.isEmpty || lines.length > 1) {
      return Center(
        child: lines.isEmpty
            ? null
            : differing.isEmpty
                ? Icon(Icons.check, size: 18, color: colors.outline, semanticLabel: tr('On both'))
                : Icon(Icons.difference_outlined, size: 18, color: colors.tertiary, semanticLabel: tr('Details differ')),
      );
    }
    return Center(
      child: SizedBox.square(
        dimension: 40,
        child: IconButton(
          tooltip: tr('The details differ. Tap to compare.'),
          iconSize: 20,
          visualDensity: VisualDensity.compact,
          color: colors.tertiary,
          onPressed: () {
            _settleSearch.text = differing.single.here!.title;
            _tabs.animateTo(1);
          },
          icon: const Icon(Icons.difference_outlined),
        ),
      ),
    );
  }

  Widget _blockRow(ThemeData theme, _Block block) {
    final isOpen = _open.contains(block.key);
    Widget side(int count, String title, String artist) => count == 0
        ? const SizedBox()
        : Row(
            children: [
              Icon(isOpen ? Icons.expand_less : Icons.expand_more, size: 20, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      [if (artist.isNotEmpty) artist, countOf(count, 'song')].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          );
    return InkWell(
      key: ValueKey('block ${block.key}'),
      onTap: () {
        // Shift and Ctrl pick. A plain click opens it, as it always has.
        if (clickIntent() != ClickIntent.open) return _click(block, null, left: true, right: true);
        setState(() {
          isOpen ? _open.remove(block.key) : _open.add(block.key);
          _layOut();
        });
      },
      child: _SideRow(
        height: 56,
        left: side(block.lines.where((l) => l.here != null).length, block.title, block.artist),
        middle: _arrows(block.lines, block: block),
        right: side(
          block.lines.where((l) => l.there != null).length,
          block.there?.title ?? block.title,
          block.there?.artist ?? block.artist,
        ),
      ),
    );
  }

  Widget _lineRow(ThemeData theme, _Block block, _Line line) {
    Widget side(TransferTrack? song, LibrarySnapshot library, Map<int, String> artists, {required bool there}) {
      if (song == null) return const SizedBox();
      final canEdit = !there || session.canEditThere;
      final isOut = there && isLost;
      final file = library.files[song.id];
      final artist = artists[song.id] ?? '';
      final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
      return Row(
        children: [
          SongPreviewButton(preview: _preview, song: song, there: there, isOut: isOut && !_preview.has(song)),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(text: song.title, children: [
                if (artist.isNotEmpty) TextSpan(text: '  $artist', style: quiet),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (file != null) ...[
            const SizedBox(width: 8),
            Text('${file.fileName.split('.').last.toUpperCase()} · ${sizeText(file.sizeBytes)}', style: quiet),
          ],
          if (canEdit || session.device.isMine)
            SizedBox.square(
              dimension: 32,
              child: IconButton(
                tooltip: canEdit ? tr('Edit') : tr('{0} needs a newer version of Marmelade for this.', [session.device.name]),
                iconSize: 16,
                padding: EdgeInsets.zero,
                color: theme.colorScheme.onSurfaceVariant,
                onPressed: canEdit && !isOut ? () => unawaited(_edit(line, there: there)) : null,
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
        ],
      );
    }

    return InkWell(
      key: ValueKey('song ${line.here?.id} ${line.there?.id}'),
      onTap: () => _click(block, line, left: line.here == null, right: line.there == null),
      child: _SideRow(
        height: 44,
        left: side(line.here, session.here, _artistHere, there: false),
        middle: _arrows([line], block: block, line: line),
        right: side(line.there, session.there, _artistThere, there: true),
      ),
    );
  }
}

/// Something on the left, something on the right, and what is between them.
class _SideRow extends StatelessWidget {
  const _SideRow({required this.height, required this.left, required this.middle, required this.right});

  final double height;
  final Widget left;
  final Widget middle;
  final Widget right;

  @override
  Widget build(BuildContext context) => Container(
        // More where the text is set larger.
        height: MediaQuery.textScalerOf(context).scale(height).clamp(height, double.infinity),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5))),
        ),
        child: Row(
          children: [
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: left)),
            SizedBox(width: 96, child: middle),
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: right)),
          ],
        ),
      );
}
