import 'package:flutter/material.dart';

import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';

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
        Text('Roles', style: theme.textTheme.titleMedium),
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
class RoleCard extends StatefulWidget {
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
  State<RoleCard> createState() => _RoleCardState();
}

class _RoleCardState extends State<RoleCard> {
  var _hovering = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final role = widget.role;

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
                      storedPath: role.imagePath,
                      size: 52,
                      borderRadius: 26,
                      fallbackSeed: role.name,
                      fallbackIcon: Icons.theater_comedy_outlined,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          role.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        if (role.copyrightName == null)
                          Text(
                            'No franchise set',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          )
                        else
                          _LinkText(
                            text: role.copyrightName!,
                            onTap: widget.onOpenCopyright,
                          ),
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
