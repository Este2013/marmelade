import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/screen_size.dart';
import '../../app/window_chrome.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/info_button.dart';
import '../../widgets/time_text.dart';
import '../library/add_music_folder.dart';
import '../library/scan_dialog.dart';
import '../settings/appearance_section.dart';
import '../settings/transfer_section.dart' show importLibrary;
import '../../l10n/tr.dart';

/// The first thing a new installation shows: the few settings worth choosing
/// before anything else, a page for each.
///
/// Every choice is applied as it is made, like in the settings, so there is
/// nothing to lose by leaving and nothing that has to be answered. It comes
/// instead of the app rather than over it: what the app does as it starts --
/// what is new, the look for updates -- waits until it is done.
class SetupView extends ConsumerStatefulWidget {
  const SetupView({super.key});

  @override
  ConsumerState<SetupView> createState() => _SetupViewState();
}

class _SetupViewState extends ConsumerState<SetupView> {
  static const _pages = [_LookPage(), _MusicPage(), _UpdatesPage()];

  final _controller = PageController();
  int _page = 0;

  bool get _last => _page == _pages.length - 1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int page) =>
      _controller.animateToPage(page, duration: const Duration(milliseconds: 350), curve: Curves.easeInOutCubic);

  void _finish() => ref.read(setupNeededProvider.notifier).finish();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          // The window has no caption of its own to be moved or closed by.
          if (isDesktop) const WindowChrome(),
          Expanded(
            child: PageView(
              controller: _controller,
              onPageChanged: (page) => setState(() => _page = page),
              children: _pages,
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pageMargin(context), 8, pageMargin(context), isCompact(context) ? 16 : 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Row(
                children: [
                  // The same room on either side, which keeps the dots in the
                  // middle.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _last ? null : TextButton(onPressed: _finish, child: Text(tr('Skip'))),
                    ),
                  ),
                  _Dots(count: _pages.length, current: _page, onTap: _goTo),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: _last ? _finish : () => _goTo(_page + 1),
                        child: Text(_last ? tr('Start jamming!') : tr('Next'), maxLines: 1, softWrap: false),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// One dot per page, the current one stretched.
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.current, required this.onTap});

  final int count;
  final int current;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: tr('Page {0} of {1}', [current + 1, count]),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: i == current ? 24 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: i == current ? scheme.primary : scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A picture, what the page is about, and what there is to choose. In the
/// middle of the screen, and scrolling where that is too small.
class _Page extends StatelessWidget {
  const _Page({required this.picture, required this.title, required this.text, required this.children});

  final Widget picture;
  final String title;
  final String text;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = isCompact(context);
    final short = MediaQuery.sizeOf(context).height < 700;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: pageMargin(context), vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            children: [
              // Drawn at one size, and shrunk where the choices need the room.
              SizedBox(
                height: short ? 84 : 150,
                child: FittedBox(child: SizedBox(width: 240, height: 150, child: picture)),
              ),
              SizedBox(height: short ? 12 : compact ? 20 : 32),
              Text(
                title,
                textAlign: TextAlign.center,
                style: compact ? theme.textTheme.headlineSmall : theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                text,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              SizedBox(height: short ? 16 : compact ? 24 : 32),
              // The same height on every page, so that the titles stay in place
              // from one to the next.
              Container(
                constraints: BoxConstraints(minHeight: compact ? 236 : 260),
                alignment: Alignment.topCenter,
                child: Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                color: theme.colorScheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
                ),
              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LookPage extends ConsumerWidget {
  const _LookPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Page(
    picture: const InfoAnimation(InfoScene.palette),
    title: tr('Welcome to Marmelade'),
    text: tr('First, make it yours.'),
    children: [
      const ThemeModeTile(),
      ListTile(
        leading: const Icon(Icons.palette_outlined),
        title: Text(tr('Accent colour')),
        subtitle: Text(accentDescription(ref.watch(themeSettingsProvider).accent)),
      ),
      const AccentPickerRow(),
    ],
  );
}

class _MusicPage extends ConsumerWidget {
  const _MusicPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(libraryFoldersProvider).value ?? const [];
    final scan = ref.watch(indexProgressProvider);
    final busy = scan != null || ref.watch(transferProgressProvider) != null;
    return _Page(
      picture: const SpinningRecord(),
      title: tr('Where is your music?'),
      text: folders.isEmpty ? tr('Choose the folder your songs are in.') : tr('Got it! Add more, or move on.'),
      children: [
        for (final folder in folders)
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(folder.displayName ?? folder.path, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(pluralize(folder.trackedFileCount, 'file')),
          ),
        if (scan != null)
          ListTile(
            leading: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
            title: Text(tr('Reading your music')),
            subtitle: Text(scan.total > 0 ? tr('{0} of {1}', [scan.completed, scan.total]) : scanPhaseLabel(scan.phase)),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.tonalIcon(
                onPressed: busy ? null : () => pickAndAddMusicFolder(context, ref),
                icon: const Icon(Icons.create_new_folder_outlined),
                label: Text(folders.isEmpty ? tr('Choose a folder') : tr('Add another folder')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: busy ? null : () => importLibrary(context, ref),
                icon: const Icon(Icons.file_download_outlined),
                label: Text(tr('Import from another device')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UpdatesPage extends ConsumerWidget {
  const _UpdatesPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Page(
    picture: const InfoAnimation(InfoScene.update),
    title: tr('Stay up to date'),
    text: tr('Hear about it when there is something new.'),
    children: [
      SwitchListTile(
        secondary: const Icon(Icons.update),
        title: Text(tr('Tell me about updates')),
        subtitle: Text(tr('You choose when to install.')),
        value: ref.watch(automaticUpdateCheckProvider),
        onChanged: (value) => ref.read(automaticUpdateCheckProvider.notifier).set(value),
      ),
    ],
  );
}
