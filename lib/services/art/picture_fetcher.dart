import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/logging/app_log.dart';
import '../../core/net/web_url.dart';
import 'link_artwork_service.dart';
import '../../l10n/tr.dart';

/// Fetches a picture from a web address an app sent: the picture itself, or
/// a page whose own picture to use.
///
/// The picture picker in the app fetches from links the person chose, with a
/// plain client. This one runs on behalf of another program, so it is guarded
/// the way anything that fetches a URL for someone else has to be: only http
/// and https, and never an address on this computer or this network -- the
/// router's admin page, a dev server, the control API itself. Every hop is
/// checked, redirects included (they are followed by hand for that reason),
/// against what the host name resolves to.
///
/// What is left: a name that resolves to a public address when checked and a
/// private one a moment later, when the connection is made (DNS rebinding).
/// Closing that would mean connecting to the checked address by hand; for a
/// tool that fetches pictures for the person's own library, it is accepted.
class PictureFetcher {
  PictureFetcher({http.Client? inner, AddressGuard? guard})
      : _client = GuardedClient(inner ?? http.Client(), guard ?? AddressGuard());

  final GuardedClient _client;

  /// Each request's limit. A page and then its picture can take two.
  static const timeout = Duration(seconds: 15);

  /// The most a picture may weigh.
  static const maxBytes = 20 * 1024 * 1024;

  static const _userAgent = 'marmelade (+https://github.com/Este2013/marmelade)';

  /// The picture at [url]: the image itself if it is one, else the picture
  /// the page declares for itself. [subject] matters for a page that turns
  /// out to be a release when a portrait was asked for (see
  /// [LinkArtworkService]). Throws [PictureFetchError] with a sentence to show.
  Future<LinkArtworkFound> fetch(
    String url, {
    LinkArtworkSubject subject = LinkArtworkSubject.artist,
  }) async {
    final uri = webUrl(url);
    if (uri == null || !uri.hasAuthority || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw PictureFetchError(tr('That is not a web address (http or https).'));
    }

    final request = http.Request('GET', uri)
      ..headers.addAll(const {
        'User-Agent': _userAgent,
        'Accept': 'image/*,text/html;q=0.9,*/*;q=0.5',
      });
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on PictureFetchError {
      rethrow;
    } catch (e) {
      throw PictureFetchError(tr('{0} could not be reached.', [uri.host]));
    }
    if (response.statusCode != 200) {
      unawaited(response.stream.listen(null).cancel());
      throw PictureFetchError(tr('{0} answered {1}.', [uri.host, response.statusCode]));
    }

    final type = response.headers['content-type']?.toLowerCase() ?? '';
    if (type.startsWith('image/')) {
      final bytes = await _read(response, uri);
      return LinkArtworkFound(bytes: bytes, from: uri, page: uri);
    }
    unawaited(response.stream.listen(null).cancel());

    // A page: the same reading the picker does, through the guarded client.
    final found = await LinkArtworkService(client: _client).fetch(url, subject: subject);
    switch (found) {
      case LinkArtworkMissing(:final reason):
        throw PictureFetchError(reason);
      case LinkArtworkFound(:final bytes):
        if (bytes.length > maxBytes) {
          throw const PictureFetchError('That picture is larger than 20 MB.');
        }
        return found;
    }
  }

  Future<Uint8List> _read(http.StreamedResponse response, Uri uri) async {
    final length = response.contentLength;
    if (length != null && length > maxBytes) {
      unawaited(response.stream.listen(null).cancel());
      throw PictureFetchError(tr('That picture is larger than 20 MB.'));
    }
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream.timeout(timeout)) {
        bytes.add(chunk);
        if (bytes.length > maxBytes) {
          throw PictureFetchError(tr('That picture is larger than 20 MB.'));
        }
      }
    } on PictureFetchError {
      rethrow;
    } catch (e) {
      throw PictureFetchError(tr('The picture from {0} could not be read.', [uri.host]));
    }
    return bytes.takeBytes();
  }

  void close() => _client.close();
}

/// Something about a picture's address or download, in a sentence.
class PictureFetchError implements Exception {
  const PictureFetchError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Says whether a web address may be fetched: never one on this computer or
/// its network.
class AddressGuard {
  AddressGuard({
    Future<List<InternetAddress>> Function(String host)? lookup,
    this.allow = const {},
  }) : _lookup = lookup ?? InternetAddress.lookup;

  final Future<List<InternetAddress>> Function(String host) _lookup;

  /// Addresses let through anyway, for tests against a local server.
  final Set<String> allow;

  /// Throws [PictureFetchError] unless every address [uri]'s host resolves
  /// to is a public one.
  Future<void> check(Uri uri) async {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw PictureFetchError(tr('Only web addresses can be fetched (not {0}).', [uri.scheme]));
    }
    final host = uri.host;
    if (host.isEmpty) throw PictureFetchError(tr('That address has no host.'));
    final literal = InternetAddress.tryParse(host);
    final List<InternetAddress> addresses;
    try {
      addresses = literal != null ? [literal] : await _lookup(host);
    } catch (_) {
      throw PictureFetchError(tr('{0} could not be found.', [host]));
    }
    if (addresses.isEmpty) throw PictureFetchError(tr('{0} could not be found.', [host]));
    for (final address in addresses) {
      if (allow.contains(address.address)) continue;
      if (!isPublic(address)) {
        AppLog.instance.warn('refused to fetch from a local address',
            tag: 'control', fields: {'host': host, 'address': address.address});
        throw PictureFetchError(tr('{0} is on this computer or its network, which is not fetched from.', [host]));
      }
    }
  }

  /// Whether [address] is somewhere on the internet rather than this
  /// computer, its network, or a range that is nowhere.
  static bool isPublic(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal || address.isMulticast) return false;
    final b = address.rawAddress;
    switch (address.type) {
      case InternetAddressType.IPv4:
        return _publicV4(b);
      case InternetAddressType.IPv6:
        bool zeros(int from, int to) => b.sublist(from, to).every((x) => x == 0);
        if (zeros(0, 16)) return false; // ::
        // An IPv4 address written as IPv6: judged as itself.
        if (zeros(0, 10) && b[10] == 0xff && b[11] == 0xff) return _publicV4(b.sublist(12));
        if (zeros(0, 12)) return _publicV4(b.sublist(12)); // ::a.b.c.d
        if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && zeros(4, 12)) {
          return _publicV4(b.sublist(12)); // NAT64
        }
        if (b[0] == 0x20 && b[1] == 0x02) return _publicV4(b.sublist(2, 6)); // 6to4
        if ((b[0] & 0xfe) == 0xfc) return false; // unique local
        if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return false; // link local
        if (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) return false; // site local, retired
        if (b[0] == 0xff) return false; // multicast
        return true;
      default:
        return false;
    }
  }

  static bool _publicV4(List<int> b) {
    final (x, y) = (b[0], b[1]);
    if (x == 0 || x == 10 || x == 127) return false;
    if (x == 100 && y >= 64 && y <= 127) return false; // carrier-grade NAT
    if (x == 169 && y == 254) return false; // link local
    if (x == 172 && y >= 16 && y <= 31) return false;
    if (x == 192 && y == 168) return false;
    if (x == 192 && y == 0 && b[2] == 0) return false; // protocol assignments
    if (x == 198 && (y == 18 || y == 19)) return false; // benchmarking
    if (x >= 224) return false; // multicast, reserved, broadcast
    return true;
  }
}

/// An http client that checks every address with an [AddressGuard] before
/// connecting, and follows redirects itself so each hop is checked too.
class GuardedClient extends http.BaseClient {
  GuardedClient(this._inner, this._guard);

  final http.Client _inner;
  final AddressGuard _guard;

  static const maxRedirects = 5;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var url = request.url;
    for (var hop = 0;; hop++) {
      await _guard.check(url);
      final next = http.Request(request.method, url)
        ..followRedirects = false
        ..headers.addAll(request.headers);
      final response = await _inner.send(next);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) return response;

      final location = response.headers['location'];
      if (location == null || location.isEmpty) return response;
      unawaited(response.stream.listen(null).cancel());
      if (hop >= maxRedirects) throw PictureFetchError(tr('{0} redirected too many times.', [request.url.host]));
      url = url.resolve(location);
    }
  }

  @override
  void close() => _inner.close();
}
