import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../core/os/platform_support.dart';
import '../../data/transfer/bundle_audio.dart';
import '../../data/transfer/library_sync.dart';
import '../../data/transfer/transfer_bundle.dart';
import '../../data/transfer/transfer_report.dart';
import '../../widgets/time_text.dart';
import '../../widgets/info_button.dart';
import '../library/add_music_folder.dart';
import '../nearby/nearby_dialog.dart';
import '../../l10n/tr.dart';

/// Settings for using marmelade on more than one computer.
///
/// The problem it solves, in the user's words: music gets downloaded and
/// tagged at work, the files are copied home, and none of the tagging comes
/// with them. So this offers three shapes of the same thing --
///
///   * **Export** a bundle to a folder, to carry on a stick or attach to an
///     email.
///   * **Import** one someone handed you, previewed before anything is
///     written.
///   * **Share through a folder**, which is the one to use every day: point
///     both computers at the same folder and press one button on each. Put
///     that folder inside Drive, Dropbox or OneDrive and the cloud client
///     does the moving, which is why there is no account to sign into here.
///
/// Audio files are opt-in throughout. Metadata is a couple of megabytes; the
/// music is not, and a shared folder is often on a metered connection.
class TransferSection extends ConsumerWidget {
  const TransferSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folder = ref.watch(syncFolderProvider);
    final progress = ref.watch(transferProgressProvider);
    final identity = ref.watch(machineIdentityProvider).value;
    final peers = ref.watch(syncPeersProvider).value ?? const <SyncPeer>[];
    final busy = progress != null;

    final shared = _Section(
      title: tr('Another computer'),
      subtitle:
          tr('Take your tags, ratings and playlists along.'),
      children: [
        ListTile(
          leading: const Icon(Icons.computer_outlined),
          title: Text(tr('This computer')),
          subtitle: Text(identity == null ? tr('Working it out...') : tr('Shared as "{0}"', [identity.machineName])),
          trailing: IconButton(tooltip: tr('Rename this computer'), onPressed: identity == null || busy ? null : () => _rename(context, ref, identity.machineName), icon: const Icon(Icons.edit_outlined)),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.folder_shared_outlined),
          title: InfoTitle(
            tr('Shared folder'),
            text: tr('Pick a folder that all your devices can see, like one in Google Drive, Dropbox or OneDrive. Each device leaves its library there for the others to read.'),
            scene: InfoScene.transfer,
          ),
          subtitle: Text(folder.isEmpty ? tr('Not sharing yet.') : folder),
          trailing: folder.isEmpty
              ? null
              : IconButton(tooltip: tr('Stop sharing through this folder'), onPressed: busy ? null : () => ref.read(syncFolderProvider.notifier).set(''), icon: const Icon(Icons.link_off)),
        ),
        if (folder.isNotEmpty) ...[
          for (final peer in peers.where((p) => !p.isSelf)) _PeerTile(peer: peer),
          if (peers.where((p) => !p.isSelf).isEmpty)
            ListTile(
              leading: Icon(Icons.hourglass_empty),
              title: Text(tr('No other computers yet')),
              subtitle: Text(
                tr('Share from the other one to see it here.'),
              ),
            ),
          const _LastSharedTile(),
        ],
        if (progress != null) _TransferProgressTile(progress: progress),
        const Divider(height: 1),
        SwitchListTile(
          secondary: const Icon(Icons.image_outlined),
          title: Text(tr('Include artwork')),
          subtitle: Text(
            tr('Pictures you chose by hand.'),
          ),
          value: ref.watch(syncArtworkProvider),
          onChanged: busy ? null : (value) => ref.read(syncArtworkProvider.notifier).set(value),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.home_outlined),
          title: Text(tr('Include home layout')),
          subtitle: Text(tr('Sections and collections.')),
          value: ref.watch(syncHomeProvider),
          onChanged: busy ? null : (value) => ref.read(syncHomeProvider.notifier).set(value),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.audio_file_outlined),
          title: Text(tr('Include the music files')),
          subtitle: Text(tr('As big as the music itself!')),
          value: ref.watch(syncAudioProvider),
          onChanged: busy ? null : (value) => ref.read(syncAudioProvider.notifier).set(value),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (folder.isEmpty)
                FilledButton.icon(onPressed: busy ? null : () => _pickFolder(context, ref), icon: const Icon(Icons.folder_shared_outlined), label: Text(tr('Share through a folder')))
              else
                FilledButton.icon(onPressed: busy ? null : () => _shareNow(context, ref), icon: const Icon(Icons.sync), label: Text(tr('Share now'))),
              OutlinedButton.icon(onPressed: busy ? null : () => _exportOnce(context, ref), icon: const Icon(Icons.drive_file_move_outline), label: Text(tr('Export to a folder'))),
              OutlinedButton.icon(onPressed: busy ? null : () => importLibrary(context, ref), icon: const Icon(Icons.file_download_outlined), label: Text(tr('Import from a folder'))),
              if (folder.isNotEmpty) TextButton.icon(onPressed: busy ? null : () => _pickFolder(context, ref), icon: const Icon(Icons.edit_outlined), label: Text(tr('Change folder'))),
            ],
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(
          title: tr('Nearby devices'),
          subtitle: tr('Send songs over Wi-Fi, with everything about them.'),
          children: [
            ListTile(
              leading: const Icon(Icons.devices_outlined),
              title: Text(tr('Find a phone or computer')),
              subtitle: Text(tr('See what each one has, and copy songs either way.')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showNearbyDialog(context),
            ),
          ],
        ),
        const SizedBox(height: 28),
        shared,
      ],
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, String current) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(initialName: current),
    );
    if (name == null || name.trim().isEmpty) return;

    await ref.read(librarySyncProvider).rename(name);
    ref.invalidate(machineIdentityProvider);
  }

  Future<void> _pickFolder(BuildContext context, WidgetRef ref) async {
    final path = await pickFolder(confirmButtonText: tr('Share through this folder'));
    if (path == null) return;
    await ref.read(syncFolderProvider.notifier).set(path);
    ref.invalidate(syncPeersProvider);
  }

  Future<void> _shareNow(BuildContext context, WidgetRef ref) async {
    try {
      final outcome = await ref.read(transferProgressProvider.notifier).shareNow();
      if (!context.mounted || outcome == null) return;
      ref.invalidate(syncPeersProvider);
      await _showOutcome(context, outcome);
    } catch (error) {
      if (context.mounted) await _showFailure(context, error);
    }
  }

  Future<void> _exportOnce(BuildContext context, WidgetRef ref) async {
    final path = await pickFolder(confirmButtonText: tr('Export here'));
    if (path == null) return;

    try {
      final report = await ref.read(transferProgressProvider.notifier).exportTo(path);
      if (!context.mounted || report == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Exported {0} and {1} ({2}) to {3}', [pluralize(report.tracks, 'track'), pluralize(report.playlists, 'playlist'), _bytes(report.bytes), p.basename(report.path)]),
          ),
        ),
      );
    } catch (error) {
      if (context.mounted) await _showFailure(context, error);
    }
  }

  Future<void> _showOutcome(BuildContext context, SyncOutcome outcome) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Shared')),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(outcome.summarize()),
            if (outcome.problems.isNotEmpty) ...[const SizedBox(height: 14), for (final problem in outcome.problems) Text(problem, style: TextStyle(color: Theme.of(context).colorScheme.error))],
            if (outcome.missingTracks.isNotEmpty) ...[const SizedBox(height: 14), _MissingTracks(missing: outcome.missingTracks)],
          ],
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Done')))],
    ),
  );

}

/// Reads a bundle, shows what it would change, and only then applies it.
///
/// For the settings and for the setup page, where bringing a library over is
/// one of the two ways to start.
Future<void> importLibrary(BuildContext context, WidgetRef ref) async {
  final path = await pickFolder(confirmButtonText: tr('Import from here'));
  if (path == null) return;

  final file = File(p.join(path, transferBundleFileName));
  if (!await file.exists()) {
    if (!context.mounted) return;
    await _showFailure(
      context,
      tr('There is no {0} in that folder. Pick the folder a bundle was exported into -- or, in a shared folder, one of the folders under "machines".', [transferBundleFileName]),
    );
    return;
  }

  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _ImportDialog(path: path),
  );
  if (context.mounted) ref.invalidate(syncPeersProvider);
}

Future<void> _showFailure(BuildContext context, Object error) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(tr('That did not work')),
    content: Text('$error'),
    actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK'))],
  ),
);

/// Asks for this computer's name.
///
/// Its own [StatefulWidget] rather than a bare [TextEditingController] built
/// beside the `showDialog` call: a dialog's exit transition keeps its content
/// mounted (and painting) for the length of the animation after `pop`, and
/// disposing the controller the moment `showDialog`'s future resolves --
/// which is before that animation finishes -- used to reach a `TextField`
/// still using it, which is exactly the "used after dispose()" this fixes.
/// Owning the controller here instead means Flutter disposes it when the
/// widget is actually unmounted, not a guess at when that might be.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Name this computer')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(border: OutlineInputBorder(), helperText: tr('Only used to tell the computers apart.')),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
        FilledButton(onPressed: () => Navigator.of(context).pop(_controller.text), child: Text(tr('Rename'))),
      ],
    );
  }
}

/// Another computer in the shared folder.
class _PeerTile extends ConsumerWidget {
  const _PeerTile({required this.peer});

  final SyncPeer peer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = peer.counts;
    final parts = [
      pluralize((counts['tracks'] as int?) ?? 0, 'track'),
      if (((counts['playlists'] as int?) ?? 0) > 0) pluralize(counts['playlists'] as int, 'playlist'),
      if (peer.hasAudio) tr('with music files'),
    ];

    return ListTile(
      leading: Icon(peer.isUpToDate ? Icons.cloud_done_outlined : Icons.cloud_download_outlined, color: peer.isUpToDate ? null : Theme.of(context).colorScheme.primary),
      title: Text(peer.origin.machineName),
      subtitle: Text(
        [...parts, tr('shared {0}', [_when(peer.exportedAt)]), if (!peer.isUpToDate) tr('not read yet')].join(' · '),
      ),
    );
  }
}

/// When this computer last shared, so "did it work" has an answer.
class _LastSharedTile extends ConsumerWidget {
  const _LastSharedTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = ref.watch(lastSharedAtProvider).value ?? '';
    if (stored.isEmpty) return const SizedBox.shrink();
    final when = DateTime.tryParse(stored);
    if (when == null) return const SizedBox.shrink();

    return ListTile(leading: const Icon(Icons.history), dense: true, title: Text(tr('Last shared {0}', [_when(when)])));
  }
}

/// A progress row while a transfer runs, matching the scan's.
class _TransferProgressTile extends StatelessWidget {
  const _TransferProgressTile({required this.progress});

  final TransferProgress progress;

  @override
  Widget build(BuildContext context) {
    final label = switch (progress.phase) {
      TransferPhase.readingLibrary => tr('Reading this library'),
      TransferPhase.writingBundle => tr('Writing the bundle'),
      TransferPhase.copyingArtwork => tr('Copying artwork'),
      TransferPhase.copyingAudio => tr('Copying music files'),
      TransferPhase.readingBundle => tr('Reading the other computer'),
      TransferPhase.matchingTracks => tr('Finding these tracks here'),
      TransferPhase.merging => tr('Bringing it in'),
      TransferPhase.rebuildingIndex => tr('Rebuilding the search index'),
      TransferPhase.done => tr('Finishing up'),
    };

    return ListTile(
      leading: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
      title: Text(label),
      subtitle: progress.total == 0
          ? (progress.detail == null ? null : Text(progress.detail!))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 6),
                LinearProgressIndicator(value: progress.fraction),
                const SizedBox(height: 4),
                Text(tr('{0} of {1}', [progress.completed, progress.total])),
              ],
            ),
    );
  }
}

/// Previews an import, then applies it.
///
/// The preview is the real import inside a rolled-back transaction, so what
/// this dialog promises and what the button does cannot drift apart. Changing
/// an option re-runs it, because an option that changed the outcome without
/// changing the description would be worse than no preview at all.
class _ImportDialog extends ConsumerStatefulWidget {
  const _ImportDialog({required this.path});

  final String path;

  @override
  ConsumerState<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends ConsumerState<_ImportDialog> {
  var _options = const TransferImportOptions();
  TransferReport? _preview;
  Object? _error;
  var _loading = true;
  var _applying = false;

  /// What music the bundle carries, read off the folder rather than the
  /// metadata: the JSON describes tracks, and whether the files came too is a
  /// question about the folder next to it.
  BundleAudioSize? _audio;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runPreview();
      _measureAudio();
    });
  }

  Future<void> _measureAudio() async {
    final size = await BundleAudio.inspect(Directory(widget.path));
    if (!mounted) return;

    // With several folders the picker has to show one, and what it shows has
    // to be what actually happens -- an unset destination makes the import
    // decline to guess, which would look like the switch being ignored.
    final folders = ref.read(libraryFoldersProvider).value ?? const [];
    setState(() {
      _audio = size;
      if (!size.isEmpty && folders.length > 1 && _options.audioDestination == null) {
        _options = _options.copyWith(audioDestination: folders.first.path);
      }
    });
  }

  Future<void> _runPreview() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report = await ref.read(transferProgressProvider.notifier).importFrom(widget.path, options: _options, preview: true);
      if (!mounted) return;
      setState(() {
        _preview = report;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _change(TransferImportOptions options) {
    setState(() => _options = options);
    _runPreview();
  }

  Future<void> _apply() async {
    setState(() => _applying = true);
    try {
      final report = await ref.read(transferProgressProvider.notifier).importFrom(widget.path, options: _options);
      if (!mounted) return;
      Navigator.of(context).pop();
      if (report == null) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(report.summarize())));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;

    return AlertDialog(
      title: Text(tr('Bring this in?')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (preview != null) Text(tr('From {0}, exported {1}.', [preview.origin, _when(preview.exportedAt)]), style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 12),
              if (_loading)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 12),
                      Text(tr('Working out what would change...')),
                    ],
                  ),
                )
              else if (_error != null)
                Text('$_error', style: TextStyle(color: Theme.of(context).colorScheme.error))
              else if (preview != null)
                _PreviewSummary(report: preview),
              const SizedBox(height: 8),
              const Divider(),
              _MusicFiles(audio: _audio, options: _options, enabled: !_loading && !_applying, onChanged: _change),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Let the other computer win')),
                subtitle: Text(
                  tr('Off, only what is blank here is filled.'),
                ),
                value: _options.conflicts == TransferConflictPolicy.preferTheirs,
                onChanged: _loading || _applying ? null : (value) => _change(_options.copyWith(conflicts: value ? TransferConflictPolicy.preferTheirs : TransferConflictPolicy.keepMine)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: InfoTitle(
                  tr('Also match by title and album'),
                  text: tr('For another copy of the same song, like an MP3 here and a FLAC there. Less certain than matching the audio itself.'),
                ),
                subtitle: Text(tr('Finds other copies of a song.')),
                value: _options.matching == TransferMatchMode.alsoByTags,
                onChanged: _loading || _applying ? null : (value) => _change(_options.copyWith(matching: value ? TransferMatchMode.alsoByTags : TransferMatchMode.sameFiles)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Include playlists')),
                value: _options.importPlaylists,
                onChanged: _loading || _applying ? null : (value) => _change(_options.copyWith(importPlaylists: value)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Include home layout')),
                subtitle: Text(
                  tr('Adds the sections missing here.'),
                ),
                value: _options.importHome,
                onChanged: _loading || _applying ? null : (value) => _change(_options.copyWith(importHome: value)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _applying ? null : () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
        FilledButton(onPressed: _loading || _applying || preview == null || _error != null ? null : _apply, child: Text(_applying ? tr('Bringing it in...') : tr('Bring it over'))),
      ],
    );
  }
}

/// What an import would change, itemised.
class _PreviewSummary extends StatelessWidget {
  const _PreviewSummary({required this.report});

  final TransferReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = <(String, int)>[
      (tr('tracks updated'), report.tracksUpdated),
      (tr('tags applied'), report.tagLinksAdded),
      (tr('credits added'), report.creditsAdded),
      (tr('alternative names added'), report.aliasesAdded),
      (tr('artists added'), report.artistsCreated),
      (tr('artists updated'), report.artistsUpdated),
      (tr('albums added'), report.albumsCreated),
      (tr('albums updated'), report.albumsUpdated),
      (tr('copyrights added'), report.copyrightsCreated),
      (tr('copyrights updated'), report.copyrightsUpdated),
      (tr('voices added'), report.voicesAdded),
      (tr('themes added'), report.subjectsAdded),
      (tr('franchise parts added'), report.partsCreated),
      (tr('franchise parts updated'), report.partsUpdated),
      (tr('songs placed in parts'), report.partPlacesAdded),
      (tr('ways added between places'), report.partLinksAdded),
      (tr('version groups added'), report.versionGroupsCreated),
      (tr('version groups updated'), report.versionGroupsUpdated),
      (tr('songs grouped as versions'), report.versionPlacesAdded),
      (tr('version looks added'), report.versionLooksAdded),
      (tr('tags created'), report.tagsCreated),
      (tr('playlists added'), report.playlistsCreated),
      (tr('playlist entries added'), report.playlistItemsAdded),
      (tr('pictures brought in'), report.imagesAdded),
      (tr('lyrics added'), report.lyricsAdded),
      (tr('credit-splitting rules learned'), report.splitRulesAdded),
    ].where((line) => line.$2 > 0).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lines.isEmpty)
          Text(
            tr('Nothing to bring over -- this computer already has everything in that bundle.'),
            style: theme.textTheme.bodyMedium,
          )
        else
          for (final (label, count) in lines) Padding(padding: const EdgeInsets.only(bottom: 2), child: Text('$count $label')),
        if (report.conflictsKept > 0) ...[
          const SizedBox(height: 10),
          Text(
            tr('{0} values differ and this computer\'s are kept. Turn on "let the other computer win" to take theirs instead.', [report.conflictsKept]),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        if (report.missingTracks.isNotEmpty) ...[const SizedBox(height: 12), _MissingTracks(missing: report.missingTracks)],
      ],
    );
  }
}

/// Tracks a bundle knows about that this computer does not have.
///
/// Not an error, and worth saying plainly: it is the normal state right after
/// tagging new music elsewhere, and the fix is to copy the files across.
class _MissingTracks extends StatelessWidget {
  const _MissingTracks({required this.missing});

  final List<TransferMissingTrack> missing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = missing.take(6).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('{0} not on this computer yet', [pluralize(missing.length, 'track')]), style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          tr('Their tags are waiting. Copy the music across -- turning on "include the music files" over there does it for you -- then import again.'),
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        for (final track in shown) Text('· ${track.describe()}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
        if (missing.length > shown.length) Text(tr('· and {0} more', [missing.length - shown.length]), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// A titled group, matching the rest of the settings page.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.subtitle});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        if (subtitle != null) ...[const SizedBox(height: 4), Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))],
        const SizedBox(height: 12),
        Card(
          color: theme.colorScheme.surfaceContainer,
          child: Column(children: children),
        ),
      ],
    );
  }
}

/// A rough "when", which is all anyone wants from a sync timestamp.
String _when(DateTime time) {
  final delta = DateTime.now().toUtc().difference(time.toUtc());
  if (delta.inMinutes < 1) return tr('just now');
  if (delta.inMinutes < 60) return tr('{0} ago', [pluralize(delta.inMinutes, 'minute')]);
  if (delta.inHours < 24) return tr('{0} ago', [pluralize(delta.inHours, 'hour')]);
  if (delta.inDays < 7) return tr('{0} ago', [pluralize(delta.inDays, 'day')]);
  final local = time.toLocal();
  return tr('on {0}-{1}-{2}', [local.year, local.month.toString().padLeft(2, '0'), local.day.toString().padLeft(2, '0')]);
}

String _bytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// The music a bundle is carrying, and where it should go.
///
/// The half of a transfer that used to be left to the person: the importer
/// matches metadata against files this machine already has, so before this,
/// music that travelled in the bundle sat there while every track it
/// described was reported missing. Copying it in is the default -- putting
/// files in a bundle is already the deliberate step, and being handed them
/// and left to drag them into place is not a second choice worth offering.
class _MusicFiles extends ConsumerWidget {
  const _MusicFiles({required this.audio, required this.options, required this.enabled, required this.onChanged});

  /// Null while it is still being measured.
  final BundleAudioSize? audio;
  final TransferImportOptions options;
  final bool enabled;
  final void Function(TransferImportOptions) onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = this.audio;
    if (audio == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    if (audio.isEmpty) {
      // Worth saying plainly. "The files did not come over" is otherwise
      // indistinguishable from a bug, when the cause is a switch left off at
      // the other end.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(Icons.music_off_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                tr('This bundle carries no music, only what is known about it. To bring the songs as well, turn on "Include the music files" before exporting.'),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }

    final folders = ref.watch(libraryFoldersProvider).value ?? const [];
    final size = _bytes(audio.bytes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.library_add_outlined),
          title: Text(
            tr('Copy {0} music {0:file|files} into the library', [audio.files]),
          ),
          subtitle: Text(
            tr('{0}, added right away.', [size]),
          ),
          value: options.importAudio && folders.isNotEmpty,
          onChanged: !enabled || folders.isEmpty ? null : (value) => onChanged(options.copyWith(importAudio: value)),
        ),
        if (folders.isEmpty)
          // The case worth catching before the import runs rather than after:
          // there is nowhere for the music to go, so it would silently stay
          // in the bundle.
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            color: theme.colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('There is no music folder here yet, so there is nowhere to put them. Add one and they will be copied in.'),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: enabled ? () => pickAndAddMusicFolder(context, ref) : null,
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: Text(tr('Choose a music folder')),
                  ),
                ],
              ),
            ),
          )
        else if (folders.length == 1)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(tr('Into {0}', [folders.single.path]), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          )
        else
          // Several folders and no obvious winner: which one grows by a few
          // gigabytes is not a guess to make on someone's behalf.
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DropdownButtonFormField<String>(
              initialValue: options.audioDestination ?? folders.first.path,
              decoration: InputDecoration(labelText: tr('Put them in'), isDense: true),
              items: [
                for (final folder in folders)
                  DropdownMenuItem(
                    value: folder.path,
                    child: Text(folder.path, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: !enabled ? null : (value) => onChanged(options.copyWith(audioDestination: value)),
            ),
          ),
      ],
    );
  }

  static String _bytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    return '${(bytes / (1024 * 1024)).round()} MB';
  }
}
