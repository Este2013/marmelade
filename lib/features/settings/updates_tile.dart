import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../app/screen_size.dart';
import '../../core/changelog/changelog.dart';
import '../../services/updates/update_controller.dart';
import '../../services/updates/update_service.dart';
import 'changelog_dialog.dart';

/// The version, and whether there is a newer one.
///
/// The app looks by itself once a day unless that is switched off. Downloading
/// and installing only ever happen when they are asked for.
class UpdatesTile extends ConsumerWidget {
  const UpdatesTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(appVersionProvider).value;
    final beta = ref.watch(updateChannelProvider);
    final update = ref.watch(updateControllerProvider);

    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.system_update_alt),
          title: Text(
            version == null ? 'marmelade' : 'marmelade $version',
          ),
          subtitle: Text(_subtitle(update.status)),
          trailing: update.phase == UpdatePhase.checking
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : OutlinedButton(
                  onPressed: update.busy
                      ? null
                      : ref.read(updateControllerProvider.notifier).check,
                  child: const Text('Check for updates'),
                ),
        ),
        if (update.available != null)
          Padding(
            padding: EdgeInsets.fromLTRB(isCompact(context) ? 16 : 56, 0, 16, 12),
            child: Builder(
              builder: (context) {
                final scheme = Theme.of(context).colorScheme;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: UpdateOffer(color: scheme.onPrimaryContainer),
                );
              },
            ),
          ),
        SwitchListTile(
          secondary: const Icon(Icons.update),
          title: const Text('Look for updates automatically'),
          subtitle: const Text(
            'Asks GitHub once a day. Nothing is downloaded until you say so.',
          ),
          value: ref.watch(automaticUpdateCheckProvider),
          onChanged: (value) =>
              ref.read(automaticUpdateCheckProvider.notifier).set(value),
        ),
        ListTile(
          leading: const Icon(Icons.history),
          title: const Text('Release notes'),
          subtitle: Text(
            version == null
                ? 'What each version changed.'
                : 'What changed in $version, and in every version before it.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            final current = ref.read(currentChangesProvider).value;
            showChangelog(
              context,
              versions: current == null ? null : [current],
              title: current == null
                  ? 'Release history'
                  : 'What is new in ${current.version}',
              subtitle: current == null
                  ? null
                  : 'The version you are running.',
            );
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.science_outlined),
          title: const Text('Include pre-releases'),
          subtitle: const Text(
            'Offers betas as well as finished releases.',
          ),
          value: beta,
          onChanged: (value) =>
              ref.read(updateChannelProvider.notifier).set(value),
        ),
      ],
    );
  }

  /// What the check last said, in one line.
  String _subtitle(UpdateStatus? status) => switch (status) {
        null => 'See whether there is a newer version.',
        UpToDate() => 'This is the newest release.',
        UpdateAvailable(:final latest) => 'Version $latest is available.',
        // Said plainly, because "could not check" and "up to date" are
        // different answers and only one of them is known.
        UpdateCheckFailed(:final reason) => reason,
      };
}

/// The update on offer, in a window of its own: where the notice at startup
/// leads.
Future<void> showUpdateDialog(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final update = ref.watch(updateControllerProvider);
          final idle = update.phase == UpdatePhase.idle;
          return AlertDialog(
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: UpdateOffer(
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
            actions: [
              if (idle && update.available != null)
                TextButton(
                  onPressed: () {
                    ref.read(updateControllerProvider.notifier).skip();
                    Navigator.of(context).pop();
                  },
                  child: const Text('Skip this version'),
                ),
              // The download goes on without the window, and can be found
              // again under Settings > About.
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(idle ? 'Not now' : 'Hide'),
              ),
            ],
          );
        },
      ),
    );

/// What a new version brings, and the way to get it.
class UpdateOffer extends ConsumerWidget {
  const UpdateOffer({super.key, required this.color});

  /// For the text, which stands on different backgrounds.
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateControllerProvider);
    final available = update.available;
    if (available == null) return const SizedBox.shrink();
    final upcoming = ref.watch(upcomingChangesProvider).value ?? const [];
    final updates = ref.read(updateControllerProvider.notifier);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: color);
    final asset = available.asset;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.download_outlined, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'marmelade ${available.latest} is out',
                style: theme.textTheme.titleSmall?.copyWith(color: color),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // The published changelog when there is one, and GitHub's generated
        // notes otherwise: a hand-written line about what changed beats a list
        // of commit subjects, but a list of commit subjects beats nothing.
        if (upcoming.isNotEmpty)
          _UpcomingSummary(versions: upcoming, color: color)
        else if (available.notes != null)
          Text(
            plainNotes(available.notes!),
            maxLines: 8,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
        const SizedBox(height: 10),
        if (update.busy) ...[
          LinearProgressIndicator(
            value: update.phase == UpdatePhase.downloading
                ? update.progress
                : null,
          ),
          const SizedBox(height: 8),
        ],
        if (_explain(update) case final text?) ...[
          Text(text, style: small),
          const SizedBox(height: 10),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (update.phase == UpdatePhase.ready)
              FilledButton.icon(
                onPressed: updates.install,
                icon: const Icon(Icons.restart_alt, size: 16),
                label: Text(update.closesApp ? 'Restart and update' : 'Install'),
              )
            else if (update.phase == UpdatePhase.downloading)
              OutlinedButton(
                onPressed: updates.cancel,
                child: const Text('Stop'),
              )
            else if (!update.busy && asset != null)
              FilledButton.icon(
                onPressed: updates.download,
                icon: const Icon(Icons.download, size: 16),
                label: Text('Update (${(asset.size / (1024 * 1024)).ceil()} MB)'),
              ),
            // Always there when the update cannot be made from here, or did
            // not work.
            if (!update.busy && (asset == null || update.problem != null))
              OutlinedButton.icon(
                onPressed: () => launchUrl(Uri.parse(available.url)),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open the release'),
              ),
          ],
        ),
      ],
    );
  }

  static String? _explain(UpdateState update) => switch (update.phase) {
        _ when update.problem != null => update.problem,
        UpdatePhase.downloading =>
          'Downloading, ${(update.progress * 100).floor()}%',
        UpdatePhase.preparing => 'Checking that it works on this device…',
        UpdatePhase.installing => 'Installing…',
        UpdatePhase.ready when update.closesApp =>
          'Ready. Marmelade closes, and opens again by itself. A copy of your '
              'library is kept.',
        _ => null,
      };
}

/// Release notes without the Markdown GitHub keeps them in: this is a preview,
/// and a heading of its own would take one of its few lines.
@visibleForTesting
String plainNotes(String markdown) => markdown
    .replaceAll('\r\n', '\n')
    .replaceAll(RegExp(r'^#+ .*\n*', multiLine: true), '')
    .replaceAll(RegExp(r'^[-*] ', multiLine: true), '• ')
    .replaceAll('**', '')
    .replaceAll('`', '')
    .replaceAll(RegExp(r'\n{2,}'), '\n')
    .trim();

/// What the versions ahead of this one bring, in the update banner.
class _UpcomingSummary extends StatelessWidget {
  const _UpcomingSummary({required this.versions, required this.color});

  final List<ReleaseNotes> versions;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Flattened across versions: someone three releases behind wants to know
    // what they are getting, not which release each line came from.
    final changes = [for (final version in versions) ...version.changes];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final change in changes.take(4))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '• ${change.text}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: () => showChangelog(
            context,
            versions: versions,
            title: 'What an update brings',
            subtitle: changes.length > 4
                ? '${changes.length} changes across '
                    '${versions.length} version${versions.length == 1 ? '' : 's'}'
                : null,
          ),
          child: Text(
            changes.length > 4 ? 'All ${changes.length} changes' : 'Details',
          ),
        ),
      ],
    );
  }
}
