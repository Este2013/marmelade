import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/logging/app_log.dart';
import '../../core/net/amazon_music.dart';
import '../../core/net/web_url.dart';
import '../../l10n/tr.dart';

/// Finds the picture a page shows for itself.
///
/// An artist's links already point at the places their own photo lives -- a
/// Bandcamp page, a SoundCloud profile, a Wikipedia article -- so the picture
/// is usually one fetch away rather than something to go hunting for and save
/// to disk first. This is the same idea as offering a playlist the covers of
/// the tracks already in it: use what the library already knows instead of
/// asking for a file.
///
/// It reads the page's own social-preview tags (`og:image`, then
/// `twitter:image`, then an Apple touch icon) rather than scraping images out
/// of the body. Those tags are the site *telling* you which single image
/// represents this page, which is exactly the question being asked, and it
/// means one small request and one image instead of a crawl.
///
/// Those tags also say what the page *is*, which matters more than it sounds:
/// a link labelled with an artist's name can land on one of their releases,
/// and then the picture on offer is a record sleeve. When that happens and a
/// portrait was wanted, this looks for the artist's own page instead.
///
/// Best effort by design. A site can refuse an unknown client, serve a
/// generic card, or declare no image at all, and none of those is an error
/// worth more than a sentence on screen -- browsing for a file is still right
/// there.
///
/// A favicon is deliberately *not* a fallback: a 16-pixel site mark is not a
/// portrait of anybody, and setting one would look like the feature worked.
/// For the same reason a platform's touch icon is not one either: on a personal
/// site it is often the artist's own mark, but on Amazon Music it is Amazon's --
/// see [_findImageUrl].
class LinkArtworkService {
  LinkArtworkService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _timeout = Duration(seconds: 12);

  /// Cap on the page read. Enough for any real page's `<head>`; the point is
  /// that a wrong URL cannot pull an unbounded stream into memory.
  static const _maxPageBytes = 3 * 1024 * 1024;

  /// Cap on the image itself. Generous -- press photos are large -- while
  /// still refusing something that is clearly not a picture for a header.
  static const _maxImageBytes = 24 * 1024 * 1024;

  /// Identifies itself honestly. Some sites refuse anything they do not
  /// recognise, and pretending to be a browser to get around that is not
  /// something a music player should be doing on its own initiative.
  static const _userAgent = 'marmelade (+https://github.com/Este2013/marmelade)';

  static const _headers = {
    'User-Agent': _userAgent,
    'Accept': 'text/html,application/xhtml+xml',
  };

  /// Tries to fetch the picture [pageUrl] advertises.
  ///
  /// [subject] says what the picture is *for*, which decides what to do when
  /// a link lands somewhere unexpected -- see [_artistPageFor].
  Future<LinkArtwork> fetch(
    String pageUrl, {
    LinkArtworkSubject subject = LinkArtworkSubject.artist,
  }) async {
    final given = webUrl(pageUrl);
    if (given == null || !given.hasScheme || !given.hasAuthority) {
      return LinkArtworkMissing(tr('That link is not a web address.'));
    }
    if (given.scheme != 'http' && given.scheme != 'https') {
      return LinkArtworkMissing(tr('Only web links can be read (not {0}).', [given.scheme]));
    }

    var page = given;
    try {
      final first = await _look(page);
      if (first == null) {
        return LinkArtworkMissing(tr('{0} did not answer.', [page.host]));
      }
      var found = first;

      // Asked for a portrait and handed a sleeve. Bandcamp lets an artist set
      // a featured release as their landing page, so `artist.bandcamp.com`
      // can redirect to `/album/...` -- and that page's picture is the
      // record's cover, which is why the same button gave a photo for one
      // artist and an album cover for the next. The page says which it is, so
      // when it says "album" there is a better page to ask.
      if (subject == LinkArtworkSubject.artist && _isRelease(found.type)) {
        final elsewhere = _artistPageFor(page);
        if (elsewhere != null && elsewhere != page) {
          final better = await _look(elsewhere);
          if (better != null && better.image != null) {
            AppLog.instance.info(
              'a link led to a release, so its artist page was asked instead',
              tag: 'artwork',
              fields: {'was': '$page', 'asked': '$elsewhere'},
            );
            page = elsewhere;
            found = better;
          }
          // A hop that fails leaves the release's own picture in place: it is
          // still a picture of something this artist made, and having it
          // appear beats a button that did nothing.
        }
      }

      final declared = found.image;
      if (declared == null) return LinkArtworkMissing(_noPicture(page));

      // Relative is legal in these tags and common in the wild.
      final image = page.resolve(declared);
      if (image.scheme != 'http' && image.scheme != 'https') {
        return LinkArtworkMissing(tr('{0} pointed at something unreadable.', [page.host]));
      }

      final bytes = await _read(
        image,
        maxBytes: _maxImageBytes,
        headers: const {'User-Agent': _userAgent},
      );
      if (bytes == null || bytes.isEmpty) {
        return LinkArtworkMissing(tr('The picture {0} offered could not be read.', [image.host]));
      }

      AppLog.instance.info('fetched a picture from a link', tag: 'artwork', fields: {
        'page': page.host,
        'image': '$image',
        'bytes': AppLog.formatBytes(bytes.length),
      });
      return LinkArtworkFound(
        bytes: Uint8List.fromList(bytes),
        from: image,
        page: page,
      );
    } catch (error, stack) {
      // A network failure is ordinary here -- offline, DNS, a site that hangs
      // -- so it reports rather than throws. Logged because "it did nothing"
      // is otherwise impossible to look into.
      AppLog.instance.warn(
        'could not fetch a picture from a link',
        tag: 'artwork',
        error: error,
        stack: stack,
        fields: {'url': pageUrl},
      );
      return LinkArtworkMissing(tr('{0} could not be reached.', [page.host]));
    }
  }

  /// Reads at most [maxBytes], refusing anything longer instead of letting a
  /// stream fill memory. Returns null on any non-200 or an overlong body.
  Future<List<int>?> _read(
    Uri uri, {
    required int maxBytes,
    Map<String, String>? headers,
  }) async {
    final request = http.Request('GET', uri);
    if (headers != null) request.headers.addAll(headers);

    final response = await _client.send(request).timeout(_timeout);
    if (response.statusCode != 200) return null;

    final bytes = <int>[];
    // Per-chunk rather than per-request: a site that sends a byte a minute
    // should not hold this open for as long as it likes.
    await for (final chunk in response.stream.timeout(_timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) return null;
    }
    return bytes;
  }

  /// Asks one page what it shows for itself: the picture it declares, and
  /// what it says it *is*. Null when the page did not answer at all.
  Future<({String? image, String? type})?> _look(Uri page) async {
    final body = await _read(page, maxBytes: _maxPageBytes, headers: _headers);
    if (body == null) return null;

    final html = String.fromCharCodes(body);
    final metas = _metaTags(html);
    return (
      image: _findImageUrl(metas, html, touchIcon: !isAmazonMusic(page)),
      type: metas['og:type']?.toLowerCase(),
    );
  }

  /// What to tell somebody when a page declared no picture at all.
  ///
  /// Amazon Music gets its own sentence because it is the one place where
  /// "does not offer a picture" would be misleading: its artist pages are an
  /// empty shell to anything that does not run the page's own JavaScript, which
  /// is what loads the picture afterwards. So the picture exists, is on the page
  /// the person is looking at, and cannot be had from here. What they can do
  /// about it is the useful part.
  static String _noPicture(Uri page) => isAmazonMusic(page)
      ? tr('Amazon Music doesn\'t give this app a page\'s picture. Save it from the page in a browser, then choose Browse for a file.')
      : tr('{0} does not offer a picture.', [page.host]);

  /// Whether a page says it is a record rather than the person who made it.
  ///
  /// `album` and `song` are Bandcamp's own spelling; the `music.` ones are
  /// what the Open Graph vocabulary actually defines and what other sites
  /// send. A playlist counts too -- its picture is not a portrait either.
  static bool _isRelease(String? ogType) => const {
        'album',
        'song',
        'music.album',
        'music.song',
        'music.playlist',
      }.contains(ogType);

  /// Where a site keeps an artist's own page, for when a link turns out to
  /// point at one of their releases instead.
  ///
  /// Only Bandcamp, and only because Bandcamp is where this happens by
  /// default: an artist can set a release as their landing page, so the URL
  /// people copy as "their Bandcamp" quietly redirects to an album. `/music`
  /// is the discography and always describes the artist. Elsewhere, artists
  /// and releases live at paths that cannot be derived from one another, so
  /// this answers nothing rather than guessing wrong.
  static Uri? _artistPageFor(Uri page) {
    final host = page.host.toLowerCase();
    if (host != 'bandcamp.com' && !host.endsWith('.bandcamp.com')) return null;
    if (page.path == '/music') return null;
    return Uri(
      scheme: page.scheme,
      host: page.host,
      port: page.hasPort ? page.port : null,
      path: '/music',
    );
  }

  /// Every `<meta>` a page carries, by `property` or `name`.
  ///
  /// Hand-matched rather than parsed with an HTML library: the app has no
  /// parser dependency, and pulling one in to read a few meta tags out of a
  /// `<head>` is a poor trade. Attributes are read per-tag rather than with
  /// one big pattern, because their order varies by site and a single regex
  /// that assumed `property` before `content` silently missed half of them.
  static Map<String, String> _metaTags(String html) {
    final metas = <String, String>{};
    for (final match in RegExp(r'<meta\s[^>]*>', caseSensitive: false)
        .allMatches(html)) {
      final tag = match.group(0)!;
      final key = _attribute(tag, 'property') ?? _attribute(tag, 'name');
      final content = _attribute(tag, 'content');
      if (key == null || content == null || content.isEmpty) continue;
      metas.putIfAbsent(key.toLowerCase(), () => content);
    }
    return metas;
  }

  /// The image a page declares for itself, in the order worth trusting.
  ///
  /// [touchIcon] says whether an Apple touch icon may stand in when there are
  /// no social-preview tags. It is a sound fallback for a personal site and the
  /// wrong one for a platform, where it is the *platform's* logo: Amazon
  /// Music's artist pages declare nothing else, and with the fallback on, the
  /// picker would set the Amazon smile as an artist's portrait -- a picture
  /// that is not wrong enough to notice until it is on every album.
  static String? _findImageUrl(
    Map<String, String> metas,
    String html, {
    bool touchIcon = true,
  }) {
    for (final key in const [
      'og:image:secure_url',
      'og:image:url',
      'og:image',
      'twitter:image',
      'twitter:image:src',
    ]) {
      final found = metas[key];
      if (found != null) return _unescape(found);
    }

    if (!touchIcon) return null;

    // An Apple touch icon is a real, reasonably large picture chosen by the
    // site, unlike a favicon.
    for (final match in RegExp(r'<link\s[^>]*>', caseSensitive: false)
        .allMatches(html)) {
      final tag = match.group(0)!;
      final rel = _attribute(tag, 'rel')?.toLowerCase() ?? '';
      if (!rel.contains('apple-touch-icon')) continue;
      final href = _attribute(tag, 'href');
      if (href != null && href.isNotEmpty) return _unescape(href);
    }

    return null;
  }

  /// One attribute out of a tag, quoted either way or bare.
  static String? _attribute(String tag, String name) {
    final match = RegExp(
      '$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
      caseSensitive: false,
    ).firstMatch(tag);
    if (match == null) return null;
    return match.group(1) ?? match.group(2) ?? match.group(3);
  }

  /// The handful of entities that actually turn up inside a URL attribute.
  /// `&amp;` between query parameters is the common one and breaks the URL if
  /// left in.
  static String _unescape(String value) => value
      .trim()
      .replaceAll('&amp;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&#x26;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  void dispose() => _client.close();
}

/// What the picture is being fetched for.
///
/// It changes what to do with a page that turns out to be about something
/// else: a sleeve is the wrong answer for an artist and the right one for a
/// release.
enum LinkArtworkSubject { artist, release }

/// What came back from trying a link.
sealed class LinkArtwork {
  const LinkArtwork();
}

/// A picture, and where it came from -- kept so the image row can record its
/// provenance rather than claiming it was chosen by hand.
class LinkArtworkFound extends LinkArtwork {
  const LinkArtworkFound({
    required this.bytes,
    required this.from,
    required this.page,
  });

  final Uint8List bytes;

  /// The image's own address.
  final Uri from;

  /// The page that advertised it.
  final Uri page;

  /// For `images.source_description`, so months later it is obvious where a
  /// picture came from and whether it can be fetched again.
  String describe() => 'from $page ($from)';
}

/// Nothing usable, with a sentence worth showing.
class LinkArtworkMissing extends LinkArtwork {
  const LinkArtworkMissing(this.reason);

  final String reason;
}
