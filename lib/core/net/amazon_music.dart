/// Recognising Amazon Music from a web address.
///
/// Amazon runs a storefront per country and Amazon Music lives on each of them:
/// `music.amazon.com`, `music.amazon.co.uk`, `music.amazon.co.jp`,
/// `music.amazon.com.au`, `music.amazon.de`... No single domain names it, and a
/// suffix match against a fixed list is wrong for whichever country was left
/// off -- which is the country somebody's artist is on. So it is recognised by
/// shape: `music.amazon.` followed by something that looks like a country
/// suffix.
///
/// That is deliberately generous about the suffix and strict about everything
/// else. `music.amazon.com.evil.example` and `music.amazonaws.com` are not
/// Amazon Music, and `notamazon.com` is not Amazon. (A lookalike on some
/// country's own suffix would pass, but all that does is give a link the wrong
/// icon -- a link the person pasted themselves.)
library;

/// A country suffix as Amazon uses them: `com`, `de`, `co.uk`, `com.au`.
const _suffix = r'(?:com|[a-z]{2}|co\.[a-z]{2}|com\.[a-z]{2})';

/// The web player: `music.amazon.<country>`.
final _playerHost = RegExp(r'^music\.amazon\.' + _suffix + r'$');

/// The ordinary store, which also hosts the older web player under `/music`.
final _storeHost = RegExp(r'^(?:www\.)?amazon\.' + _suffix + r'$');

/// Whether [url] is a page of Amazon Music, in any country.
///
/// Artists, albums, tracks and playlists all count: what is being asked is
/// which *site* a link belongs to, the way the other link kinds are.
bool isAmazonMusic(Uri url) {
  final host = url.host.toLowerCase();
  if (_playerHost.hasMatch(host)) return true;

  // The service's own domain, marketing pages and the artists' portal included.
  if (host == 'amazonmusic.com' || host.endsWith('.amazonmusic.com')) {
    return true;
  }

  // `www.amazon.com/music/player/artists/...` -- the player before it had a
  // host of its own, still found in old bookmarks. Only that path: the rest of
  // the store is shopping, and an album's product page is not Amazon Music.
  if (_storeHost.hasMatch(host)) {
    final first = url.pathSegments.isEmpty ? '' : url.pathSegments.first;
    return first.toLowerCase() == 'music';
  }
  return false;
}
