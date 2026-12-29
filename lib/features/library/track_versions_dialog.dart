import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/library_views.dart';
import '../../domain/models/versions.dart';
import '../../l10n/tr.dart';

/// A song's other versions: the original, its instrumental, its remixes --
/// wherever in the library they are -- each one a click away from playing.
Future<void> showTrackVersions(BuildContext context, int trackId) =>
    showDialog<void>(
      context: context,
      builder: (_) => _TrackVersionsDialog(trackId: trackId),
    );

class _TrackVersionsDialog extends ConsumerWidget {
  const _TrackVersionsDialog({required this.trackId});

  final int trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final versions = ref.watch(trackVersionsProvider(trackId)).value;
    final groups = [
      for (final g in versions?.$1 ?? const <VersionGroupRow>[])
        if (g.kind == versionsKind) g,
    ];
    final members = [
      for (final m in versions?.$2 ?? const <VersionMemberRow>[])
        if (groups.any((g) => g.id == m.groupId)) m,
    ];

    return AlertDialog(
      title: Text(groups.isEmpty ? tr('Versions') : tr('Versions of {0}', [groups.first.name])),
      content: SizedBox(
        width: 520,
        child: versions == null
            ? const Center(child: CircularProgressIndicator())
            : members.isEmpty
                ? Text(tr('This song has no other versions.'))
                : FutureBuilder<List<TrackRow>>(
                    future: ref
                        .read(libraryRepositoryProvider)
                        .tracksByIds([for (final m in members) m.trackId]),
                    builder: (context, snapshot) {
                      final rows = {for (final t in snapshot.data ?? const <TrackRow>[]) t.id: t};
                      if (snapshot.data == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      return ListView(
                        shrinkWrap: true,
                        children: [
                          for (final m in members)
                            if (rows[m.trackId] case final t?)
                              ListTile(
                                key: ValueKey('version-${t.id}'),
                                selected: t.id == trackId,
                                leading: Icon(t.id == trackId ? Icons.graphic_eq : Icons.play_arrow),
                                title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  [
                                    if (t.mainCredits.isNotEmpty) t.mainCredits.map((c) => c.name).join(', '),
                                    ?t.albumTitle,
                                  ].join('  ·  '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Text(
                                  m.variant ?? originalLabel,
                                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                                ),
                                onTap: () {
                                  ref.read(playerProvider.notifier).playAll([t.id]);
                                  Navigator.of(context).pop();
                                },
                              ),
                        ],
                      );
                    },
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}
