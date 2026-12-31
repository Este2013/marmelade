import '../../domain/text/normalize.dart';
import '../transfer/transfer_bundle.dart';
import 'bundle_subset.dart';
import 'incoming_songs.dart' show Settles;

/// Something another library knows about a song, an artist or an album.
enum SharedField { picture, title, artists, album, number, year, kind, description, names, links, lyrics, notes }

enum SharedKind { song, album, artist }

/// One thing the other library says that this one does not.
class SharedDifference {
  const SharedDifference(this.field, {this.ours, required this.theirs, this.count = 0});

  final SharedField field;

  /// What is here. Null when there is nothing, and taking theirs replaces
  /// nothing. For a picture these are sha256 names.
  final String? ours;
  final String theirs;

  /// How many names or links are new. Those are added, never replaced.
  final int count;

  bool get replaces => ours != null;
}

/// A song, an artist or an album that is in both libraries, and what differs.
class SharedEntry {
  const SharedEntry({
    required this.kind,
    required this.ours,
    required this.theirs,
    required this.name,
    required this.by,
    required this.differences,
  });

  final SharedKind kind;
  bool get isAlbum => kind == SharedKind.album;
  final int ours;
  final int theirs;

  /// As it is called here, and for an album whose it is.
  final String name;
  final String by;
  final List<SharedDifference> differences;

  String get key => '${kind.name} $ours';

  /// The same, as the other device sees it. Without [differences], which are
  /// about this one.
  SharedEntry get swapped =>
      SharedEntry(kind: kind, ours: theirs, theirs: ours, name: name, by: by, differences: const []);
}

/// The artists and albums two people both have, for one of them to take what
/// they want from the other.
///
/// Only what is a fact about the artist or the album. Hearts, tags and notes
/// are somebody's own, and are neither shown nor taken.
abstract final class SharedCatalog {
  static List<SharedEntry> of(TransferBundle here, TransferBundle there) => [
        ..._artists(here, there),
        ..._albums(here, there),
      ]..sort((a, b) => normalizeKey(a.name).compareTo(normalizeKey(b.name)));

  /// What two devices of the same person say differently about the songs, albums
  /// and artists on both. Only where each says something: a blank is no opinion,
  /// and is filled without asking. [pairs] is their song to ours.
  static List<SharedEntry> conflicts(TransferBundle here, TransferBundle there, Map<int, int> pairs) {
    SharedEntry? opposed(SharedEntry entry) {
      final both = [for (final d in entry.differences) if (d.replaces) d];
      return both.isEmpty
          ? null
          : SharedEntry(
              kind: entry.kind,
              ours: entry.ours,
              theirs: entry.theirs,
              name: entry.name,
              by: entry.by,
              differences: both,
            );
    }

    return [
      for (final entry in [..._songs(here, there, pairs), ...of(here, there)]) ?opposed(entry),
    ];
  }

  static List<SharedEntry> _songs(TransferBundle here, TransferBundle there, Map<int, int> pairs) {
    final pictures = _Pictures(here, there);
    final ours = {for (final t in here.tracks) t.id: t};
    final ourArtists = {for (final a in here.artists) a.id: a.name};
    final theirArtists = {for (final a in there.artists) a.id: a.name};
    final ourAlbums = {for (final a in here.albums) a.id: a.title};
    final theirAlbums = {for (final a in there.albums) a.id: a.title};
    // An artist can go by another name there, and is still the same one.
    final artistOf = {for (final (ours, theirs) in _artistPairs(here, there)) theirs.id: ours.id};

    SharedDifference? artists(TransferTrack mine, TransferTrack other) {
      final a = {for (final c in mine.credits) c.artistId};
      final b = {for (final c in other.credits) artistOf[c.artistId] ?? -c.artistId};
      if (b.isEmpty || (a.length == b.length && a.containsAll(b))) return null;
      String names(TransferTrack track, Map<int, String> of) =>
          {for (final c in track.credits) ?of[c.artistId]}.join(', ');
      return _text(SharedField.artists, names(mine, ourArtists), names(other, theirArtists));
    }

    SharedDifference? album(String? mine, String? other) =>
        normalizeKey(mine ?? '') == normalizeKey(other ?? '') ? null : _text(SharedField.album, mine, other);

    SharedDifference? lyrics(TransferTrack mine, TransferTrack other) {
      final known = {for (final l in mine.lyrics) l.language ?? '': l.content.trim()};
      for (final l in other.lyrics) {
        final text = known[l.language ?? ''];
        if (text == null) continue;
        if (_text(SharedField.lyrics, text, l.content) case final difference? when difference.replaces) return difference;
      }
      return null;
    }

    String? number(TransferTrack track) => switch ((track.discNo, track.trackNo)) {
          (_, null) => null,
          (null || 1, final n?) => '$n',
          (final disc?, final n?) => '$disc-$n',
        };

    final seen = <int>{};
    final entries = <SharedEntry>[];
    for (final other in there.tracks) {
      final mine = ours[pairs[other.id]];
      if (mine == null || !seen.add(mine.id)) continue;
      final differences = [
        ?_text(SharedField.title, mine.title, other.title),
        ?artists(mine, other),
        ?album(ourAlbums[mine.albumId], theirAlbums[other.albumId]),
        ?_text(SharedField.number, number(mine), number(other)),
        ?_text(SharedField.year, mine.releaseYear?.toString(), other.releaseYear?.toString()),
        ?pictures.difference(mine.imageId, other.imageId),
        ?lyrics(mine, other),
        ?_text(SharedField.notes, mine.notes, other.notes),
      ];
      if (differences.isEmpty) continue;
      entries.add(SharedEntry(
        kind: SharedKind.song,
        ours: mine.id,
        theirs: other.id,
        name: mine.title,
        by: {for (final c in mine.credits) if (c.role == 'mainArtist') ?ourArtists[c.artistId]}.join(', '),
        differences: differences,
      ));
    }
    return entries..sort((a, b) => normalizeKey(a.name).compareTo(normalizeKey(b.name)));
  }

  /// A bundle with only what was picked of the songs, to be taken over what the
  /// device that [here] is of says. Its songs have the ids they have on that
  /// device, see [Settles.songs].
  static TransferBundle takingSongs(
    TransferBundle here,
    TransferBundle there,
    Map<SharedEntry, Set<SharedField>> picked,
  ) {
    final ours = {for (final t in here.tracks) t.id: t};
    final theirs = {for (final t in there.tracks) t.id: t};
    final tracks = <TransferTrack>[];
    for (final MapEntry(key: entry, value: take) in picked.entries) {
      final mine = ours[entry.ours];
      final other = theirs[entry.theirs];
      if (entry.kind != SharedKind.song || take.isEmpty || mine == null || other == null) continue;
      T? taken<T>(SharedField field, T? value) => take.contains(field) ? value : null;
      final title = taken(SharedField.title, other.title) ?? mine.title;
      tracks.add(TransferTrack(
        id: mine.id,
        title: title,
        nameKey: normalizeKey(title),
        albumId: taken(SharedField.album, other.albumId),
        trackNo: taken(SharedField.number, other.trackNo),
        // One without a disc is on the first, which has to be said to change it.
        discNo: taken(SharedField.number, other.discNo ?? (other.trackNo == null ? null : 1)),
        releaseYear: taken(SharedField.year, other.releaseYear),
        notes: taken(SharedField.notes, other.notes),
        imageId: taken(SharedField.picture, other.imageId),
        credits: taken(SharedField.artists, other.credits) ?? const [],
        lyrics: taken(SharedField.lyrics, other.lyrics) ?? const [],
      ));
    }
    // With the artists and albums these are by and on, which may be new here.
    return bundleFor(
      TransferBundle(
        origin: there.origin,
        exportedAt: there.exportedAt,
        tracks: tracks,
        artists: there.artists,
        albums: there.albums,
        tagCategories: there.tagCategories,
        tags: there.tags,
        copyrights: there.copyrights,
        images: there.images,
      ),
      {for (final t in tracks) t.id},
    );
  }

  static Iterable<SharedEntry> _artists(TransferBundle here, TransferBundle there) sync* {
    final pictures = _Pictures(here, there);
    for (final (ours, theirs) in _artistPairs(here, there)) {
      final differences = [
        ?pictures.difference(ours.imageId, theirs.imageId),
        ?_kind(ours.kind, theirs.kind),
        ?_text(SharedField.description, ours.description, theirs.description),
        ?_names([ours.name, for (final a in ours.aliases) a.alias], theirs.aliases),
        ?_links(ours.links, theirs.links),
      ];
      if (differences.isEmpty) continue;
      yield SharedEntry(
        kind: SharedKind.artist,
        ours: ours.id,
        theirs: theirs.id,
        name: ours.name,
        by: '',
        differences: differences,
      );
    }
  }

  static Iterable<SharedEntry> _albums(TransferBundle here, TransferBundle there) sync* {
    final pictures = _Pictures(here, there);
    final names = {for (final a in here.artists) a.id: a.name};
    final artistOf = {for (final (ours, theirs) in _artistPairs(here, there)) theirs.id: ours.id};
    String key(String name, int? artist) => '$name|${artist ?? ''}';

    final ours = _unique(here.albums, (a) => key(a.nameKey, a.albumArtistId));
    final theirs = _unique(
      // One whose artist is not here cannot be the same album.
      there.albums.where((a) => a.albumArtistId == null || artistOf.containsKey(a.albumArtistId)),
      (a) => key(a.nameKey, artistOf[a.albumArtistId]),
    );
    for (final MapEntry(key: name, value: album) in ours.entries) {
      final other = theirs[name];
      if (other == null || album.nameKey.isEmpty) continue;
      final differences = [
        ?pictures.difference(album.imageId, other.imageId),
        ?_text(SharedField.year, album.releaseYear?.toString(), other.releaseYear?.toString()),
        ?_kind(album.kind, other.kind),
        ?_text(SharedField.description, album.description, other.description),
        ?_names([album.title, for (final a in album.aliases) a.alias], other.aliases),
      ];
      if (differences.isEmpty) continue;
      yield SharedEntry(
        kind: SharedKind.album,
        ours: album.id,
        theirs: other.id,
        name: album.title,
        by: names[album.albumArtistId] ?? '',
        differences: differences,
      );
    }
  }

  /// By name, and else by another name of theirs or ours. Two that share one are
  /// left out: which is which is not known.
  static List<(TransferArtist, TransferArtist)> _artistPairs(TransferBundle here, TransferBundle there) {
    String key(TransferArtist a) => '${a.nameKey}|${a.disambiguation ?? ''}';
    final ours = _unique(here.artists.where((a) => a.nameKey.isNotEmpty), key);
    final theirs = _unique(there.artists.where((a) => a.nameKey.isNotEmpty), key);
    final pairs = <(TransferArtist, TransferArtist)>[];
    final paired = <int>{};
    final left = <TransferArtist>[];
    for (final MapEntry(:key, value: artist) in theirs.entries) {
      if (ours[key] case final same?) {
        pairs.add((same, artist));
        paired.add(same.id);
      } else {
        left.add(artist);
      }
    }

    final byAnyName = <String, Set<TransferArtist>>{};
    for (final artist in here.artists) {
      if (paired.contains(artist.id)) continue;
      for (final name in _namesOf(artist)) {
        byAnyName.putIfAbsent(name, () => {}).add(artist);
      }
    }
    for (final artist in left) {
      final found = {for (final name in _namesOf(artist)) ...?byAnyName[name]};
      if (found.length == 1 && paired.add(found.single.id)) pairs.add((found.single, artist));
    }
    return pairs;
  }

  static Set<String> _namesOf(TransferArtist artist) =>
      {artist.nameKey, for (final alias in artist.aliases) normalizeKey(alias.alias)}..remove('');

  static Map<String, T> _unique<T>(Iterable<T> all, String Function(T) key) {
    final found = <String, T>{};
    final twice = <String>{};
    for (final one in all) {
      final name = key(one);
      if (found.containsKey(name)) twice.add(name);
      found[name] = one;
    }
    twice.forEach(found.remove);
    return found;
  }

  static SharedDifference? _text(SharedField field, String? ours, String? theirs) {
    final mine = ours?.trim() ?? '';
    final other = theirs?.trim() ?? '';
    if (other.isEmpty || mine == other) return null;
    return SharedDifference(field, ours: mine.isEmpty ? null : mine, theirs: other);
  }

  static SharedDifference? _kind(String ours, String theirs) => _text(
        SharedField.kind,
        ours == 'unknown' ? null : ours,
        theirs == 'unknown' ? null : theirs,
      );

  static SharedDifference? _names(List<String> ours, List<TransferAlias> theirs) {
    final known = {for (final name in ours) normalizeKey(name)};
    final fresh = [
      for (final alias in theirs)
        if (known.add(normalizeKey(alias.alias))) alias.alias,
    ];
    return fresh.isEmpty ? null : SharedDifference(SharedField.names, theirs: fresh.join(', '), count: fresh.length);
  }

  static SharedDifference? _links(List<TransferLink> ours, List<TransferLink> theirs) {
    final known = {for (final link in ours) link.url.trim().toLowerCase()};
    final fresh = [
      for (final link in theirs)
        if (known.add(link.url.trim().toLowerCase())) link.url,
    ];
    return fresh.isEmpty ? null : SharedDifference(SharedField.links, theirs: fresh.join('\n'), count: fresh.length);
  }

  /// A bundle with only what was picked, to be taken over what is here.
  ///
  /// Everything that says which artist or album it is, and every yes or no, is
  /// this library's own, so nothing else changes with it.
  static TransferBundle taking(
    TransferBundle here,
    TransferBundle there,
    Map<SharedEntry, Set<SharedField>> picked,
  ) {
    final ourArtists = {for (final a in here.artists) a.id: a};
    final theirArtists = {for (final a in there.artists) a.id: a};
    final ourAlbums = {for (final a in here.albums) a.id: a};
    final theirAlbums = {for (final a in there.albums) a.id: a};
    final artists = <int, TransferArtist>{};
    final images = <int>{};

    TransferArtist artist(int id, [TransferArtist? theirs, Set<SharedField> take = const {}]) {
      final ours = ourArtists[id]!;
      T? taken<T>(SharedField field, T? value) => take.contains(field) ? value : null;
      final image = taken(SharedField.picture, theirs?.imageId);
      if (image != null) images.add(image);
      return TransferArtist(
        id: ours.id,
        name: ours.name,
        nameKey: ours.nameKey,
        disambiguation: ours.disambiguation,
        kind: taken(SharedField.kind, theirs?.kind) ?? ours.kind,
        description: taken(SharedField.description, theirs?.description),
        neverSplit: ours.neverSplit,
        isVerified: ours.isVerified,
        isFavorite: ours.isFavorite,
        isHidden: ours.isHidden,
        imageId: image,
        aliases: taken(SharedField.names, theirs?.aliases) ?? const [],
        links: taken(SharedField.links, theirs?.links) ?? const [],
      );
    }

    final albums = <TransferAlbum>[];
    for (final MapEntry(key: entry, value: take) in picked.entries) {
      if (take.isEmpty || entry.kind == SharedKind.song) continue;
      if (!entry.isAlbum) {
        artists[entry.ours] = artist(entry.ours, theirArtists[entry.theirs], take);
        continue;
      }
      final ours = ourAlbums[entry.ours]!;
      final theirs = theirAlbums[entry.theirs]!;
      T? taken<T>(SharedField field, T? value) => take.contains(field) ? value : null;
      final image = taken(SharedField.picture, theirs.imageId);
      if (image != null) images.add(image);
      albums.add(TransferAlbum(
        id: ours.id,
        title: ours.title,
        nameKey: ours.nameKey,
        kind: taken(SharedField.kind, theirs.kind) ?? ours.kind,
        releaseYear: taken(SharedField.year, theirs.releaseYear) ?? ours.releaseYear,
        albumArtistId: ours.albumArtistId,
        isVariousArtists: ours.isVariousArtists,
        description: taken(SharedField.description, theirs.description),
        isVerified: ours.isVerified,
        isFavorite: ours.isFavorite,
        imageId: image,
        aliases: taken(SharedField.names, theirs.aliases) ?? const [],
      ));
    }
    // An album is found by whose it is.
    for (final album in albums) {
      if (album.albumArtistId case final id? when ourArtists.containsKey(id)) {
        artists.putIfAbsent(id, () => artist(id));
      }
    }
    return TransferBundle(
      origin: there.origin,
      exportedAt: there.exportedAt,
      artists: artists.values.toList(),
      albums: albums,
      images: [
        for (final image in there.images)
          if (images.contains(image.id)) image,
      ],
    );
  }
}

class _Pictures {
  _Pictures(TransferBundle here, TransferBundle there)
      : _ours = {for (final i in here.images) i.id: i.sha256},
        _theirs = {for (final i in there.images) i.id: i.sha256};

  final Map<int, String> _ours;
  final Map<int, String> _theirs;

  SharedDifference? difference(int? ours, int? theirs) =>
      SharedCatalog._text(SharedField.picture, _ours[ours], _theirs[theirs]);
}
