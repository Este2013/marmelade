import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/net/web_url.dart';
import '../../data/db/enums.dart';
import 'link_visuals.dart';

/// A link's icon: its site's bundled mark, or for a plain website, that
/// site's own favicon fetched from the page.
///
/// Every known kind draws the same as [LinkKindIcon]. A [LinkKind.website]
/// with a [url] asks for the page's favicon and shows the globe until it
/// arrives, or for good when there is none. [LinkKind.other] never fetches:
/// it is the link somebody chose not to call a website.
class LinkIcon extends ConsumerWidget {
  const LinkIcon({super.key, required this.kind, this.url, this.size = 22});

  final LinkKind kind;

  /// The link's address. Only read for [LinkKind.website].
  final String? url;

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plain = LinkKindIcon(kind: kind, size: size);
    final address = url?.trim();
    if (kind != LinkKind.website ||
        address == null ||
        (webUrl(address)?.host ?? '').isEmpty) {
      return plain;
    }

    final bytes = ref.watch(faviconProvider(address)).value;
    if (bytes == null) return plain;

    return ClipRRect(
      // As LinkKindIcon rounds its badges, so a fetched icon sits among them
      // as one more of the same.
      borderRadius: BorderRadius.circular(size * 0.22),
      // On white, as the bundled marks that sit on transparency are: many
      // favicons are a dark glyph on nothing (GitHub's cat is black), made
      // for a light browser tab, and vanish against a dark theme. A favicon
      // that is its own filled square simply covers it.
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.contain,
        // Favicons are usually 16 or 32 pixels: drawn at 22, the default
        // sampling turns them to mush.
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        // The white only once there is a picture to put on it, so neither
        // the wait nor a failure shows an empty white square.
        frameBuilder: (context, child, frame, _) => frame == null
            ? plain
            : ColoredBox(color: Colors.white, child: child),
        // Bytes that pass the format sniff can still fail to decode -- an
        // ICO with a layout the codec rejects. The globe, then.
        errorBuilder: (context, error, stack) => plain,
      ),
    );
  }
}
