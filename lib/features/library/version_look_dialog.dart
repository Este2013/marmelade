import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/versions.dart';
import '../../widgets/version_icons.dart';

/// Lets the person choose how [label] -- "Instrumental", "A_Rival" -- shows
/// where its songs are folded down to squares: an icon, the song's artist or
/// album picture, or its initials. Chosen once for the whole library.
Future<void> chooseVersionLook(
  BuildContext context,
  WidgetRef ref,
  String label,
) async {
  final current =
      ref.read(versionLooksProvider).value?[versionLookKey(label)] ?? VersionLook.none;
  final chosen = await showDialog<VersionLook>(
    context: context,
    builder: (_) => _LookDialog(label: label, current: current),
  );
  if (chosen == null) return;
  await ref
      .read(versionRepositoryProvider)
      .setLook(label, icon: chosen.icon, picture: chosen.picture);
}

class _LookDialog extends StatelessWidget {
  const _LookDialog({required this.label, required this.current});

  final String label;
  final VersionLook current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget choice({
      required String text,
      required Widget leading,
      required bool selected,
      required VersionLook look,
    }) =>
        ChoiceChip(
          avatar: leading,
          label: Text(text),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => Navigator.of(context).pop(look),
        );

    return AlertDialog(
      title: Text('How "$label" looks when folded'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Where a song\'s versions do not fit beside it, they fold into '
              'squares. This is what every "$label" square shows.',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                choice(
                  text: 'Initials',
                  leading: Text(versionInitials(label), style: const TextStyle(fontWeight: FontWeight.w600)),
                  selected: current.isNone,
                  look: VersionLook.none,
                ),
                choice(
                  text: "The artist's picture",
                  leading: const Icon(Icons.person_outline, size: 18),
                  selected: current.picture == lookFromArtist,
                  look: const VersionLook(picture: lookFromArtist),
                ),
                choice(
                  text: "The album's picture",
                  leading: const Icon(Icons.album_outlined, size: 18),
                  selected: current.picture == lookFromAlbum,
                  look: const VersionLook(picture: lookFromAlbum),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Or an icon', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final MapEntry(key: name, value: icon) in versionIcons.entries)
                  IconButton(
                    key: ValueKey('look-$name'),
                    tooltip: name.replaceAll('_', ' '),
                    isSelected: current.picture == null && current.icon == name,
                    style: IconButton.styleFrom(
                      backgroundColor: current.picture == null && current.icon == name
                          ? scheme.primaryContainer
                          : null,
                    ),
                    onPressed: () => Navigator.of(context).pop(VersionLook(icon: name)),
                    icon: Icon(icon),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
