import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/logging/app_log.dart';
import '../../core/net/web_url.dart';

/// Fetches the small icon a website shows in a browser tab.
///
/// Only for links of the plain "Website" kind. Every other kind is a known
/// site whose mark is bundled with the app, and "Other" is the shrug case:
/// somebody chose not to call it a website, so nothing is fetched for it.
///
/// This is not [LinkArtworkService]. That one looks for the picture a page
/// shows *for itself* -- a portrait-sized `og:image` -- and refuses a favicon
/// on purpose; this one wants exactly the favicon, because what it draws is a
/// 22-pixel badge that should look like the tab the person remembers.
///
/// It reads the page's `<link rel="icon">` declarations, as a browser does,
/// and falls back to `/favicon.ico` at the site's root. SVG icons are passed
/// over: the app has no SVG decoder, and a raster one is nearly always
/// declared beside it. Same honest user agent and size caps as the artwork
/// fetcher, and the same attitude to failure: no icon is an ordinary
/// outcome, answered by drawing the generic globe instead.
class FaviconService {
  FaviconService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _timeout = Duration(seconds: 10);

  /// Enough for any real page's `<head>`, which is where the icons are.
  static const _maxPageBytes = 2 * 1024 * 1024;

  /// A favicon is kilobytes. Anything this large is not one.
  static const _maxIconBytes = 1024 * 1024;

  static const _userAgent =
      'marmelade (+https://github.com/Este2013/marmelade)';

  /// The icon for the page at [pageUrl], or null when there is none to be
  /// had. Never throws.
  Future<Uint8List?> fetch(String pageUrl) async {
    final page = webUrl(pageUrl.trim());
    if (page == null ||
        page.host.isEmpty ||
        (page.scheme != 'http' && page.scheme != 'https')) {
      return null;
    }

    try {
      final html = await _read(
        page,
        maxBytes: _maxPageBytes,
        accept: 'text/html,application/xhtml+xml',
      );
      final candidates = [
        if (html != null) ...iconCandidates(String.fromCharCodes(html)),
        '/favicon.ico',
      ];

      for (final href in candidates) {
        final bytes = await _icon(page, href);
        if (bytes != null) return bytes;
      }
      return null;
    } catch (error) {
      // Offline, DNS, a site that hangs: all ordinary for a badge, and the
      // globe already says "a website". Logged at info so it does not read
      // as something that went wrong with the app.
      AppLog.instance.info(
        'no favicon for a website link',
        tag: 'links',
        fields: {'host': page.host, 'error': '$error'},
      );
      return null;
    }
  }

  /// One candidate's bytes, if they are a picture the app can draw.
  Future<Uint8List?> _icon(Uri page, String href) async {
    final Uri target;
    try {
      target = page.resolve(href);
    } on FormatException {
      return null;
    }

    if (target.scheme == 'data') {
      final data = target.data;
      if (data == null || data.mimeType.contains('svg')) return null;
      final bytes = data.contentAsBytes();
      return looksLikeRaster(bytes) ? bytes : null;
    }
    if (target.scheme != 'http' && target.scheme != 'https') return null;

    final bytes = await _read(
      target,
      maxBytes: _maxIconBytes,
      accept: 'image/*',
    );
    if (bytes == null || !looksLikeRaster(bytes)) return null;
    return bytes;
  }

  /// At most [maxBytes], or null on a non-200 or a longer body.
  Future<Uint8List?> _read(
    Uri uri, {
    required int maxBytes,
    required String accept,
  }) async {
    final request = http.Request('GET', uri)
      ..headers.addAll({'User-Agent': _userAgent, 'Accept': accept});
    final response = await _client.send(request).timeout(_timeout);
    if (response.statusCode != 200) {
      // Drained, so the connection is not left holding a body nobody reads.
      await response.stream.drain<void>().catchError((_) {});
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_timeout)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) return null;
    }
    return bytes.takeBytes();
  }

  /// The icons a page declares, best first.
  ///
  /// `rel="icon"` (and the old `shortcut icon`) come first, largest declared
  /// size first, because that is what the browser tab shows and so what the
  /// person will recognise. An Apple touch icon comes after them: larger and
  /// sharper, but often a different design, padded onto a coloured square.
  /// SVG is left out, as the app cannot draw it.
  static List<String> iconCandidates(String html) {
    final icons = <({String href, int size})>[];
    final touch = <String>[];

    for (final match in RegExp(
      r'<link\s[^>]*>',
      caseSensitive: false,
    ).allMatches(html)) {
      final tag = match.group(0)!;
      final rels = (_attribute(tag, 'rel') ?? '').toLowerCase().split(
        RegExp(r'\s+'),
      );
      final href = _attribute(tag, 'href');
      if (href == null || href.trim().isEmpty) continue;
      final cleaned = _unescape(href);

      final type = (_attribute(tag, 'type') ?? '').toLowerCase();
      final path = cleaned.split(RegExp(r'[?#]')).first.toLowerCase();
      if (type.contains('svg') ||
          path.endsWith('.svg') ||
          cleaned.toLowerCase().startsWith('data:image/svg')) {
        continue;
      }

      if (rels.contains('apple-touch-icon') ||
          rels.contains('apple-touch-icon-precomposed')) {
        touch.add(cleaned);
      } else if (rels.contains('icon')) {
        icons.add((
          href: cleaned,
          size: _largestSize(_attribute(tag, 'sizes')),
        ));
      }
    }

    // Stable, so equally sized icons keep the page's own order.
    final ranked = [...icons.indexed]
      ..sort((a, b) {
        final bySize = b.$2.size.compareTo(a.$2.size);
        return bySize != 0 ? bySize : a.$1.compareTo(b.$1);
      });
    return [for (final (_, icon) in ranked) icon.href, ...touch];
  }

  /// The biggest side in a `sizes` attribute ("16x16 32x32"), 0 if none.
  static int _largestSize(String? sizes) {
    var best = 0;
    for (final match in RegExp(r'(\d+)\s*[xX]\s*\d+').allMatches(sizes ?? '')) {
      final side = int.parse(match.group(1)!);
      if (side > best) best = side;
    }
    return best;
  }

  /// Whether [bytes] start like a PNG, ICO, GIF, JPEG, WebP or BMP -- the
  /// formats the engine decodes. Guards against a site that answers 200 with
  /// an HTML "not found" page where its favicon should be.
  static bool looksLikeRaster(List<int> bytes) {
    bool starts(List<int> magic, [int at = 0]) {
      if (bytes.length < at + magic.length) return false;
      for (var i = 0; i < magic.length; i++) {
        if (bytes[at + i] != magic[i]) return false;
      }
      return true;
    }

    return starts(const [0x89, 0x50, 0x4E, 0x47]) || // PNG
        starts(const [0x00, 0x00, 0x01, 0x00]) || // ICO
        starts(const [0x47, 0x49, 0x46, 0x38]) || // GIF
        starts(const [0xFF, 0xD8, 0xFF]) || // JPEG
        (starts(const [0x52, 0x49, 0x46, 0x46]) &&
            starts(const [0x57, 0x45, 0x42, 0x50], 8)) || // WebP
        starts(const [0x42, 0x4D]); // BMP
  }

  /// One attribute out of a tag, quoted either way or bare.
  static String? _attribute(String tag, String name) {
    final match = RegExp(
      '\\s$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
      caseSensitive: false,
    ).firstMatch(tag);
    if (match == null) return null;
    return match.group(1) ?? match.group(2) ?? match.group(3);
  }

  static String _unescape(String value) => value
      .trim()
      .replaceAll('&amp;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&#x26;', '&');

  void dispose() => _client.close();
}
