import '../../domain/text/normalize.dart';
import '../transfer/transfer_bundle.dart';
import 'song_file.dart';

/// Which songs two devices share, and which only one of them has.
///
/// A song counts as being on a device when its file is there. One that a device
/// knows and has no file of can be received again, and lands on the song it was.
class LibraryComparison {
  const LibraryComparison._(this.pairs, this.onlyHere, this.onlyThere);

  /// Every song of theirs that is known here, as their id and ours -- whether
  /// or not the file is still on both.
  final Map<int, int> pairs;

  /// Ours, that they have no file of.
  final List<TransferTrack> onlyHere;

  /// Theirs, that we have no file of.
  final List<TransferTrack> onlyThere;

  factory LibraryComparison.of(LibrarySnapshot here, LibrarySnapshot there) {
    // The same rungs the importer climbs, surest first: the same audio, then
    // the same file by its name and size.
    final byKey = <String, List<int>>{};
    for (final track in here.bundle.tracks) {
      for (final file in track.files) {
        for (final key in _fileKeys(file)) {
          final held = byKey.putIfAbsent(key, () => []);
          if (!held.contains(track.id)) held.add(track.id);
        }
      }
    }
    // Then the same song in another file: a FLAC here and an MP3 there. Only
    // with the same title, an artist in common and the same length.
    final byTitle = <String, List<TransferTrack>>{};
    for (final track in here.bundle.tracks) {
      byTitle.putIfAbsent(_titleKey(track), () => []).add(track);
    }
    final ourArtists = _artistKeys(here.bundle);
    final theirArtists = _artistKeys(there.bundle);

    // The same audio can be there twice, as on an album and on a best-of. Each
    // goes with the one it looks like, and only else with the first.
    final ourPlaces = _places(here);
    final theirPlaces = _places(there);
    final taken = <int>{};
    List<int>? sameAudio(TransferTrack track) {
      for (final file in track.files) {
        for (final key in _fileKeys(file)) {
          if (byKey[key] case final ids?) return ids;
        }
      }
      return null;
    }

    final twins = <int, int>{};
    for (final sameThing in [
      (TransferTrack theirs, int ours) => theirPlaces(theirs.id).path != null && theirPlaces(theirs.id).path == ourPlaces(ours).path,
      (TransferTrack theirs, int ours) => theirPlaces(theirs.id).name == ourPlaces(ours).name,
      (TransferTrack theirs, int ours) => true,
    ]) {
      for (final track in there.bundle.tracks) {
        if (twins.containsKey(track.id)) continue;
        final ids = sameAudio(track);
        if (ids == null) continue;
        for (final id in ids) {
          if (!taken.contains(id) && sameThing(track, id)) {
            twins[track.id] = id;
            taken.add(id);
            break;
          }
        }
      }
    }

    int? find(TransferTrack track) {
      if (twins[track.id] ?? sameAudio(track)?.first case final id?) return id;
      final artists = theirArtists(track);
      final length = track.durationMs;
      if (artists.isEmpty || length == null) return null;
      final alike = [
        for (final one in byTitle[_titleKey(track)] ?? const <TransferTrack>[])
          if (one.durationMs case final ours? when (ours - length).abs() <= 2000)
            if (ourArtists(one).any(artists.contains)) one,
      ];
      // Two that could be it is not knowing which.
      return alike.length == 1 ? alike.single.id : null;
    }

    final pairs = <int, int>{};
    final onlyThere = <TransferTrack>[];
    final heldThere = <int>{};
    for (final track in there.bundle.tracks) {
      final ours = find(track);
      if (ours != null) pairs[track.id] = ours;
      if (!there.files.containsKey(track.id)) continue;
      if (ours != null) heldThere.add(ours);
      if (ours == null || !here.files.containsKey(ours)) onlyThere.add(track);
    }
    return LibraryComparison._(pairs, [
      for (final track in here.bundle.tracks)
        if (here.files.containsKey(track.id) && !heldThere.contains(track.id)) track,
    ], onlyThere);
  }

  /// Where a song is, and what it is called on which album.
  static ({String? path, String name}) Function(int) _places(LibrarySnapshot of) {
    final albums = {for (final a in of.bundle.albums) a.id: a.nameKey};
    final names = {for (final t in of.bundle.tracks) t.id: '${_titleKey(t)}|${albums[t.albumId] ?? ''}'};
    return (id) => (path: of.files[id]?.relativePath, name: names[id] ?? '');
  }

  static Iterable<String> _fileKeys(TransferFileIdentity file) sync* {
    if (file.contentKey case final key?) yield 'content:$key';
    if (file.quickKey case final key?) yield 'quick:$key';
    // Only for one that was never read closely: two files can share all this and
    // not be the same.
    if ((file.quickKey, file.durationMs) case (null, final length?)) {
      yield 'name:${file.fileName.toLowerCase()}|${file.sizeBytes}|${length ~/ 1000}';
    }
  }

  static String _titleKey(TransferTrack track) => track.nameKey.isEmpty ? normalizeKey(track.title) : track.nameKey;

  static Set<String> Function(TransferTrack) _artistKeys(TransferBundle bundle) {
    final names = {
      for (final artist in bundle.artists)
        artist.id: {artist.nameKey, for (final alias in artist.aliases) normalizeKey(alias.alias)},
    };
    return (track) => {for (final credit in track.credits) ...?names[credit.artistId]}..remove('');
  }
}
