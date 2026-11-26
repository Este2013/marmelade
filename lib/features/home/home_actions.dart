import 'package:flutter/widgets.dart';

import '../../data/db/enums.dart';
import '../../domain/models/home_views.dart';

/// What a home tile can do, handed down from the shell.
///
/// Gathered into one object rather than passed as six separate callbacks
/// because every level of the page needs the whole set: a section passes them
/// to a tile, a tile passes them to the overlay a collection opens, and that
/// overlay passes them to the tiles inside it. Threading six parameters
/// through three levels of recursion is how one of them quietly goes missing.
class HomeActions {
  const HomeActions({
    required this.openAlbum,
    required this.openArtist,
    required this.openCopyright,
    required this.openPlaylist,
    required this.play,
    required this.openCollection,
    required this.openSearch,
    this.editAlbum,
    this.editArtist,
    this.editCopyright,
    this.editTrack,
  });

  final void Function(int albumId) openAlbum;
  final void Function(int artistId) openArtist;
  final void Function(int copyrightId) openCopyright;
  final void Function(int playlistId) openPlaylist;

  /// The editors for the four things that have one.
  ///
  /// Optional, and a missing one means the menu simply does not offer it: a
  /// place that cannot open an editor should not show a button that does
  /// nothing. A playlist has no editor of its own -- it is edited in place,
  /// on its page -- so it needs none of these; see [canEdit].
  final void Function(int albumId)? editAlbum;
  final void Function(int artistId)? editArtist;
  final void Function(int copyrightId)? editCopyright;
  final void Function(int trackId)? editTrack;

  /// Whether [item] has somewhere to be edited.
  ///
  /// Everything does except a collection, which is arranged from its own
  /// panel rather than edited: an album, an artist, a franchise and a song have
  /// an editor, a playlist has its page, and a search has the dialog its rule
  /// was written in. A computed tile counts too -- its album is a real album,
  /// and editing it is editing the library, not the page.
  bool canEdit(HomeItemView item) {
    if (item.kind == HomeItemKind.collection) return false;
    if (item.kind == HomeItemKind.query) return true;
    if (item.refId == null) return false;
    return switch (item.kind) {
      HomeItemKind.album => editAlbum != null,
      HomeItemKind.artist => editArtist != null,
      HomeItemKind.copyright => editCopyright != null,
      HomeItemKind.track => editTrack != null,
      _ => true,
    };
  }

  /// Opens the editor for an album, artist, franchise or song, or the page a
  /// playlist is edited on. A search is edited with a dialog, which needs a
  /// context this object does not have, so it is not handled here -- see
  /// `editHomeSearch`.
  void edit(HomeItemView item) {
    final id = item.refId;
    if (id == null) return;
    switch (item.kind) {
      case HomeItemKind.album:
        editAlbum?.call(id);
      case HomeItemKind.artist:
        editArtist?.call(id);
      case HomeItemKind.copyright:
        editCopyright?.call(id);
      case HomeItemKind.track:
        editTrack?.call(id);
      case HomeItemKind.playlist:
        openPlaylist(id);
      case HomeItemKind.collection:
      case HomeItemKind.query:
        break;
    }
  }

  /// Queues and plays everything inside an item, whatever it is.
  final void Function(HomeItemView item) play;

  /// Expands a collection, from the tile the gesture started on.
  ///
  /// The context is the tile's own, so the animation can work out where on
  /// screen to grow from.
  final void Function(BuildContext from, HomeItemView collection) openCollection;

  /// Expands a search that is a tile into a panel of what it finds, from the
  /// tile the gesture started on -- the same growth a collection has, because
  /// to the person clicking it a search tile is the same kind of thing: a tile
  /// that opens into more tiles.
  final void Function(BuildContext from, HomeItemView search) openSearch;

  /// The same actions with some of the destinations swapped.
  ///
  /// What the collection panel uses to send albums, artists, franchises and
  /// playlists to a panel on top instead of to the page behind it -- the page
  /// being exactly where they would land underneath the collection still open.
  HomeActions copyWith({
    void Function(int albumId)? openAlbum,
    void Function(int artistId)? openArtist,
    void Function(int copyrightId)? openCopyright,
    void Function(int playlistId)? openPlaylist,
    void Function(int albumId)? editAlbum,
    void Function(int artistId)? editArtist,
    void Function(int copyrightId)? editCopyright,
    void Function(int trackId)? editTrack,
  }) =>
      HomeActions(
        openAlbum: openAlbum ?? this.openAlbum,
        openArtist: openArtist ?? this.openArtist,
        openCopyright: openCopyright ?? this.openCopyright,
        openPlaylist: openPlaylist ?? this.openPlaylist,
        play: play,
        openCollection: openCollection,
        openSearch: openSearch,
        editAlbum: editAlbum ?? this.editAlbum,
        editArtist: editArtist ?? this.editArtist,
        editCopyright: editCopyright ?? this.editCopyright,
        editTrack: editTrack ?? this.editTrack,
      );

  /// Routes an item to whichever of the above it belongs to.
  ///
  /// A search opens into what it finds, as a collection opens into what it
  /// holds. A song has no page of its own to open -- clicking it *is* playing
  /// it.
  void open(BuildContext context, HomeItemView item) {
    switch (item.kind) {
      case HomeItemKind.album:
        if (item.refId != null) openAlbum(item.refId!);
      case HomeItemKind.artist:
        if (item.refId != null) openArtist(item.refId!);
      case HomeItemKind.copyright:
        if (item.refId != null) openCopyright(item.refId!);
      case HomeItemKind.playlist:
        if (item.refId != null) openPlaylist(item.refId!);
      case HomeItemKind.collection:
        openCollection(context, item);
      case HomeItemKind.query:
        openSearch(context, item);
      case HomeItemKind.track:
        play(item);
    }
  }
}
