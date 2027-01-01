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

  /// The key of the songs that are on no album, which are all in one place.
  static const noAlbum = 'no album';

  String artistOf(TransferTrack song) => _mainArtists(song).join(', ');

  ({String key, String title, String artist}) placeOf(TransferTrack song, GroupBy by) {
    final album = _albums[song.albumId];
    switch (by) {
      case GroupBy.album:
        if (album == null) return (key: noAlbum, title: tr('No album'), artist: '');
        return (
          key: 'album ${album.id}',
          title: album.title,
          artist: _artists[album.albumArtistId] ?? artistOf(song),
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

/// By artist, then by title, and at the end what is on no album.
int comparePlaces((String, String) a, (String, String) b) {
  final none = (tr('No album'), '');
  if (a == none || b == none) return a == b ? 0 : (a == none ? 1 : -1);
  final byArtist = normalizeKey(a.$2).compareTo(normalizeKey(b.$2));
  return byArtist != 0 ? byArtist : normalizeKey(a.$1).compareTo(normalizeKey(b.$1));
}

/// Songs that have no album to be in the order of.
int Function(TransferTrack, TransferTrack) byArtist(String? Function(TransferTrack) artistOf) => (a, b) {
      final names = normalizeKey(artistOf(a) ?? '').compareTo(normalizeKey(artistOf(b) ?? ''));
      return names != 0 ? names : a.nameKey.compareTo(b.nameKey);
    };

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
