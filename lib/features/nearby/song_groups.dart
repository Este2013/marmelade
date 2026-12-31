import 'package:flutter/material.dart';

import '../../data/transfer/transfer_bundle.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';

/// What the songs are listed under.
enum GroupBy { album, artist, franchise }

/// The songs of an album in the list, or of an artist or a franchise.
class SongGroup {
  SongGroup(this.title, this.artist, this.songs);

  final String title;
  final String artist;
  final List<TransferTrack> songs;
}

/// The names a library has for what its songs belong to.
class SongLabels {
  SongLabels(TransferBundle bundle)
      : _artists = {for (final a in bundle.artists) a.id: a.name},
        _albums = {for (final a in bundle.albums) a.id: a},
        _franchises = {for (final c in bundle.copyrights) c.id: c.name},
        _ofArtist = {for (final a in bundle.artists) a.id: ?a.copyrightId};

  final Map<int, String> _artists;
  final Map<int, TransferAlbum> _albums;
  final Map<int, String> _franchises;
  final Map<int, int> _ofArtist;

  Iterable<String> _mainArtists(TransferTrack song) =>
      song.credits.where((c) => c.role == 'mainArtist').map((c) => _artists[c.artistId]).nonNulls;

  String artistOf(TransferTrack song) => _mainArtists(song).join(', ');

  ({String key, String title, String artist}) placeOf(TransferTrack song, GroupBy by) {
    final album = _albums[song.albumId];
    switch (by) {
      case GroupBy.album:
        final artist = album == null ? artistOf(song) : (_artists[album.albumArtistId] ?? artistOf(song));
        return (
          key: album == null ? 'artist $artist' : 'album ${album.id}',
          title: album?.title ?? tr('No album'),
          artist: artist,
        );
      case GroupBy.artist:
        final artist = _mainArtists(song).firstOrNull ?? tr('Unknown artist');
        return (key: artist, title: artist, artist: '');
      case GroupBy.franchise:
        // The song's own, or else its album's, or that of a character on it.
        final franchise = _franchises[song.copyrightId ??
                album?.copyrightId ??
                [...song.subjects, for (final c in song.credits) c.artistId]
                    .map((id) => _ofArtist[id])
                    .nonNulls
                    .firstOrNull] ??
            tr('No franchise');
        return (key: franchise, title: franchise, artist: '');
    }
  }
}

/// By artist, then by title.
int comparePlaces((String, String) a, (String, String) b) {
  final byArtist = normalizeKey(a.$2).compareTo(normalizeKey(b.$2));
  return byArtist != 0 ? byArtist : normalizeKey(a.$1).compareTo(normalizeKey(b.$1));
}

/// In the order of the album.
int compareSongs(TransferTrack a, TransferTrack b) {
  int number(TransferTrack song) => (song.discNo ?? 0) * 1000 + (song.trackNo ?? 999);
  final byNumber = number(a).compareTo(number(b));
  return byNumber != 0 ? byNumber : a.nameKey.compareTo(b.nameKey);
}

class GroupByButton extends StatelessWidget {
  const GroupByButton({super.key, required this.by, required this.onPick});

  final GroupBy by;
  final void Function(GroupBy) onPick;

  @override
  Widget build(BuildContext context) => PopupMenuButton<GroupBy>(
        tooltip: tr('Group by'),
        icon: const Icon(Icons.segment),
        initialValue: by,
        onSelected: onPick,
        itemBuilder: (context) => [
          for (final (one, label) in [
            (GroupBy.album, tr('Albums')),
            (GroupBy.artist, tr('Artists')),
            (GroupBy.franchise, tr('Franchises')),
          ])
            CheckedPopupMenuItem(value: one, checked: one == by, child: Text(label)),
        ],
      );
}
