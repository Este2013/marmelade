import 'package:flutter/material.dart';

import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../l10n/tr.dart';

/// "Voiced by: Aoi Yuki", with their portrait, on a character's page.
///
/// A chip in the same line as the tags -- small facts about what this is -- and
/// a link: it opens the page of the person who plays them.
class VoicedByChip extends StatelessWidget {
  const VoicedByChip({super.key, required this.artist, this.onTap});

  final ArtistRef artist;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return _RelationChip(
      tooltip: onTap == null ? null : tr('Open {0}', [artist.name]),
      onTap: onTap,
      avatar: ClipOval(
        child: Artwork(
          storedPath: artist.imagePath,
          size: 22,
          borderRadius: 11,
          fallbackSeed: artist.name,
          fallbackIcon: Icons.person_outline,
        ),
      ),
      label: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: tr('Voiced by: '),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            TextSpan(text: artist.name),
          ],
        ),
        style: theme.textTheme.bodySmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// "Member of: sweet ARMS", with the group's picture, on a member's page.
///
/// The member's side of what the group's page shows as its Members row, the
/// same way [VoicedByChip] is a character's side of a voice's Roles row. The
/// part they play in the group, when written down, follows the name.
class MemberOfChip extends StatelessWidget {
  const MemberOfChip({super.key, required this.group, this.onTap});

  final MemberRef group;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final role = group.role?.trim();

    return _RelationChip(
      tooltip: onTap == null ? null : tr('Open {0}', [group.name]),
      onTap: onTap,
      avatar: ClipOval(
        child: Artwork(
          storedPath: group.imagePath,
          size: 22,
          borderRadius: 11,
          fallbackSeed: group.name,
          fallbackIcon: Icons.groups_outlined,
        ),
      ),
      label: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: tr('Member of: '),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            TextSpan(text: group.name),
            if (role != null && role.isNotEmpty)
              TextSpan(
                text: '  ·  $role',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
        style: theme.textTheme.bodySmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// The franchise a character, an album or a song is from, as a chip that opens
/// its page.
class CopyrightChip extends StatelessWidget {
  const CopyrightChip({
    super.key,
    required this.name,
    this.imagePath,
    this.onTap,
    this.prefix = 'From: ',
  });

  final String name;
  final String? imagePath;
  final VoidCallback? onTap;

  /// What comes before the name, in the muted colour. Empty for a chip that
  /// stands alone.
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return _RelationChip(
      tooltip: onTap == null ? null : tr('Open {0}', [name]),
      onTap: onTap,
      avatar: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Artwork(
          storedPath: imagePath,
          size: 22,
          borderRadius: 5,
          fallbackSeed: name,
          fallbackIcon: Icons.copyright,
        ),
      ),
      label: Text.rich(
        TextSpan(
          children: [
            if (prefix.isNotEmpty)
              TextSpan(
                text: tr(prefix),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            TextSpan(text: name),
          ],
        ),
        style: theme.textTheme.bodySmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// The shared look of both: outlined, tinted with the tertiary colour so they
/// read as a different kind of fact from a tag's own colour, and square on the
/// outside to match the tag chips beside them.
class _RelationChip extends StatelessWidget {
  const _RelationChip({
    required this.avatar,
    required this.label,
    this.onTap,
    this.tooltip,
  });

  final Widget avatar;
  final Widget label;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final chip = Chip(
      avatar: avatar,
      label: label,
      backgroundColor: scheme.tertiary.withValues(alpha: 0.10),
      side: BorderSide(color: scheme.tertiary.withValues(alpha: 0.40)),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    final tappable = onTap == null
        ? chip
        : InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: chip,
          );
    return tooltip == null
        ? tappable
        : Tooltip(message: tooltip!, child: tappable);
  }
}
