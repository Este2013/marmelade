import '../transfer/transfer_bundle.dart';

/// The part of [bundle] that has to do with [trackIds]: the songs, and only the
/// artists, albums, tags, franchises, playlists and pictures they need.
///
/// Sending the rest too would fill a phone with artists and albums it has no
/// song of.
///
/// Without [personal], what somebody made of the songs stays behind: hearts,
/// ratings, notes, play counts, hidden artists and playlists. That is for a
/// device that belongs to somebody else.
///
/// A franchise goes with its name, picture and other titles, and with what
/// belongs to it. Its parts, its maps and song versions do not: the released
/// app does not show them yet.
TransferBundle bundleFor(TransferBundle bundle, Set<int> trackIds, {bool personal = true}) {
  final tracks = [
    for (final t in bundle.tracks)
      if (trackIds.contains(t.id)) t,
  ];
  final held = {for (final t in tracks) t.id};
  final albumIds = {for (final t in tracks) ?t.albumId};
  final albums = [
    for (final a in bundle.albums)
      if (albumIds.contains(a.id)) a,
  ];

  final allArtists = {for (final a in bundle.artists) a.id: a};
  final artistIds = <int>{
    for (final t in tracks) ...[for (final c in t.credits) c.artistId, ...t.subjects],
    for (final a in albums) ...[?a.albumArtistId, for (final c in a.credits) c.artistId],
  };
  // A character is shown with who voices them, so they come along.
  for (final id in [...artistIds]) {
    artistIds.addAll(allArtists[id]?.voices ?? const []);
  }
  final artists = [
    for (final a in bundle.artists)
      if (artistIds.contains(a.id)) a,
  ];

  final copyrightIds = {
    for (final t in tracks) ?t.copyrightId,
    for (final a in albums) ?a.copyrightId,
    for (final a in artists) ?a.copyrightId,
  };
  final copyrights = [
    for (final c in bundle.copyrights)
      if (copyrightIds.contains(c.id)) _change(c.toJson(), TransferCopyright.fromJson, {'parts': null}),
  ];

  final playlists = personal ? _playlists(bundle.playlists, held) : const <TransferPlaylist>[];

  final allTags = {for (final t in bundle.tags) t.id: t};
  final tagIds = <int>{};
  void keepTag(int? id) {
    while (id != null && allTags.containsKey(id) && tagIds.add(id)) {
      id = allTags[id]!.parentTagId;
    }
  }

  for (final id in [
    for (final t in tracks) ...t.tagIds,
    for (final a in albums) ...a.tagIds,
    for (final a in artists) ...a.tagIds,
    for (final p in playlists) ...p.tagIds,
  ]) {
    keepTag(id);
  }
  final tags = [
    for (final t in bundle.tags)
      if (tagIds.contains(t.id)) personal ? t : _change(t.toJson(), TransferTag.fromJson, {'isFavorite': null}),
  ];
  final categoryIds = {for (final t in tags) ?t.categoryId};

  final imageIds = {
    for (final t in tracks) ?t.imageId,
    for (final a in albums) ?a.imageId,
    for (final a in artists) ?a.imageId,
    for (final t in tags) ?t.imageId,
    for (final p in playlists) ?p.imageId,
    for (final c in copyrights) ?c.imageId,
  };

  const mine = <String, Object?>{'isFavorite': null, 'isHidden': null};
  return TransferBundle(
    origin: bundle.origin,
    exportedAt: bundle.exportedAt,
    tracks: personal
        ? tracks
        : [
            for (final t in tracks)
              _change(t.toJson(), TransferTrack.fromJson, {
                ...mine,
                'rating': null,
                'notes': null,
                'playCount': null,
                'skipCount': null,
                'lastPlayedAt': null,
              }),
          ],
    albums: personal ? albums : [for (final a in albums) _change(a.toJson(), TransferAlbum.fromJson, mine)],
    artists: personal ? artists : [for (final a in artists) _change(a.toJson(), TransferArtist.fromJson, mine)],
    tagCategories: [
      for (final c in bundle.tagCategories)
        if (categoryIds.contains(c.id)) c,
    ],
    tags: tags,
    copyrights: copyrights,
    playlists: playlists,
    images: [
      for (final i in bundle.images)
        if (imageIds.contains(i.id)) i,
    ],
    // How a name is split is about the names, and these are only the ones
    // whose artists are all here.
    splitRules: personal
        ? [
            for (final r in bundle.splitRules)
              if (r.parts.every((c) => artistIds.contains(c.artistId))) r,
          ]
        : const [],
    separators: personal ? bundle.separators : const [],
  );
}

/// The playlists with one of these songs in them, and the ones those sit in.
List<TransferPlaylist> _playlists(List<TransferPlaylist> all, Set<int> tracks) {
  final byId = {for (final p in all) p.id: p};
  final kept = <int>{};
  for (final playlist in all) {
    if (!playlist.items.any((i) => !i.isExclusion && tracks.contains(i.trackId))) continue;
    for (int? id = playlist.id; id != null && byId.containsKey(id) && kept.add(id);) {
      id = byId[id]!.parentId;
    }
  }
  return [
    for (final p in all)
      if (kept.contains(p.id))
        _change(p.toJson(), TransferPlaylist.fromJson, {
          'items': [
            for (final i in p.items)
              if (i.trackId == null ? kept.contains(i.childPlaylistId) : tracks.contains(i.trackId)) i.toJson(),
          ],
          // An order is taken whole or not at all, so half of one would be in
          // the way of the rest.
          if (!p.trackOrder.every((o) => tracks.contains(o.trackId))) 'trackOrder': null,
        }),
  ];
}

T _change<T>(Map<String, Object?> json, T Function(Map<String, Object?>) read, Map<String, Object?> changes) =>
    read({...json, ...changes});
