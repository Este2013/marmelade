import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:intl/intl.dart' show DateFormat;
import 'package:marmelade_control/marmelade_control.dart';

import '../../app/providers.dart' show artworkFileProvider;
import '../../services/control/control_service.dart';
import '../../services/control/edits/change_service.dart';
import '../../services/control/edits/operation.dart' show DriftError;
import '../../l10n/tr.dart';

/// Undoes change [id], asking first when something was edited since -- the
/// one case where undoing would throw a later edit away. Says how it went in
/// a snack bar. Used by the Activity list and by the shell's "Undo".
Future<void> undoChange(BuildContext context, WidgetRef ref, int id) async {
  final messenger = ScaffoldMessenger.of(context);
  final service = ref.read(changeServiceProvider);
  try {
    await service.undo(id);
    messenger.showSnackBar(SnackBar(content: Text(tr('Undone'))));
  } on DriftError catch (e) {
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Changed since')),
        content: Text(tr('{0} Undoing anyway puts it back as it was before the app\'s change, and what was done to it since is lost.', [e.message])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Leave it'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Undo anyway'))),
        ],
      ),
    );
    if (go != true) return;
    try {
      await service.undo(id, force: true);
      messenger.showSnackBar(SnackBar(content: Text(tr('Undone'))));
    } on ChangeProblems catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Could not undo it: {0}', [e]))));
    }
  } on ChangeProblems catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Could not undo it: {0}', [e]))));
  }
}

/// Settings > Connections > Activity: what apps asked for, what they did,
/// and the way to approve, reject or take any of it back.
class ActivitySection extends ConsumerStatefulWidget {
  const ActivitySection({super.key});

  @override
  ConsumerState<ActivitySection> createState() => _ActivitySectionState();
}

class _ActivitySectionState extends ConsumerState<ActivitySection> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    // Review on a proposal's snack bar brings this into view.
    ref.listen(showActivityProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _key.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
        }
      });
    });

    final theme = Theme.of(context);
    final activity = ref.watch(controlActivityProvider);
    final announce = ref.watch(announceAppliedChangesProvider);
    final changes = activity.value ?? const <ChangeDto>[];

    return Column(
      key: _key,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Activity'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          tr('What apps changed. All of it can be undone.'),
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.surfaceContainer,
          child: Column(
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: Text(tr('Tell me when an app changes something')),
                subtitle: Text(tr('A message with Undo, each time.')),
                value: announce,
                onChanged: (on) => ref.read(announceAppliedChangesProvider.notifier).set(on),
              ),
              if (changes.isEmpty)
                ListTile(
                  leading: Icon(Icons.history),
                  title: Text(tr('Nothing yet')),
                  subtitle: Text(tr('Changes apps make or propose are listed here.')),
                ),
            ],
          ),
        ),
        // Each change a card of its own, under the switch rather than inside
        // its card: one long card with thin rules between the entries read as
        // one block of text, and where one change ended was hard to see.
        for (final change in changes) ...[
          const SizedBox(height: 8),
          _ChangeTile(key: ValueKey('change-${change.id}'), change: change),
        ],
      ],
    );
  }
}

/// One change, as a card: who and when on the first line, with what can be
/// done about it at the end of that line -- Approve and Reject while it
/// waits, Undo once it is done -- and what it does underneath.
///
/// The action takes the place of the status: a change that can be undone is
/// done, so a "Done" label beside an Undo button on a line of its own said the
/// same thing twice, a line taller. A change nothing more can be done to
/// (rejected, undone, failed, withdrawn) keeps its status there instead.
class _ChangeTile extends ConsumerStatefulWidget {
  const _ChangeTile({super.key, required this.change});

  final ChangeDto change;

  @override
  ConsumerState<_ChangeTile> createState() => _ChangeTileState();
}

class _ChangeTileState extends ConsumerState<_ChangeTile> {
  var _busy = false;

  static DateFormat get _when => DateFormat('d MMM, HH:mm', appLanguage == AppLanguage.english ? null : appLanguage.code);

  Future<void> _run(Future<void> Function() step) async {
    setState(() => _busy = true);
    try {
      await step();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approve() => _run(() async {
        try {
          await ref.read(changeServiceProvider).approve(widget.change.id);
        } on ChangeProblems catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('It cannot be done any more: {0}', [e]))));
        }
      });

  Future<void> _reject() => _run(() async {
        await ref.read(changeServiceProvider).reject(widget.change.id);
      });

  Future<void> _undo() => _run(() => undoChange(context, ref, widget.change.id));

  (String, Color) _status(ColorScheme scheme) => switch (widget.change.status) {
        ChangeStatus.pending => (tr('Waiting for you'), scheme.tertiary),
        ChangeStatus.applied => (tr('Done'), scheme.primary),
        ChangeStatus.rejected => (tr('Rejected'), scheme.onSurfaceVariant),
        ChangeStatus.failed => (tr('Failed'), scheme.error),
        ChangeStatus.undone => (tr('Undone'), scheme.onSurfaceVariant),
        ChangeStatus.withdrawn => (tr('Withdrawn by the app'), scheme.onSurfaceVariant),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final change = widget.change;
    final (label, colour) = _status(scheme);
    final pending = change.status == ChangeStatus.pending;
    final applied = change.status == ChangeStatus.applied;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    const compact = VisualDensity(horizontal: -2, vertical: -2);

    // What sits at the end of the first line: the action when there is one,
    // the status when there is not.
    final trailing = <Widget>[
      if (pending) ...[
        Text(label, style: theme.textTheme.labelMedium?.copyWith(color: colour)),
        const SizedBox(width: 8),
        TextButton(
          style: TextButton.styleFrom(visualDensity: compact),
          onPressed: _busy ? null : _reject,
          child: Text(tr('Reject')),
        ),
        if (change.error == null) ...[
          const SizedBox(width: 4),
          FilledButton(
            style: FilledButton.styleFrom(visualDensity: compact),
            onPressed: _busy ? null : _approve,
            child: Text(tr('Approve')),
          ),
        ],
      ] else if (applied)
        Tooltip(
          message: tr('Done. Undo puts it back as it was'),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(visualDensity: compact),
            onPressed: _busy ? null : _undo,
            icon: const Icon(Icons.undo, size: 18),
            label: Text(tr('Undo')),
          ),
        )
      else
        Text(label, style: theme.textTheme.labelMedium?.copyWith(color: colour)),
    ];

    // The edge says what state it is in at a glance down the list: waiting is
    // the tertiary colour and tinted, failed is the error colour, anything
    // else a quiet outline.
    final edge = switch (change.status) {
      ChangeStatus.pending => scheme.tertiary,
      ChangeStatus.failed => scheme.error,
      _ => scheme.outlineVariant.withValues(alpha: 0.6),
    };

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: pending ? Color.alphaBlend(scheme.tertiaryContainer.withValues(alpha: 0.25), scheme.surfaceContainer) : scheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: edge)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // At least a button's height, so a row with a status and a row
            // with a button line their text up the same way.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(
                children: [
                  Icon(Icons.smart_toy_outlined, size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${change.client} · ${_when.format(change.createdAt.toLocal())}',
                      style: theme.textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ...trailing,
                ],
              ),
            ),
            if (change.summary != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text('"${change.summary}"', style: theme.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
              ),
            const SizedBox(height: 2),
            for (final op in change.ops.take(12))
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: muted),
                    Expanded(
                      child: Text(
                        op.noop ? tr('{0} (already so)', [op.description]) : op.description,
                        style: op.noop ? muted : theme.textTheme.bodyMedium,
                      ),
                    ),
                    if (op.picture case final picture?) _PicturePreview(storedPath: picture.storedPath),
                  ],
                ),
              ),
            if (change.ops.length > 12) Text(tr('…and {0} more', [change.ops.length - 12]), style: muted),
            if (pending && change.tier == PolicyTier.mergeSplitDelete) ...[
              const SizedBox(height: 4),
              Text(tr('Can be undone afterwards: everything comes back exactly as it was.'), style: muted),
            ],
            if (change.error != null) ...[
              const SizedBox(height: 4),
              Text(change.error!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The picture an operation will set, as it was stored when proposed: what
/// approving puts in place.
class _PicturePreview extends ConsumerWidget {
  const _PicturePreview({required this.storedPath});

  final String storedPath;

  static const _side = 64.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = ref.watch(artworkFileProvider(storedPath));
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox.square(
          dimension: _side,
          child: file == null
              ? ColoredBox(
                  color: scheme.surfaceContainerHighest,
                  child: Icon(Icons.image_not_supported_outlined, color: scheme.onSurfaceVariant),
                )
              : Image.file(
                  file,
                  fit: BoxFit.cover,
                  cacheWidth: (_side * MediaQuery.devicePixelRatioOf(context)).round(),
                  semanticLabel: tr('The picture it sets'),
                ),
        ),
      ),
    );
  }
}
