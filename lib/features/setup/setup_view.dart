import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/screen_size.dart';
import '../../app/window_chrome.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/time_text.dart';
import '../library/add_music_folder.dart';
import '../settings/appearance_section.dart';
import '../settings/transfer_section.dart' show importLibrary;

/// The first thing a new installation shows: the few settings worth choosing
/// before anything else, on one page.
///
/// Every choice is applied as it is made, like in the settings, so there is
/// nothing to lose by leaving the page and nothing that has to be answered.
/// It comes instead of the app rather than over it: what the app does as it
/// starts -- what is new, the look for updates -- waits until it is done.
class SetupView extends ConsumerWidget {
  const SetupView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final compact = isCompact(context);
    final accent = ref.watch(themeSettingsProvider).accent;
    final folders = ref.watch(libraryFoldersProvider).value ?? const [];
    final scan = ref.watch(indexProgressProvider);
    final busy = scan != null || ref.watch(transferProgressProvider) != null;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // The window has no caption of its own to be moved or closed by.
            if (isDesktop) const WindowChrome(),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(pageMargin(context), compact ? 24 : 8, pageMargin(context), 24),
                    children: [
                      Text('Welcome to Marmelade', style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 6),
                      Text(
                        'A few things to choose first. All of them can be changed later, in the settings.',
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 24),
                      _Group(
                        title: 'Look',
                        children: [
                          const ThemeModeTile(),
                          ListTile(
                            leading: const Icon(Icons.palette_outlined),
                            title: const Text('Accent colour'),
                            subtitle: Text(accentDescription(accent)),
                          ),
                          Padding(
                            padding: EdgeInsets.fromLTRB(compact ? 16 : 56, 0, 16, 16),
                            child: const AccentPicker(),
                          ),
                        ],
                      ),
                      _Group(
                        title: 'Your music',
                        children: [
                          if (folders.isEmpty)
                            const ListTile(
                              leading: Icon(Icons.library_music_outlined),
                              title: Text('Where is your music?'),
                              subtitle: Text(
                                'Choose the folder it is in. Marmelade reads it, and keeps up with what you add there.',
                              ),
                            ),
                          for (final folder in folders)
                            ListTile(
                              leading: const Icon(Icons.folder_outlined),
                              title: Text(folder.displayName ?? folder.path, maxLines: 3, overflow: TextOverflow.ellipsis),
                              subtitle: Text(pluralize(folder.trackedFileCount, 'file')),
                            ),
                          if (scan != null)
                            ListTile(
                              leading: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
                              title: const Text('Reading your music'),
                              subtitle: Text(
                                '${scan.total > 0 ? '${scan.completed} of ${scan.total}. ' : ''}'
                                'You can go on, it carries on by itself.',
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            child: Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                FilledButton.tonalIcon(
                                  onPressed: busy ? null : () => pickAndAddMusicFolder(context, ref),
                                  icon: const Icon(Icons.create_new_folder_outlined),
                                  label: Text(folders.isEmpty ? 'Choose a folder' : 'Add another folder'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: busy ? null : () => importLibrary(context, ref),
                                  icon: const Icon(Icons.file_download_outlined),
                                  label: const Text('Import from another device'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      _Group(
                        title: 'Updates',
                        children: [
                          SwitchListTile(
                            secondary: const Icon(Icons.update),
                            title: const Text('Tell me about new versions'),
                            subtitle: const Text('Asks GitHub once a day. Nothing is downloaded until you say so.'),
                            value: ref.watch(automaticUpdateCheckProvider),
                            onChanged: (value) => ref.read(automaticUpdateCheckProvider.notifier).set(value),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Always in reach, however far the page scrolls.
            Padding(
              padding: EdgeInsets.fromLTRB(pageMargin(context), 8, pageMargin(context), 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 672),
                child: Align(
                  alignment: Alignment.centerRight,
                  heightFactor: 1,
                  child: FilledButton(
                    onPressed: () => ref.read(setupNeededProvider.notifier).finish(),
                    child: Text(folders.isEmpty ? 'Continue without music' : 'Start listening'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(title, style: theme.textTheme.titleMedium),
          ),
          Card(
            margin: EdgeInsets.zero,
            color: theme.colorScheme.surfaceContainerLow,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
          ),
        ],
      ),
    );
  }
}
