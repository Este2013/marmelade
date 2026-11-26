import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/features/edit/link_visuals.dart';

/// Guessing a link's kind from its URL, and a real URL from an artist's name.
///
/// Both are guesses to check, not fetched facts -- no request is ever made
/// here, only a string match against the domains each site actually uses.
void main() {
  group('inferLinkKind', () {
    test('a subdomain shop counts, not just the bare domain', () {
      expect(
        inferLinkKind('https://akatsuki1030.booth.pm/'),
        LinkKind.booth,
      );
      expect(
        inferLinkKind('https://lukhash.bandcamp.com'),
        LinkKind.bandcamp,
      );
    });

    test('the well-known sites are recognised', () {
      expect(inferLinkKind('https://www.youtube.com/@LukHash'), LinkKind.youtube);
      expect(inferLinkKind('https://x.com/LukHash'), LinkKind.twitter);
      expect(inferLinkKind('https://soundcloud.com/lukhash'), LinkKind.soundcloud);
      expect(
        inferLinkKind('https://music.apple.com/artist/1'),
        LinkKind.appleMusic,
      );
      // Not the whole of apple.com -- only the music storefront.
      expect(inferLinkKind('https://apple.com/mac'), LinkKind.website);
    });

    test('OTOTOY is recognised from any of its pages', () {
      // Artists live at /_/default/a/<id> and releases at /_/default/p/<id>.
      // The kind is about the site, so the path makes no difference.
      expect(
        inferLinkKind('https://ototoy.jp/_/default/a/319470'),
        LinkKind.ototoy,
      );
      expect(
        inferLinkKind('https://ototoy.jp/_/default/p/4426877'),
        LinkKind.ototoy,
      );
      expect(inferLinkKind('https://www.ototoy.jp/features/'), LinkKind.ototoy);
      expect(inferLinkKind('ototoy.jp/_/default/a/319470'), LinkKind.ototoy);
      expect(linkKindLabel(LinkKind.ototoy), 'OTOTOY');
      // A different site that merely ends the same way is not OTOTOY.
      expect(inferLinkKind('https://notototoy.jp/a/1'), LinkKind.website);
    });

    test('Amazon Music is recognised on whichever country it was copied from',
        () {
      // A storefront per country and no one domain for the service, so what is
      // matched is the shape; the full matrix is in amazon_music_test.dart.
      for (final host in [
        'music.amazon.com',
        'music.amazon.co.uk',
        'music.amazon.de',
        'music.amazon.co.jp',
        'music.amazon.com.au',
        'music.amazon.com.br',
      ]) {
        expect(
          inferLinkKind('https://$host/artists/B0D4LPGLYR/kelly-boesch'),
          LinkKind.amazonMusic,
          reason: host,
        );
      }
      expect(linkKindLabel(LinkKind.amazonMusic), 'Amazon Music');
    });

    test('Amazon Music is any of its pages, pasted any way', () {
      expect(
        inferLinkKind('https://music.amazon.com/artists/B000TOVMFO'),
        LinkKind.amazonMusic,
        reason: 'no name after the id',
      );
      expect(
        inferLinkKind('music.amazon.co.uk/albums/B0ABC12345?ref=dm_sh_x'),
        LinkKind.amazonMusic,
        reason: 'no scheme, and tracking after the id',
      );
      expect(
        inferLinkKind('https://www.amazon.com/music/player/artists/B000TOVMFO'),
        LinkKind.amazonMusic,
        reason: 'the older web player, a path on the store',
      );
    });

    test('the rest of Amazon, and lookalikes, are not Amazon Music', () {
      // An album on sale is shopping; and a domain that only starts the same
      // is somebody else's.
      expect(inferLinkKind('https://www.amazon.com/dp/B0ABC12345'),
          LinkKind.website);
      expect(inferLinkKind('https://www.amazon.co.jp/'), LinkKind.website);
      expect(
        inferLinkKind('https://music.amazon.com.evil.example/artists/B0'),
        LinkKind.website,
      );
      expect(inferLinkKind('https://notamazon.com/music/player'),
          LinkKind.website);
    });

    test('an unrecognised domain is a plain website, not an error', () {
      expect(inferLinkKind('https://lukhash.com'), LinkKind.website);
    });

    test('a domain pasted without the scheme is still recognised', () {
      // How people actually paste a link. Read literally there is no host,
      // which used to make every bare domain "Other" -- so the one link kind
      // that mattered least was the one it always guessed.
      expect(inferLinkKind('pinocchiop.bandcamp.com'), LinkKind.bandcamp);
      expect(inferLinkKind('www.nicovideo.jp/watch/sm9'), LinkKind.niconico);
      expect(inferLinkKind('lukhash.com'), LinkKind.website);
    });

    test('text with no host at all falls back to other', () {
      expect(inferLinkKind('not a url'), LinkKind.other);
      expect(inferLinkKind(''), LinkKind.other);
    });
  });

  group('linkKindSuggestion', () {
    test('booth.pm follows the same subdomain shape as bandcamp', () {
      expect(
        linkKindSuggestion(LinkKind.booth, 'Akatsuki1030'),
        'https://akatsuki1030.booth.pm',
      );
    });

    test('the slug drops spaces and punctuation, not just lowercases', () {
      expect(
        linkKindSuggestion(LinkKind.bandcamp, "Koiflower, Bangler!"),
        'https://koiflowerbangler.bandcamp.com',
      );
    });

    test('a kind with no guessable pattern offers nothing', () {
      expect(linkKindSuggestion(LinkKind.spotify, 'LukHash'), isNull);
      expect(linkKindSuggestion(LinkKind.niconico, 'LukHash'), isNull);
      // Addressed by a numeric id (/_/default/a/319470), never by name.
      expect(linkKindSuggestion(LinkKind.ototoy, 'MIMI'), isNull);
      // An id like B0D4LPGLYR, which no name can be turned into.
      expect(linkKindSuggestion(LinkKind.amazonMusic, 'Kelly Boesch'), isNull);
    });

    test('an empty name has no slug to build from', () {
      expect(linkKindSuggestion(LinkKind.bandcamp, ''), isNull);
    });
  });

  group('linkKindHint', () {
    test('booth.pm gets an example matching what it actually asks for', () {
      expect(linkKindHint(LinkKind.booth), 'https://artistname.booth.pm');
    });

    test('a kind with no guessable pattern has no hint either', () {
      expect(linkKindHint(LinkKind.spotify), isNull);
      expect(linkKindHint(LinkKind.ototoy), isNull);
      expect(linkKindHint(LinkKind.amazonMusic), isNull);
    });
  });
}
