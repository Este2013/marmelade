import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/repositories/missing_files_repository.dart';
import '../../widgets/info_button.dart';
import '../library/music_access.dart';
import '../library/add_music_folder.dart' show reportScanOutcome;

/// What to do about songs whose files are gone.
///
/// One of the cards under Handle warnings. Only here when there is something to
/// say. A settings page that lists a problem nobody has is noise, and one that
/// stays silent while the library fills with songs that will not play is worse
/// -- so this appears the moment a scan cannot find something and goes away by
/// itself when the drive comes back.
///
/// The choices, most to least reversible: look again (the usual cause is a drive
/// that was not plugged in), keep them out of the lists until they are back, and
/// -- only when they really are gone -- remove them.
class MissingFilesSection extends ConsumerWidget {
  const MissingFilesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(missingSummaryProvider).value ?? MissingSummary.none;
    if (!summary.any) return const SizedBox.shrink();

    final indexing = ref.watch(isIndexingProvider);
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      color: theme.colorScheme.errorContainer.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(Icons.link_off, color: theme.colorScheme.error),
            title: Text(describeMissing(summary)),
            trailing: PopupMenuButton<_MissingAction>(
              tooltip: 'All ${summary.tracks == 1 ? 'the song' : 'the ${summary.tracks} songs'}',
              onSelected: (action) => switch (action) {
                _MissingAction.ignoreAll => _ignoreAll(context, ref),
                _MissingAction.deleteAll => confirmRemoveMissing(context, ref, summary),
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: _MissingAction.ignoreAll,
                  child: ListTile(
                    leading: Icon(Icons.visibility_off_outlined),
                    title: Text('Ignore all'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: _MissingAction.deleteAll,
                  child: ListTile(
                    leading: Icon(Icons.delete_sweep_outlined,
                        color: theme.colorScheme.error),
                    title: Text('Delete all',
                        style: TextStyle(color: theme.colorScheme.error)),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
            subtitle: const Text(
              'They come back when their files do.',
            ),
          ),
          SwitchListTile(
            title: const InfoTitle(
              'Hide them',
              text: 'Leaves songs without a file out of the lists. Nothing is '
                  'deleted: they return by themselves once their files are back, '
                  'like when a drive is plugged in again.',
              scene: InfoScene.driveAway,
            ),
            subtitle: const Text('Until their files are back.'),
            value: ref.watch(hideMissingProvider),
            onChanged: (value) =>
                ref.read(hideMissingProvider.notifier).set(value),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                // First, because it is the answer to the likeliest cause: the
                // drive was not plugged in when the app started, and nothing
                // looks again by itself.
                FilledButton.tonalIcon(
                  onPressed: indexing ? null : () => _lookAgain(context, ref),
                  icon: const Icon(Icons.refresh),
                  label: Text(indexing ? 'Looking…' : 'Look again'),
                ),
                OutlinedButton.icon(
                  onPressed: () => showMissingTracks(context, ref),
                  icon: const Icon(Icons.list_alt_outlined),
                  label: const Text('Show what is missing'),
                ),
                TextButton.icon(
                  onPressed: () => confirmRemoveMissing(context, ref, summary),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove them from the library'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _MissingAction { ignoreAll, deleteAll }

/// Puts every missing song aside, with one Undo for exactly those.
///
/// The messenger and repository are taken first: once they are ignored the card
/// leaves the page, and there is no context left to ask afterwards.
Future<void> _ignoreAll(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final repository = ref.read(missingFilesRepositoryProvider);
  final ids = await repository.ignoreAll();
  messenger.showSnackBar(SnackBar(
    content: Text(
      'Ignoring ${ids.length} ${ids.length == 1 ? 'song' : 'songs'} '
      'missing ${ids.length == 1 ? 'its file' : 'their files'}.',
    ),
    action: SnackBarAction(
      label: 'Undo',
      onPressed: () => repository.stopIgnoring(ids),
    ),
  ));
}

/// Scans the library again, which is what clears this when the drive is back.
///
/// The same refresh the Music folders section's button runs, reported the same
/// way -- a second route to one action, not a second action.
Future<void> _lookAgain(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await allowMusicAccess(context)) return;
  final outcomes = await ref.read(indexProgressProvider.notifier).refreshAll();
  if (outcomes.isEmpty) {
    // Nothing was scanned: no folders to look in, or a scan already running.
    messenger.showSnackBar(const SnackBar(
      content: Text('Nothing to look in -- add a music folder first.'),
    ));
    return;
  }
  // Through the messenger taken before the scan, not the context: when the
  // drive is back this card is gone by the time the scan ends, and reporting
  // that it worked is the part somebody most wants to see.
  reportScanOutcome(messenger, outcomes);
}

/// One sentence for a count, used by the card.
String describeMissing(MissingSummary summary) {
  final songs = summary.tracks == 1
      ? '1 song is missing its file'
      : '${summary.tracks} songs are missing their files';
  if (summary.albums == 0) return '$songs.';
  return '$songs, including '
      '${summary.albums} ${summary.albums == 1 ? 'album' : 'albums'} '
      'that ${summary.albums == 1 ? 'is' : 'are'} gone entirely.';
}

/// The list, because a count is not enough to decide by.
Future<void> showMissingTracks(BuildContext context, WidgetRef ref) async {
  final tracks = await ref.read(missingFilesRepositoryProvider).list();
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Missing files'),
      content: SizedBox(
        width: 560,
        height: 420,
        child: tracks.isEmpty
            ? const Center(child: Text('Nothing is missing any more.'))
            : ListView.builder(
                itemCount: tracks.length,
                itemBuilder: (context, index) {
                  final track = tracks[index];
                  return ListTile(
                    dense: true,
                    title: Text(track.title),
                    // The path is usually what identifies it: two songs can
                    // share a title, but the folder says which drive it was
                    // on.
                    subtitle: Text(
                      track.path ?? track.album ?? 'No known location',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// Asks before removing, and is specific about what goes with them.
Future<void> confirmRemoveMissing(
  BuildContext context,
  WidgetRef ref,
  MissingSummary summary,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Remove them?'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(describeMissing(summary)),
            const SizedBox(height: 12),
            // Said plainly, because this is the part that cannot be undone
            // and the part people do not think of: the files are gone either
            // way, but the work put into describing them need not be.
            const Text(
              'Their tags, ratings, play counts and lyrics go with them, and '
              'that cannot be undone. If the files are only unplugged, hiding '
              'them keeps all of it until they are back.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Artists keep their pictures, links and aliases -- none of that '
              'came from the files.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep them'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final removed = await ref.read(missingFilesRepositoryProvider).removeMissing();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(
      'Removed ${removed.tracks} ${removed.tracks == 1 ? 'song' : 'songs'}'
      '${removed.albums == 0 ? '' : ' and ${removed.albums} '
          '${removed.albums == 1 ? 'album' : 'albums'}'}.',
    ),
  ));
}
