import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/art/picture_fetcher.dart';

/// The fetcher apps' pictures go through: never an address on this computer
/// or its network, on any hop.
void main() {
  group('isPublic', () {
    bool public(String a) => AddressGuard.isPublic(InternetAddress(a));

    test('refuses this computer, private networks and ranges that are nowhere', () {
      for (final a in [
        '127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.255', '192.168.1.1', '169.254.169.254',
        '100.64.0.1', '0.0.0.0', '224.0.0.1', '255.255.255.255', '198.18.0.1',
        '::1', '::', 'fe80::1', 'fc00::1', 'fd12:3456::1', 'ff02::1',
        '::ffff:127.0.0.1', '::ffff:192.168.0.1', '64:ff9b::a00:1', '2002:c0a8:0101::1',
      ]) {
        expect(public(a), isFalse, reason: a);
      }
    });

    test('lets the internet through', () {
      for (final a in ['93.184.216.34', '172.32.0.1', '100.128.0.1', '2606:4700::1111', '::ffff:93.184.216.34']) {
        expect(public(a), isTrue, reason: a);
      }
    });
  });

  group('fetching', () {
    late HttpServer server;
    late String base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        final r = request.response;
        switch (request.uri.path) {
          case '/picture.png':
            r.headers.contentType = ContentType('image', 'png');
            r.add([137, 80, 78, 71, 1, 2, 3]);
          case '/page':
            r.headers.contentType = ContentType.html;
            r.write('<html><head><meta property="og:image" content="/picture.png"></head></html>');
          case '/to-private':
            r.statusCode = 302;
            r.headers.set('location', 'http://10.0.0.1/picture.png');
          case '/loop':
            r.statusCode = 302;
            r.headers.set('location', '/loop');
          case '/hop':
            r.statusCode = 301;
            r.headers.set('location', '/picture.png');
          case '/huge':
            r.headers.contentType = ContentType('image', 'png');
            final mb = List.filled(1 << 20, 0);
            for (var i = 0; i <= PictureFetcher.maxBytes >> 20; i++) {
              r.add(mb);
            }
          default:
            r.statusCode = 404;
        }
        await r.close();
      }, onError: (_) {});
    });

    tearDown(() => server.close(force: true));

    PictureFetcher allowed() => PictureFetcher(guard: AddressGuard(allow: {'127.0.0.1'}));

    test('refuses this computer by default', () async {
      await expectLater(PictureFetcher().fetch('$base/picture.png'),
          throwsA(isA<PictureFetchError>().having((e) => e.message, 'message', contains('on this computer'))));
    });

    test('refuses localhost by name, and what is not http', () async {
      await expectLater(PictureFetcher().fetch('http://localhost:${server.port}/picture.png'), throwsA(isA<PictureFetchError>()));
      await expectLater(PictureFetcher().fetch('file:///C:/Windows/win.ini'), throwsA(isA<PictureFetchError>()));
    });

    test('an image comes back as it is; a page gives the picture it declares', () async {
      final direct = await allowed().fetch('$base/picture.png');
      expect(direct.bytes, [137, 80, 78, 71, 1, 2, 3]);
      final viaPage = await allowed().fetch('$base/page');
      expect(viaPage.bytes, [137, 80, 78, 71, 1, 2, 3]);
      expect(viaPage.from.path, '/picture.png');
    });

    test('redirects are followed, each hop checked', () async {
      expect((await allowed().fetch('$base/hop')).bytes, hasLength(7));
      await expectLater(allowed().fetch('$base/to-private'),
          throwsA(isA<PictureFetchError>().having((e) => e.message, 'message', contains('10.0.0.1'))));
      await expectLater(allowed().fetch('$base/loop'),
          throwsA(isA<PictureFetchError>().having((e) => e.message, 'message', contains('too many'))));
    });

    test('too large is refused, whatever the server says about it', () async {
      await expectLater(allowed().fetch('$base/huge'),
          throwsA(isA<PictureFetchError>().having((e) => e.message, 'message', contains('20 MB'))));
    });
  });
}
