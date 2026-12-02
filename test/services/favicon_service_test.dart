import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marmelade/services/art/favicon_service.dart';

import '../data/artwork_test.dart' show fakePng;

/// Fetching a website link's favicon, as a browser tab would show it.
///
/// A badge, best effort: what matters is that it finds the icon the page
/// declares, skips what the app cannot draw, never hands back a page where
/// an icon should be, and never throws.
void main() {
  final png = fakePng(32, 32);
  final ico = Uint8List.fromList([0, 0, 1, 0, 1, 0, 32, 32, ...List.filled(40, 0)]);

  /// [pages] by path; [icons] by path. Anything else is a 404.
  ({FaviconService service, List<String> asked}) serviceFor({
    String? html,
    int pageStatus = 200,
    Map<String, List<int>> icons = const {},
    Object? throws,
  }) {
    final asked = <String>[];
    final client = MockClient((request) async {
      asked.add(request.url.toString());
      if (throws != null) throw throws;
      final path = request.url.path;
      if (path.isEmpty || path == '/' || path == '/about') {
        return html == null
            ? http.Response('', 404)
            : http.Response(html, pageStatus,
                headers: {'content-type': 'text/html'});
      }
      final icon = icons[path];
      return icon == null
          ? http.Response('not found', 404)
          : http.Response.bytes(icon, 200);
    });
    return (service: FaviconService(client: client), asked: asked);
  }

  test('the icon the page declares, resolved against the page', () async {
    final (:service, :asked) = serviceFor(
      html: '<head><link rel="icon" href="/static/icon.png"></head>',
      icons: {'/static/icon.png': png},
    );

    expect(await service.fetch('https://lukhash.com/about'), png);
    expect(asked, [
      'https://lukhash.com/about',
      'https://lukhash.com/static/icon.png',
    ]);
  });

  test('without a declaration, /favicon.ico at the root', () async {
    final (:service, :asked) = serviceFor(
      html: '<head><title>hi</title></head>',
      icons: {'/favicon.ico': ico},
    );

    expect(await service.fetch('https://lukhash.com/about'), ico);
    expect(asked.last, 'https://lukhash.com/favicon.ico');
  });

  test('a page that refuses still gets its /favicon.ico asked for', () async {
    final (:service, asked: _) = serviceFor(
      html: 'go away',
      pageStatus: 403,
      icons: {'/favicon.ico': ico},
    );

    expect(await service.fetch('https://lukhash.com'), ico);
  });

  test('an SVG icon is passed over for a raster one beside it', () async {
    // OTOTOY's own head, near enough: the browser shows the SVG; the app
    // cannot draw one, so it takes the next.
    final (:service, :asked) = serviceFor(
      html: '<link rel="icon" href="/favicon.svg" type="image/svg+xml">'
          '<link rel="Shortcut Icon" href="/favicon.ico">',
      icons: {'/favicon.ico': ico, '/favicon.svg': utf8.encode('<svg/>')},
    );

    expect(await service.fetch('https://example.test/'), ico);
    expect(asked, isNot(contains('https://example.test/favicon.svg')));
  });

  test('the largest declared size first, touch icons after real icons',
      () async {
    expect(
      FaviconService.iconCandidates(
        '<link rel="apple-touch-icon" href="/touch.png">'
        "<link rel='icon' sizes='16x16' href='/16.png'>"
        '<link href="/32.png" sizes="32x32" rel="icon">'
        '<link rel="icon" href="/plain.ico">'
        '<link rel="stylesheet" href="/site.css">',
      ),
      ['/32.png', '/16.png', '/plain.ico', '/touch.png'],
    );
  });

  test('an HTML "not found" served as 200 is not taken for an icon', () async {
    final (:service, asked: _) = serviceFor(
      html: '<link rel="icon" href="/icon.png">',
      icons: {
        '/icon.png': utf8.encode('<!doctype html><p>Not found</p>'),
        '/favicon.ico': ico,
      },
    );

    expect(await service.fetch('https://example.test'), ico);
  });

  test('an inline data: icon is used without a request', () async {
    final encoded = base64Encode(png);
    final (:service, :asked) = serviceFor(
      html: '<link rel="icon" href="data:image/png;base64,$encoded">',
    );

    expect(await service.fetch('https://example.test'), png);
    expect(asked, ['https://example.test']);
  });

  test('nothing to be had is null, and so is a network failure', () async {
    expect(await serviceFor(html: '<p>hi</p>').service.fetch('https://x.test'),
        isNull);
    expect(
      await serviceFor(throws: Exception('offline'))
          .service
          .fetch('https://x.test'),
      isNull,
    );
  });

  test('only web addresses are asked about', () async {
    final (:service, :asked) = serviceFor(html: '');
    expect(await service.fetch('mailto:someone@example.test'), isNull);
    expect(await service.fetch('   '), isNull);
    expect(asked, isEmpty);
  });

  test('an address typed without a scheme is read as https', () async {
    final (:service, :asked) = serviceFor(
      html: '<link rel="icon" href="/i.png">',
      icons: {'/i.png': png},
    );
    expect(await service.fetch('lukhash.com'), png);
    expect(asked.first, 'https://lukhash.com');
  });
}
