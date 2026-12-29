import 'package:flutter/material.dart';

import '../../core/net/amazon_music.dart';
import '../../core/net/web_url.dart';
import '../../data/db/enums.dart';
import '../../l10n/tr.dart';

/// A name worth showing, rather than the enum's own `camelCase`.
String linkKindLabel(LinkKind kind) => switch (kind) {
      LinkKind.website => tr('Website'),
      LinkKind.youtube => 'YouTube',
      LinkKind.twitter => 'X (Twitter)',
      LinkKind.bluesky => 'Bluesky',
      LinkKind.mastodon => 'Mastodon',
      LinkKind.bandcamp => 'Bandcamp',
      LinkKind.booth => 'Booth.pm',
      LinkKind.soundcloud => 'SoundCloud',
      LinkKind.spotify => 'Spotify',
      LinkKind.appleMusic => 'Apple Music',
      LinkKind.amazonMusic => 'Amazon Music',
      LinkKind.ototoy => 'OTOTOY',
      LinkKind.niconico => 'Niconico',
      LinkKind.pixiv => 'Pixiv',
      LinkKind.musicbrainz => 'MusicBrainz',
      LinkKind.vgmdb => 'VGMdb',
      LinkKind.wikipedia => 'Wikipedia',
      LinkKind.other => tr('Other'),
    };

/// The bundled favicon for a kind, or null where none is stored.
///
/// [LinkKind.website] and [LinkKind.other] have no single site to draw one
/// from -- those fall back to a generic icon instead.
String? _asset(LinkKind kind) => switch (kind) {
      LinkKind.website || LinkKind.other => null,
      _ => 'assets/link_icons/${kind.name}.png',
    };

/// The icon to draw when there is no favicon for a kind.
///
/// A plain website gets the globe, [Icons.public]: it is the one kind that
/// *is* just "somebody's own page", and the earth says "a website" without
/// looking like a button that does something (the old open-in-browser glyph
/// did). A website link shows it only until its own favicon arrives, or when
/// the site has none. The chain stays for [LinkKind.other], which is the
/// shrug case, and for a bundled favicon that failed to load.
IconData fallbackLinkIcon(LinkKind kind) => switch (kind) {
      LinkKind.website => Icons.public,
      _ => Icons.link,
    };

/// The quick-add presets in the links dialog, in three groups so a site is
/// found by what it is: where the music is sold or streamed, where the artist
/// posts, and everything else (databases, encyclopaedias, a link of no
/// particular kind). The groups are not named on screen; their order and the
/// gap between them are the whole of the grouping.
///
/// [LinkKind.website] is in none of them: it is the dialog's own + button,
/// since a website is the one link that is not "a page on a known site".
const linkPresetGroups = <List<LinkKind>>[
  [
    LinkKind.bandcamp,
    LinkKind.booth,
    LinkKind.ototoy,
    LinkKind.spotify,
    LinkKind.appleMusic,
    LinkKind.amazonMusic,
    LinkKind.soundcloud,
  ],
  [
    LinkKind.youtube,
    LinkKind.niconico,
    LinkKind.twitter,
    LinkKind.bluesky,
    LinkKind.mastodon,
    LinkKind.pixiv,
  ],
  [
    LinkKind.musicbrainz,
    LinkKind.vgmdb,
    LinkKind.wikipedia,
    LinkKind.other,
  ],
];

/// The colour to paint behind a kind's favicon, where its own mark does not
/// fill the square.
///
/// Most of these logos are a full-bleed tile -- Bandcamp, Spotify, Booth --
/// and read as badges beside each other with nothing added. Five do not:
/// their marks sit on transparency, so among filled squares they look like
/// gaps, and the dark ones all but vanish against a dark theme (Niconico's
/// television is `#252525`, VGMdb's glyph `#D40000`, OTOTOY's オ black).
/// Painting each site's own background behind it makes them squares like the
/// rest, which is what the sites themselves do in an app icon.
///
/// The exact colours matter, and these are sampled from the assets: YouTube's
/// mark is `#FF0033`, not pure red, and painting `#FF0000` behind it leaves a
/// two-tone square with a visible pill in the middle of it.
Color? _badge(LinkKind kind) => switch (kind) {
      LinkKind.youtube => const Color(0xFFFF0033),
      LinkKind.niconico ||
      LinkKind.bluesky ||
      LinkKind.vgmdb ||
      LinkKind.ototoy =>
        Colors.white,
      _ => null,
    };

/// What fraction of the square a logo is drawn at.
///
/// Only the kinds that get a [_badge] need this: a full-bleed tile like
/// Bandcamp's *is* the square and must keep filling it. The others were
/// authored to sit on transparency with no margin of their own -- measured
/// from the assets, Niconico inks 98% of its width and height, Bluesky 96%
/// across, VGMdb 94% down -- so dropped straight onto a backdrop they touch
/// its edges, and the badge reads as a sticker with the wrapper still on.
/// OTOTOY's オ (its SVG favicon, rendered) is the same case.
///
/// YouTube goes the other way, above 1. Its art is a wide pill holding a
/// play triangle that is only 24% by 27% of the file, so at the same scale
/// as the rest its mark carries about a third of their visual weight and
/// looks lost in the square. Enlarging the art enlarges the triangle; the
/// pill it sits in then runs off the edges, which costs nothing because the
/// pill is the same red as the backdrop it is standing on, so the square
/// stays a flat red square either way. Clipped by the [ClipRRect] below.
double _logoScale(LinkKind kind) => switch (kind) {
      LinkKind.niconico => 0.78,
      LinkKind.bluesky => 0.80,
      LinkKind.vgmdb => 0.82,
      // The オ the site shows in a browser tab, which inks 91% of its file.
      LinkKind.ototoy => 0.80,
      LinkKind.youtube => 1.45,
      _ => 1,
    };

/// A small icon for a link kind: its favicon where one is stored, a generic
/// icon otherwise.
class LinkKindIcon extends StatelessWidget {
  const LinkKindIcon({super.key, required this.kind, this.size = 22});

  final LinkKind kind;

  /// Side of the square. Big enough by default to be legible at a glance in
  /// a row of tag chips, which is where most of these are read.
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = _asset(kind);
    if (asset == null) {
      return Icon(
        fallbackLinkIcon(kind),
        size: size,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );
    }
    final scale = _logoScale(kind);

    return ClipRRect(
      // Proportional, so the corners stay in step whatever size is asked
      // for rather than looking sharp at 22 and round at 14.
      borderRadius: BorderRadius.circular(size * 0.22),
      child: ColoredBox(
        color: _badge(kind) ?? Colors.transparent,
        child: SizedBox(
          width: size,
          height: size,
          // Not a Center: a scale above 1 has to be allowed to exceed the
          // square, which Center's constraints would quietly clamp instead.
          child: OverflowBox(
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Image.asset(
              asset,
              width: size * scale,
              height: size * scale,
              // A favicon fetched once and bundled can still be missing for
              // a kind added after the asset pull -- fall back rather than
              // show the "broken image" glyph.
              errorBuilder: (context, error, stack) => Icon(
                fallbackLinkIcon(kind),
                size: size,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Guesses a kind from a URL someone has actually pasted in.
///
/// A best-effort match against the domains each kind's site actually uses,
/// not a promise: an unrecognised domain reads as a plain website rather than
/// as an error, and either guess is one click away from being corrected by
/// hand. No request is made -- this is a string match, nothing more.
LinkKind inferLinkKind(String url) {
  final parsed = webUrl(url);
  final host = parsed?.host.toLowerCase() ?? '';
  if (parsed == null || host.isEmpty) return LinkKind.other;

  bool has(String domain) => host == domain || host.endsWith('.$domain');

  return switch (host) {
    _ when has('youtube.com') || has('youtu.be') => LinkKind.youtube,
    _ when has('twitter.com') || has('x.com') => LinkKind.twitter,
    _ when has('bsky.app') => LinkKind.bluesky,
    // Federated, so there is no single domain -- the well-known flagship
    // instances are as far as a guess can reasonably reach.
    _ when has('mastodon.social') ||
        has('mastodon.online') ||
        has('mastodon.world') =>
      LinkKind.mastodon,
    _ when has('bandcamp.com') => LinkKind.bandcamp,
    _ when host.endsWith('.booth.pm') => LinkKind.booth,
    _ when has('soundcloud.com') => LinkKind.soundcloud,
    _ when has('spotify.com') => LinkKind.spotify,
    _ when has('music.apple.com') => LinkKind.appleMusic,
    // A storefront per country, so not a domain to match but a shape: see
    // isAmazonMusic.
    _ when isAmazonMusic(parsed) => LinkKind.amazonMusic,
    _ when has('ototoy.jp') => LinkKind.ototoy,
    _ when has('nicovideo.jp') => LinkKind.niconico,
    _ when has('pixiv.net') => LinkKind.pixiv,
    _ when has('musicbrainz.org') => LinkKind.musicbrainz,
    _ when has('vgmdb.net') => LinkKind.vgmdb,
    _ when has('wikipedia.org') => LinkKind.wikipedia,
    _ => LinkKind.website,
  };
}

/// The greyed example shown in the URL field for a kind, so the shape of what
/// is wanted is visible before anything is typed.
String? linkKindHint(LinkKind kind) => switch (kind) {
      LinkKind.youtube => 'https://www.youtube.com/@artistname',
      LinkKind.twitter => 'https://x.com/artistname',
      LinkKind.bluesky => 'https://bsky.app/profile/artistname.bsky.social',
      LinkKind.mastodon => 'https://mastodon.social/@artistname',
      LinkKind.bandcamp => 'https://artistname.bandcamp.com',
      LinkKind.booth => 'https://artistname.booth.pm',
      LinkKind.soundcloud => 'https://soundcloud.com/artistname',
      LinkKind.wikipedia => 'https://en.wikipedia.org/wiki/Artist_Name',
      _ => null,
    };

/// A real URL to offer for [artistName], built from the pattern most sites of
/// this kind actually use.
///
/// Only offered where that pattern is a guessable slug -- Spotify, Apple
/// Music, Amazon Music, OTOTOY, Niconico and Pixiv address artists by an
/// opaque id, not a name, so nothing here would be more than a wrong guess
/// dressed as an answer.
/// Everything this returns is still a guess to check, not a fetched fact: no
/// request is made, and the field stays editable before it is saved.
String? linkKindSuggestion(LinkKind kind, String artistName) {
  final slug = artistName
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');
  if (slug.isEmpty) return null;

  return switch (kind) {
    LinkKind.youtube => 'https://www.youtube.com/@$slug',
    LinkKind.twitter => 'https://x.com/$slug',
    LinkKind.bluesky => 'https://bsky.app/profile/$slug.bsky.social',
    LinkKind.mastodon => 'https://mastodon.social/@$slug',
    LinkKind.bandcamp => 'https://$slug.bandcamp.com',
    LinkKind.booth => 'https://$slug.booth.pm',
    LinkKind.soundcloud => 'https://soundcloud.com/$slug',
    LinkKind.wikipedia =>
      'https://en.wikipedia.org/wiki/'
          '${artistName.trim().split(RegExp(r'\s+')).join('_')}',
    _ => null,
  };
}
