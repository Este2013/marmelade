import '../../domain/text/normalize.dart';
import '../transfer/transfer_bundle.dart';

/// Something another library knows about an artist or an album.
enum SharedField { picture, year, kind, description, names, links }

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

/// An artist or an album that is in both libraries, and what differs.
class SharedEntry {
  const SharedEntry({
    required this.isAlbum,
    required this.ours,
    required this.theirs,
    required this.name,
    required this.by,
    required this.differences,
  });

  final bool isAlbum;
  final int ours;
  final int theirs;

  /// As it is called here, and for an album whose it is.
  final String name;
  final String by;
  final List<SharedDifference> differences;

  String get key => '${isAlbum ? 'album' : 'artist'} $ours';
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
        isAlbum: false,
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
        isAlbum: true,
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
      if (take.isEmpty) continue;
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
