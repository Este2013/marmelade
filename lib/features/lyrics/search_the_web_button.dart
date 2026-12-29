import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'lyrics_search_links.dart';
import '../../l10n/tr.dart';

/// Somewhere to look when a track has no lyrics yet.
///
/// A menu rather than one button: which site is worth trying depends entirely
/// on what is playing, and the app has no business guessing. Nothing is
/// requested until one is chosen, and then by the browser, not by marmelade.
///
/// Shared by the lyrics pane's empty state and the lyrics editor, so both
/// offer the same sites in the same order -- they are the two places somebody
/// goes looking for words they do not have.
class SearchTheWebButton extends StatelessWidget {
  const SearchTheWebButton({super.key, required this.title, this.artist});

  final String title;

  /// Left out of the search when null or blank; see [searchTermsFor].
  final String? artist;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      builder: (context, controller, child) => OutlinedButton.icon(
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.travel_explore_outlined, size: 18),
        label: Text(tr('Search the web')),
      ),
      menuChildren: [
        for (final site in lyricsSites)
          MenuItemButton(
            onPressed: () => launchUrl(
              site.urlFor(title: title, artist: artist),
              mode: LaunchMode.externalApplication,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(site.label),
                  Text(
                    site.note,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
