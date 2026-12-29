import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/os/platform_support.dart';
import '../../l10n/tr.dart';

/// Asks for access to the music files, and says where to allow it when Android
/// no longer asks. True when they can be read.
Future<bool> allowMusicAccess(BuildContext context) async {
  if (await ensureMusicAccess()) return true;
  if (!context.mounted) return false;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(tr('Marmelade may not read your music.')),
      duration: Duration(seconds: 10),
      persist: false,
      action: SnackBarAction(label: tr('Settings'), onPressed: openAppSettings),
    ),
  );
  return false;
}

bool _asking = false;

/// Asks again for access that was given before and is gone. As the app starts,
/// and when a song fails to play. True when it was missing.
///
/// Without it every song fails, one at a time, with nothing to say why.
Future<bool> restoreMusicAccess(BuildContext context, WidgetRef ref) async {
  if (!Platform.isAndroid) return false;
  if (_asking) return true;
  if (await hasMusicAccess()) return false;
  // From the database itself: a provider nothing listens to yet has no answer.
  final db = ref.read(databaseProvider);
  final folder = await (db.select(db.libraryFolders)..limit(1)).getSingleOrNull();
  if (folder == null || !context.mounted) return false;

  _asking = true;
  try {
    final allow = await showDialog<bool>(
      context: context,
      builder: (context) => const MusicAccessDialog(),
    );
    if (allow != true || !context.mounted) return true;
    if (!await allowMusicAccess(context)) return true;

    // A scan in the meantime saw none of the files.
    final missing = await ref.read(missingFilesRepositoryProvider).summary();
    if (missing.tracks > 0) {
      await ref.read(indexProgressProvider.notifier).refreshAll();
    }
    return true;
  } finally {
    _asking = false;
  }
}

class MusicAccessDialog extends StatelessWidget {
  const MusicAccessDialog({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.library_music_outlined),
    title: Text(tr('Let Marmelade read your music')),
    content: Text(
      tr('Android took the access away, so nothing can play. Your library is still here.'),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Not now'))),
      FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Allow'))),
    ],
  );
}
