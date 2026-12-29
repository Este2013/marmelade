import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart' show QueueSource;

import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../l10n/tr.dart';

/// The characters an artist plays: a row of cards on their page, above their
/// songs.
///
/// Each card is the character -- portrait, name -- and under the name, the
/// franchise it is from, as a link of its own. The card opens the character, the
/// link opens the franchise; two different places to go from one small card,
/// which is why the link is a separate tap target rather than the card's
/// subtitle.
class RolesStrip extends StatelessWidget {
  const RolesStrip({
    super.key,
    required this.roles,
    this.onOpenCharacter,
    this.onOpenCopyright,
  });

  final List<CharacterRef> roles;
  final void Function(int artistId)? onOpenCharacter;
  final void Function(int copyrightId)? onOpenCopyright;

  /// The height of a row of cards.
  static const height = 76.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Roles'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: roles.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) => RoleCard(
              key: ValueKey('role-${roles[index].id}'),
              role: roles[index],
              onOpen: onOpenCharacter == null
                  ? null
                  : () => onOpenCharacter!(roles[index].id),
              onOpenCopyright: onOpenCopyright == null ||
                      roles[index].copyrightId == null
                  ? null
                  : () => onOpenCopyright!(roles[index].copyrightId!),
            ),
          ),
        ),
      ],
    );
  }
}

/// One role.
class RoleCard extends StatelessWidget {
  const RoleCard({
    super.key,
    required this.role,
    this.onOpen,
    this.onOpenCopyright,
  });

  final CharacterRef role;
  final VoidCallback? onOpen;
  final VoidCallback? onOpenCopyright;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StripCard(
      imagePath: role.imagePath,
      name: role.name,
      fallbackIcon: Icons.theater_comedy_outlined,
      onOpen: onOpen,
      subtitle: role.copyrightName == null
          ? Text(
              tr('No franchise set'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            )
          : _LinkText(text: role.copyrightName!, onTap: onOpenCopyright),
    );
  }
}

/// A group's members: a row of cards on its page, above its songs -- the same
/// row a voice's page has for the characters they play.
class MembersStrip extends StatelessWidget {
  const MembersStrip({super.key, required this.members, this.onOpenMember});

  final List<MemberRef> members;
  final void Function(int artistId)? onOpenMember;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Members'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        SizedBox(
          height: RolesStrip.height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: members.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) => MemberCard(
              key: ValueKey('member-${members[index].id}'),
              member: members[index],
              onOpen: onOpenMember == null
                  ? null
                  : () => onOpenMember!(members[index].id),
            ),
          ),
        ),
      ],
    );
  }
}

/// One member of a group: their portrait and name, and under it the part they
/// play in the group when that is written down, or how many songs they have.
class MemberCard extends StatelessWidget {
  const MemberCard({super.key, required this.member, this.onOpen});

  final MemberRef member;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = member.role?.trim();
    final count = member.trackCount;
    return StripCard(
      imagePath: member.imagePath,
      name: member.name,
      fallbackIcon: member.isGroup
          ? Icons.groups_outlined
          : member.isCharacter
              ? Icons.theater_comedy_outlined
              : Icons.person_outline,
      onOpen: onOpen,
      subtitle: Text(
        role != null && role.isNotEmpty
            ? role
            : count == 1
                ? tr('1 track')
                : tr('{0} tracks', [count]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// The card both rows are made of: a round portrait, a name, and a line under
/// it, lighter under the pointer, opening [onOpen] when clicked anywhere that
/// is not a link of its own.
class StripCard extends StatefulWidget {
  const StripCard({
    super.key,
    required this.imagePath,
    required this.name,
    required this.fallbackIcon,
    required this.subtitle,
    this.onOpen,
  });

  final String? imagePath;
  final String name;
  final IconData fallbackIcon;
  final Widget subtitle;
  final VoidCallback? onOpen;

  @override
  State<StripCard> createState() => _StripCardState();
}

class _StripCardState extends State<StripCard> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SizedBox(
      width: 260,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: Material(
          color: _hovering
              ? scheme.surfaceContainerHigh
              : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: widget.onOpen,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  ClipOval(
                    child: Artwork(
                      storedPath: widget.imagePath,
                      size: 52,
                      borderRadius: 26,
                      fallbackSeed: widget.name,
                      fallbackIcon: widget.fallbackIcon,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        widget.subtitle,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A line of text that is a link: coloured, and underlined under the pointer.
///
/// Its own tap target inside a card that is one as well -- the innermost wins, so
/// tapping the name of the franchise goes there and tapping anywhere else on the
/// card opens the character.
class _LinkText extends StatefulWidget {
  const _LinkText({required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final linked = widget.onTap != null;

    return MouseRegion(
      cursor: linked ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: linked ? scheme.primary : scheme.onSurfaceVariant,
            decoration: linked && _hovering
                ? TextDecoration.underline
                : TextDecoration.none,
            decorationColor: scheme.primary,
          ),
        ),
      ),
    );
  }
}

/// The songs about an artist ("theme of"): a row of cards on their page, apart
/// from their songs -- a character's theme is not a song they sing. A card
/// plays the themes from that one on.
class ThemesStrip extends ConsumerWidget {
  const ThemesStrip({super.key, required this.themes, this.artistId});

  final List<TrackRow> themes;

  /// Whose page it is, for where the queue says it came from.
  final int? artistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Themes'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        SizedBox(
          height: RolesStrip.height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: themes.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final track = themes[index];
              final who = track.mainCredits.isEmpty
                  ? track.credits
                  : track.mainCredits;
              return StripCard(
                key: ValueKey('theme-${track.id}'),
                imagePath: track.imagePath,
                name: track.title,
                fallbackIcon: Icons.music_note_outlined,
                subtitle: Text(
                  who.map((c) => c.name).join(', '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                onOpen: () => ref.read(playerProvider.notifier).playAll(
                      [for (final t in themes) t.id],
                      startIndex: index,
                      source: QueueSource.artist,
                      sourceRefId: artistId,
                    ),
              );
            },
          ),
        ),
      ],
    );
  }
}
