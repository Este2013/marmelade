import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../data/db/enums.dart' show QueueSource;
import '../domain/models/versions.dart';
import '../l10n/tr.dart';

/// A page's Play button. It plays everything in the page's order; when the
/// page's songs have versions, a chevron beside it plays just one of them --
/// the originals, or every Instrumental -- in the same order.
class PlayVersionsButton extends ConsumerWidget {
  const PlayVersionsButton({
    super.key,
    required this.trackIds,
    this.choices = const [],
    required this.source,
    this.sourceRefId,
  });

  final List<int> trackIds;

  /// From [versionChoices]; empty for a plain Play button.
  final List<VersionChoice> choices;
  final QueueSource source;
  final int? sourceRefId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    void play(List<int> ids) => player.playAll(ids, source: source, sourceRefId: sourceRefId);

    final button = FilledButton.icon(
      onPressed: trackIds.isEmpty ? null : () => play(trackIds),
      icon: const Icon(Icons.play_arrow),
      label: Text(tr('Play')),
      style: choices.isEmpty
          ? null
          : FilledButton.styleFrom(
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(left: Radius.circular(20)),
              ),
            ),
    );
    if (choices.isEmpty) return button;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        const SizedBox(width: 2),
        Builder(
          builder: (context) => Tooltip(
            message: tr('Play one version'),
            child: FilledButton(
              key: const Key('play-version'),
              onPressed: () async {
                final box = context.findRenderObject()! as RenderBox;
                final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
                final at = RelativeRect.fromRect(
                  Rect.fromPoints(
                    box.localToGlobal(box.size.bottomLeft(Offset.zero), ancestor: overlay),
                    box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
                  ),
                  Offset.zero & overlay.size,
                );
                final chosen = await showMenu<VersionChoice>(
                  context: context,
                  position: at,
                  items: [
                    for (final choice in choices)
                      PopupMenuItem(
                        value: choice,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                choice.label == null
                                    ? tr('The originals')
                                    : tr('Every {0} version', [choice.label]),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Text(
                              '${choice.trackIds.length}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
                if (chosen != null) play(chosen.trackIds);
              },
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(36, 40),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
                ),
              ),
              child: const Icon(Icons.expand_more, size: 20),
            ),
          ),
        ),
      ],
    );
  }
}
