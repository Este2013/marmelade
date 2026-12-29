import 'link_artwork_service.dart';
import 'picture_fetcher.dart';
import 'square_picture.dart';
import '../../l10n/tr.dart';

export 'link_artwork_service.dart' show LinkArtworkSubject;
export 'picture_fetcher.dart' show PictureFetchError;
export 'square_picture.dart' show PictureCrop, SquarePicture, SquareShaping, keptPicture;

/// A picture fetched for an app's change, made square, and where it came
/// from.
typedef RemotePicture = ({SquarePicture picture, Uri from, Uri page});

/// Fetches a picture from a web address ([PictureFetcher], guarded) and makes
/// it square without asking ([squarePicture]).
class RemotePictures {
  RemotePictures({PictureFetcher? fetcher}) : _fetcher = fetcher ?? PictureFetcher();

  final PictureFetcher _fetcher;

  /// Throws [PictureFetchError] with a sentence to show.
  ///
  /// With [keepShape], the picture is kept as it came rather than made square:
  /// a place's, shown wide.
  Future<RemotePicture> fetch(
    String url, {
    PictureCrop? crop,
    LinkArtworkSubject subject = LinkArtworkSubject.artist,
    bool keepShape = false,
  }) async {
    final found = await _fetcher.fetch(url, subject: subject);
    final square = keepShape ? await keptPicture(found.bytes) : await squarePicture(found.bytes, crop: crop);
    if (square == null) {
      throw PictureFetchError(tr('What {0} sent is not a picture this app can read.', [found.from.host]));
    }
    return (picture: square, from: found.from, page: found.page);
  }

  void close() => _fetcher.close();
}
