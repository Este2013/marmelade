import 'dart:io';
import 'dart:typed_data';

import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/services/art/art_store.dart';

/// One picture an editor asked to have stored.
///
/// Either a whole [file], as it was chosen, or [bytes] -- the part somebody kept
/// of a picture, or a picture fetched from a page -- with the [source] the image
/// row would have been given.
typedef StoredPicture = ({
  String owner,
  int id,
  File? file,
  Uint8List? bytes,
  String? source,
});

/// An [EditRepository] that records which picture it was asked to store and
/// stores nothing.
///
/// What the real setters do is covered against a real schema in
/// test/data/edit_repository_test.dart. What the screens that choose pictures
/// have to get right is that each of them asks for the *right* one -- the file
/// or the cut, for the right kind of thing, with the right source -- and that is
/// all this lets a test see. Real disk I/O does not complete inside a widget
/// test body, which is the other reason it is faked.
class RecordingPictures extends EditRepository {
  RecordingPictures(MarmeladeDatabase db)
      : super(
          db: db,
          searchIndexer: SearchIndexer(db),
          artStore: ArtStore(Directory.systemTemp),
        );

  /// Everything asked for, in order.
  final stored = <StoredPicture>[];

  /// Every picture asked to be taken off, as the kind of thing and which one.
  final cleared = <({String owner, int id})>[];

  /// What each store reports: false is "that could not be read as an image".
  bool accept = true;

  Future<bool> _file(String owner, int id, File file) async {
    stored.add((owner: owner, id: id, file: file, bytes: null, source: null));
    return accept;
  }

  Future<bool> _bytes(String owner, int id, Uint8List bytes, String source) async {
    stored.add((owner: owner, id: id, file: null, bytes: bytes, source: source));
    return accept;
  }

  @override
  Future<bool> setArtistPicture(int artistId, File file) =>
      _file('artist', artistId, file);

  @override
  Future<bool> setAlbumPicture(int albumId, File file) =>
      _file('album', albumId, file);

  @override
  Future<bool> setTrackPicture(int trackId, File file) =>
      _file('track', trackId, file);

  @override
  Future<bool> setPlaylistPicture(int playlistId, File file) =>
      _file('playlist', playlistId, file);

  @override
  Future<bool> setCopyrightPicture(int copyrightId, File file) =>
      _file('copyright', copyrightId, file);

  @override
  Future<bool> setArtistPictureFromBytes(int artistId, Uint8List bytes,
          {required String source}) =>
      _bytes('artist', artistId, bytes, source);

  @override
  Future<bool> setAlbumPictureFromBytes(int albumId, Uint8List bytes,
          {required String source}) =>
      _bytes('album', albumId, bytes, source);

  @override
  Future<bool> setTrackPictureFromBytes(int trackId, Uint8List bytes,
          {required String source}) =>
      _bytes('track', trackId, bytes, source);

  @override
  Future<bool> setPlaylistPictureFromBytes(int playlistId, Uint8List bytes,
          {required String source}) =>
      _bytes('playlist', playlistId, bytes, source);

  @override
  Future<bool> setCopyrightPictureFromBytes(int copyrightId, Uint8List bytes,
          {required String source}) =>
      _bytes('copyright', copyrightId, bytes, source);

  @override
  Future<void> clearArtistPicture(int artistId) async =>
      cleared.add((owner: 'artist', id: artistId));

  @override
  Future<void> clearAlbumPicture(int albumId) async =>
      cleared.add((owner: 'album', id: albumId));

  @override
  Future<void> clearTrackPicture(int trackId) async =>
      cleared.add((owner: 'track', id: trackId));

  @override
  Future<void> clearPlaylistPicture(int playlistId) async =>
      cleared.add((owner: 'playlist', id: playlistId));

  @override
  Future<void> clearCopyrightPicture(int copyrightId) async =>
      cleared.add((owner: 'copyright', id: copyrightId));
}
