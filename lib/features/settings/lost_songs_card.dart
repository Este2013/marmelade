import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../data/repositories/lost_songs_repository.dart';
import '../../l10n/tr.dart';
import '../../widgets/info_button.dart';

/// Songs that lost their file and are in the library a second time with it,
/// and one button that puts them all together.
class LostSongsCard extends ConsumerStatefulWidget {
  const LostSongsCard({required this.songs, super.key});

  final List<LostSong> songs;

  @override
  ConsumerState<LostSongsCard> createState() => _LostSongsCardState();
}

class _LostSongsCardState extends ConsumerState<LostSongsCard> {
  /// What is being put together, and how far that is. The list on screen gets
  /// shorter meanwhile.
  ({int done, int total})? _progress;

  Future<void> _fix() async {
    // Taken first: the card leaves the page once there is nothing left to fix.
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(lostSongsRepositoryProvider);
    final songs = widget.songs;
    setState(() => _progress = (done: 0, total: songs.length));
    try {
      final result = await repository.fix(
        songs,
        onProgress: (done, total) {
          if (mounted) setState(() => _progress = (done: done, total: total));
        },
      );
      messenger.showSnackBar(SnackBar(
        content: Text(tr('{0} {0:song has its file|songs have their files} back.', [result.fixed])),
        persist: false,
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: tr('Undo'),
          onPressed: () => repository.undo(result.before),
        ),
      ));
    } catch (error, stack) {
      AppLog.instance.error('could not put lost songs back together',
          tag: 'library', error: error, stack: stack);
      messenger.showSnackBar(SnackBar(content: Text(tr('That did not work. The log says why.'))));
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _show() => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Songs to link again')),
          content: SizedBox(
            width: 560,
            height: 420,
            child: ListView.builder(
              itemCount: widget.songs.length,
              itemBuilder: (context, index) {
                final song = widget.songs[index];
                return ListTile(
                  dense: true,
                  title: Text(song.title),
                  subtitle: song.album == null ? null : Text(song.album!),
                );
              },
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Close')),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _progress;
    final indexing = ref.watch(isIndexingProvider);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(Icons.add_link, color: theme.colorScheme.tertiary),
            title: InfoTitle(
              tr('{0} {0:song|songs} to link again', [progress?.total ?? widget.songs.length]),
              text: tr('A music folder that is removed and added again leaves its songs twice: the old one without its file, and a new one that plays. This makes them one song again, with its hearts, plays, tags and playlists.'),
              scene: InfoScene.driveAway,
            ),
            subtitle: Text(tr('Their files are here, under a second copy.')),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: progress != null
                ? LinearProgressIndicator(
                    value: progress.done == 0 ? null : progress.done / progress.total,
                  )
                : Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: indexing ? null : _fix,
                        icon: const Icon(Icons.auto_fix_high),
                        label: Text(tr('Fix them all')),
                      ),
                      OutlinedButton.icon(
                        onPressed: _show,
                        icon: const Icon(Icons.list_alt_outlined),
                        label: Text(tr('Show the songs')),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
