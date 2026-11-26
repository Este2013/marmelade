import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/core/net/amazon_music.dart';

/// Recognising Amazon Music from an address.
///
/// Amazon runs a storefront per country and the service is on every one, so
/// this is a match on shape rather than a list. What these pin is both halves
/// of that: a country nobody thought of still counts, and a lookalike does not.
void main() {
  bool amazon(String url) => isAmazonMusic(Uri.parse(url));

  group('the web player', () {
    test('is on a storefront for every country', () {
      const hosts = [
        'music.amazon.com',
        'music.amazon.co.uk',
        'music.amazon.de',
        'music.amazon.fr',
        'music.amazon.es',
        'music.amazon.it',
        'music.amazon.co.jp',
        'music.amazon.ca',
        'music.amazon.com.au',
        'music.amazon.com.br',
        'music.amazon.com.mx',
        'music.amazon.in',
      ];
      for (final host in hosts) {
        expect(amazon('https://$host/artists/B0D4LPGLYR/kelly-boesch'), isTrue,
            reason: host);
      }
    });

    test('and so is one that was never listed', () {
      // The point of matching the shape: whichever country an artist turns out
      // to be on is the one a list would have left off.
      expect(amazon('https://music.amazon.com.tr/artists/B0D4LPGLYR'), isTrue);
      expect(amazon('https://music.amazon.nl/artists/B0D4LPGLYR'), isTrue);
      expect(amazon('https://music.amazon.co.za/artists/B0D4LPGLYR'), isTrue);
    });

    test('is any of its pages, however they were copied', () {
      expect(amazon('https://music.amazon.com/artists/B000TOVMFO'), isTrue,
          reason: 'no name after the id');
      expect(amazon('https://music.amazon.com/albums/B0ABC12345'), isTrue);
      expect(amazon('https://music.amazon.com/tracks/B0ABC12345'), isTrue);
      expect(amazon('https://music.amazon.com/playlists/B0ABC12345'), isTrue);
      expect(amazon('https://music.amazon.com/artists/B000TOVMFO?ref=dm_sh_x'),
          isTrue,
          reason: 'share links carry tracking');
      expect(amazon('https://music.amazon.com:443/artists/B000TOVMFO'), isTrue);
    });

    test('is not case sensitive about the host', () {
      expect(amazon('https://MUSIC.AMAZON.CO.JP/artists/B000TOVMFO'), isTrue);
    });
  });

  group('the older web player', () {
    test('is a path on the ordinary store', () {
      expect(amazon('https://www.amazon.com/music/player/artists/B000TOVMFO'),
          isTrue);
      expect(amazon('https://www.amazon.co.jp/music/player/artists/B000'),
          isTrue);
      expect(amazon('https://amazon.de/music'), isTrue);
      expect(amazon('https://amazon.de/Music/player'), isTrue);
    });

    test('and only that path: the rest of the store is shopping', () {
      // An album's product page, or a search, is not Amazon Music.
      expect(amazon('https://www.amazon.com/dp/B0ABC12345'), isFalse);
      expect(amazon('https://www.amazon.co.jp/gp/product/B0ABC12345'), isFalse);
      expect(amazon('https://www.amazon.com/s?k=music'), isFalse);
      expect(amazon('https://www.amazon.com/'), isFalse);
      expect(amazon('https://www.amazon.com'), isFalse);
      expect(amazon('https://www.amazon.com/musical-instruments'), isFalse,
          reason: 'a different first segment that merely starts the same');
    });
  });

  group("the service's own domain", () {
    test('counts, marketing pages and the artists portal included', () {
      expect(amazon('https://www.amazonmusic.com/'), isTrue);
      expect(amazon('https://amazonmusic.com'), isTrue);
      expect(amazon('https://artists.amazonmusic.com/'), isTrue);
    });
  });

  group('lookalikes', () {
    test('do not count', () {
      const lookalikes = [
        // A longer suffix, so the country part is not a country part.
        'https://music.amazon.com.evil.example/artists/B0',
        'https://amazon.com.evil.example/music/player',
        // A different company that merely starts the same.
        'https://music.amazonaws.com/artists/B0',
        // Something on the front of the name.
        'https://notamazon.com/music/player',
        'https://evilmusic.amazon.com/artists/B0',
        'https://notamazonmusic.com/',
        'https://amazonmusic.com.evil.example/',
        // Somebody else's site with Amazon in the path is still theirs.
        'https://example.com/music.amazon.com/artists/B0',
        'https://example.com/?u=music.amazon.com',
      ];
      for (final url in lookalikes) {
        expect(amazon(url), isFalse, reason: url);
      }
    });

    test('nor does a relative or empty address', () {
      expect(isAmazonMusic(Uri.parse('')), isFalse);
      expect(isAmazonMusic(Uri.parse('/artists/B000TOVMFO')), isFalse);
    });
  });
}
