import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/repositories/review_repository.dart';
import '../../domain/models/library_views.dart';
import '../../l10n/tr.dart';
import '../../services/audio/playback_engine.dart' show PlaybackStatus;
import '../../widgets/track_list.dart';

/// The songs a credit is on, each a press away from playing: a quick reminder
/// of what is being decided about, without leaving the decision.
Future<void> showCreditSongs(BuildContext context, PendingCreditGroup group) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CreditSongsDialog(group: group),
    );

class _CreditSongsDialog extends ConsumerStatefulWidget {
  const _CreditSongsDialog({required this.group});

  final PendingCreditGroup group;

  @override
  ConsumerState<_CreditSongsDialog> createState() => _CreditSongsDialogState();
}

class _CreditSongsDialogState extends ConsumerState<_CreditSongsDialog> {
  late final Stream<List<TrackRow>> _songs =
      ref.read(libraryRepositoryProvider).watchTracks(
            trackIds: widget.group.trackIds.toSet().toList(),
            sort: LibrarySort.albumThenTrack,
          );

  /// Plays the songs from [index] on, or pauses and resumes the one playing:
  /// the player bar is out of reach under the dialog.
  void _press(List<TrackRow> songs, int index) {
    final player = ref.read(playerProvider.notifier);
    final now = ref.read(playerProvider);
    final underWay = now.current?.trackId == songs[index].id &&
        (now.status == PlaybackStatus.playing ||
            now.status == PlaybackStatus.paused);
    if (underWay) {
      player.togglePlayPause();
    } else {
      player.playAll([for (final s in songs) s.id], startIndex: index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentId = ref.watch(playerProvider.select((s) => s.current?.trackId));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));

    return AlertDialog(
      title: Text(
        widget.group.rawCredit,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      contentPadding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
      content: SizedBox(
        width: 560,
        child: StreamBuilder<List<TrackRow>>(
          stream: _songs,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(tr('Could not load the songs')),
              );
            }
            final songs = snapshot.data;
            if (songs == null) {
              return const Center(
                heightFactor: 1,
                child: CircularProgressIndicator(),
              );
            }
            return ListView.builder(
              shrinkWrap: true,
              itemCount: songs.length,
              itemBuilder: (context, index) {
                void press() => _press(songs, index);
                return TrackTile(
                  key: ValueKey(songs[index].id),
                  track: songs[index],
                  index: index,
                  isCurrent: songs[index].id == currentId,
                  isPlaying: isPlaying,
                  compact: true,
                  onPlay: press,
                  // Their pages would lead away from here, so the names play,
                  // like the rest of the row.
                  onOpenArtist: (_) => press(),
                  onOpenAlbum: (_) => press(),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}
