import 'package:flutter/material.dart';

import 'edit_widgets.dart';
import '../../l10n/tr.dart';

/// The "Copyright" block of an album's or a song's editor: which franchise it is
/// from.
///
/// The choice is held by the editor and written with its Save, like the album
/// artist and the album a song is on -- it is a field of the thing being edited,
/// not a list of things that belong to it.
class CopyrightFieldSection extends StatelessWidget {
  const CopyrightFieldSection({
    super.key,
    required this.subtitle,
    required this.name,
    required this.onChoose,
    required this.onClear,
    this.followedName,
    this.followedLabel = 'Follows its album',
    this.enabled = true,
  });

  final String subtitle;

  /// The franchise it was filed under itself, if it was.
  final String? name;

  /// The franchise it follows instead, when it has none of its own -- a song
  /// takes its album's. Said so the editor does not claim a song is unfiled when
  /// it is in a franchise already.
  final String? followedName;
  final String followedLabel;

  final bool enabled;
  final VoidCallback onChoose;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    final String text;
    var isMuted = false;
    if (name != null) {
      text = name!;
    } else if (followedName != null) {
      text = '${tr(followedLabel)}: $followedName';
      isMuted = true;
    } else {
      text = tr('Not filed under any copyright');
      isMuted = true;
    }

    return EditSection(
      title: tr('Copyright'),
      subtitle: subtitle,
      child: Row(
        children: [
          Icon(Icons.copyright_outlined, size: 20, color: isMuted ? muted : null),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: isMuted ? muted : null),
            ),
          ),
          if (name != null)
            IconButton(
              tooltip: tr('Clear'),
              onPressed: enabled ? onClear : null,
              icon: const Icon(Icons.close, size: 18),
            ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: enabled ? onChoose : null,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(name == null ? tr('Choose') : tr('Change')),
          ),
        ],
      ),
    );
  }
}
