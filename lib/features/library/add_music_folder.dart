import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../data/indexer/library_indexer.dart';
import 'music_access.dart';
import 'scan_dialog.dart';
import '../../l10n/tr.dart';

/// Asks for a folder and indexes it.
///
/// Lives here rather than inside the settings page because adding the first
/// folder is not a settings task -- it is the whole of what a new install has
/// to do, and the place it is asked for is the empty library staring back at
/// the person. Both entry points run the same flow so a folder added from
/// either is reported the same way.
Future<void> pickAndAddMusicFolder(BuildContext context, WidgetRef ref) async {
  final String? path;
  try {
    path = await pickFolder(confirmButtonText: tr('Add to library'));
  } on PlatformException catch (error, stack) {
    AppLog.instance.warn('could not use the picked folder', tag: 'library', error: error, stack: stack);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('That folder cannot be read as files. Pick one on this device or its memory card.')),
      ),
    );
    return;
  }
  if (path == null) return;

  if (!context.mounted || !await allowMusicAccess(context)) return;
  if (!context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  final jobs = ref.read(indexProgressProvider.notifier);
  try {
    final outcome = await withScanDialog(context, () => jobs.addFolder(path!));
    if (outcome != null) reportScanOutcome(messenger, [outcome]);
  } catch (error, stack) {
    AppLog.instance.error('could not add the folder', tag: 'library', error: error, stack: stack);
    messenger.showSnackBar(SnackBar(content: Text(tr('Adding the folder did not work: {0}', [error]))));
  }
}

/// Reports what a scan did, including what it wants reviewed.
void showScanOutcome(BuildContext context, List<IndexOutcome> outcomes) =>
    reportScanOutcome(ScaffoldMessenger.of(context), outcomes);

/// [showScanOutcome] for a caller that cannot count on still being on screen
/// when the scan ends -- a button that goes away *because* the scan fixed what
/// it was there for has no context left to ask.
void reportScanOutcome(
  ScaffoldMessengerState messenger,
  List<IndexOutcome> outcomes,
) {
  if (outcomes.isEmpty) return;
  if (outcomes.every((outcome) => outcome.storageAway)) {
    messenger.showSnackBar(
      SnackBar(content: Text(tr('The memory card with your music is not in this device.'))),
    );
    return;
  }
  var added = 0, moved = 0, missing = 0, pending = 0, tracks = 0;
  for (final outcome in outcomes) {
    added += outcome.filesAdded;
    moved += outcome.filesMoved;
    missing += outcome.filesMissing;
    pending += outcome.pendingCredits;
    tracks += outcome.tracksCreated;
  }

  final parts = <String>[
    if (tracks > 0) tr('{0} new {0:track|tracks}', [tracks]),
    // Moves are worth reporting: it is the app telling the user it noticed
    // their reorganisation rather than silently duplicating everything.
    if (moved > 0) tr('{0} moved', [moved]),
    if (missing > 0) tr('{0} missing', [missing]),
    if (pending > 0) tr('{0} to review', [pending]),
  ];

  messenger.showSnackBar(SnackBar(
    content: Text(
      parts.isEmpty
          ? tr('Library is up to date')
          : tr('Scanned {0} · {1}', [countOf(added, 'file'), parts.join(' · ')]),
    ),
  ));
}
