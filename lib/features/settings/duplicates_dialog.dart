import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/screen_size.dart' show isCompact;
import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../core/os/reveal_in_file_explorer.dart';
import '../../data/repositories/snapshot_repository.dart';
import '../../domain/duplicates.dart';
import '../../widgets/artwork.dart';
import '../../widgets/info_button.dart';
import '../../widgets/time_text.dart';
import '../../l10n/tr.dart';

/// Looks for songs that are in the library twice, and folds them into one.
Future<void> showDuplicatesDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => isCompact(context)
          ? const Dialog.fullscreen(child: DuplicatesView())
          : const Dialog(
              clipBehavior: Clip.antiAlias,
              child: SizedBox(width: 680, height: 720, child: DuplicatesView()),
            ),
    );

/// What became of a group while the window is open.
class _Merged {
  const _Merged(this.kept, this.before);

  final DuplicateCandidate kept;
  final Snapshot before;
}

class DuplicatesView extends ConsumerStatefulWidget {
  const DuplicatesView({super.key});

  @override
  ConsumerState<DuplicatesView> createState() => _DuplicatesViewState();
}

class _DuplicatesViewState extends ConsumerState<DuplicatesView> {
  List<DuplicateGroup>? _groups;
  var _failed = false;

  /// The song to keep, where it is not the first.
  final _keep = <DuplicateGroup, int>{};
  final _merged = <DuplicateGroup, _Merged>{};
  final _busy = <DuplicateGroup>{};

  /// The songs on two albums are shown once asked for.
  var _withAlbums = false;

  @override
  void initState() {
    super.initState();
    _look();
  }

  Future<void> _look() async {
    // The window comes up first: the search takes a moment on a phone.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    try {
      final groups = await ref.read(duplicatesRepositoryProvider).find();
      if (mounted) setState(() => _groups = groups);
    } catch (error, stack) {
      AppLog.instance.error('could not look for duplicates', tag: 'library', error: error, stack: stack);
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _run(DuplicateGroup group, Future<void> Function() action) async {
    if (!_busy.add(group)) return;
    setState(() {});
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } catch (error, stack) {
      AppLog.instance.error('could not merge duplicates', tag: 'library', error: error, stack: stack);
      messenger.showSnackBar(SnackBar(content: Text(tr('That did not work. Nothing was changed.'))));
    }
    if (mounted) setState(() => _busy.remove(group));
  }

  Future<void> _merge(DuplicateGroup group) => _run(group, () async {
        final keep = _keep[group] ?? group.songs.first.id;
        final before = await ref.read(duplicatesRepositoryProvider).merge(
              keep: keep,
              others: group.ids.where((id) => id != keep),
            );
        if (before == null) {
          // One of them went away since: what is on screen is out of date.
          _groups = null;
          unawaited(_look());
          return;
        }
        _merged[group] = _Merged(group.songs.firstWhere((s) => s.id == keep), before);
      });

  Future<void> _undo(DuplicateGroup group) => _run(group, () async {
        await ref.read(duplicatesRepositoryProvider).undo(_merged[group]!.before);
        _merged.remove(group);
      });

  Future<void> _apart(DuplicateGroup group) => _run(group, () async {
        await ref.read(duplicatesRepositoryProvider).tellApart(group.ids);
        _groups = [...?_groups]..remove(group);
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: InfoTitle(
                  tr('Duplicates'),
                  style: theme.textTheme.titleLarge,
                  text: tr('Merging keeps one song, with the playlists, hearts, tags, plays and lyrics of both. No file is deleted: the song keeps its own, and the other stays where it is.'),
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
        Expanded(child: _body(theme)),
      ],
    );
  }

  Widget _body(ThemeData theme) {
    final groups = _groups;
    if (_failed) return _Message(icon: Icons.error_outline, text: tr('The search did not work.'));
    if (groups == null) return _Message(text: tr('Comparing your songs…'));

    final sure = [for (final g in groups) if (!g.acrossAlbums) g];
    final albums = [for (final g in groups) if (g.acrossAlbums) g];
    if (groups.isEmpty) return _Message(icon: Icons.check_circle_outline, text: tr('No duplicates found.'));

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          sliver: SliverList.builder(
            itemCount: sure.length,
            itemBuilder: (context, index) => _card(sure[index]),
          ),
        ),
        if (albums.isNotEmpty)
          SliverToBoxAdapter(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: Text(tr('{0} {0:song|songs} on two albums', [albums.length])),
              subtitle: Text(tr('Merging takes them off one of the two.')),
              trailing: Icon(_withAlbums ? Icons.expand_less : Icons.expand_more),
              onTap: () => setState(() => _withAlbums = !_withAlbums),
            ),
          ),
        if (_withAlbums)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverList.builder(
              itemCount: albums.length,
              itemBuilder: (context, index) => _card(albums[index]),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _card(DuplicateGroup group) {
    final merged = _merged[group];
    final busy = _busy.contains(group);
    return Card(
      key: ObjectKey(group),
      margin: const EdgeInsets.only(bottom: 12),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: merged != null
            ? _done(group, merged, busy)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RadioGroup<int>(
                    groupValue: _keep[group] ?? group.songs.first.id,
                    onChanged: (id) {
                      if (id != null && !busy) setState(() => _keep[group] = id);
                    },
                    child: Column(children: [for (final song in group.songs) _SongTile(song)]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: OverflowBar(
                      alignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: busy ? null : () => _apart(group),
                          child: Text(tr('Not the same')),
                        ),
                        FilledButton.tonal(
                          onPressed: busy ? null : () => _merge(group),
                          child: Text(tr('Merge into this one')),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _done(DuplicateGroup group, _Merged merged, bool busy) {
    // What is left on the disk, for somebody who wants the space back.
    final spare = [
      for (final song in group.songs)
        if (song.id != merged.kept.id) ...song.files,
    ];
    return ListTile(
      leading: const Icon(Icons.check_circle_outline),
      title: Text(merged.kept.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(tr('Merged')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isDesktop && spare.isNotEmpty)
            IconButton(
              tooltip: tr('Show the other file'),
              onPressed: () => revealInFileExplorer(spare.first),
              icon: const Icon(Icons.folder_open_outlined),
            ),
          TextButton(onPressed: busy ? null : () => _undo(group), child: Text(tr('Undo'))),
        ],
      ),
    );
  }
}

class _SongTile extends StatelessWidget {
  const _SongTile(this.song);

  final DuplicateCandidate song;

  @override
  Widget build(BuildContext context) {
    final sound = song.lossless
        ? (song.codec ?? '').toUpperCase()
        : [
            (song.codec ?? p.extension(song.files.firstOrNull ?? '').replaceFirst('.', '')).toUpperCase(),
            if ((song.bitrate ?? 0) >= 1000) '${song.bitrate! ~/ 1000} kbps',
          ].join(' ');
    return RadioListTile<int>(
      value: song.id,
      controlAffinity: ListTileControlAffinity.trailing,
      secondary: Artwork(storedPath: song.imagePath, size: 44, fallbackSeed: song.title, fallbackIcon: Icons.music_note),
      title: Text(song.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          [
            if (song.artists.isNotEmpty) song.artists.join(', '),
            song.albumTitle ?? tr('No album'),
          ].join(' · '),
          [formatDuration(Duration(milliseconds: song.durationMs)), if (sound.trim().isNotEmpty) sound].join(' · '),
        ].join('\n'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.icon});

  final String text;

  /// Null while it is still looking.
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon case final icon?) Icon(icon, size: 40) else const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(text),
          ],
        ),
      );
}
