import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/language.dart';
import '../../app/providers.dart';
import '../../app/screen_size.dart';
import '../../app/theme/theme_settings.dart';
import '../../widgets/artwork.dart' show ArtworkFilterQuality;
import '../../widgets/control_tile.dart';
import '../../widgets/info_button.dart';
import '../../core/os/platform_support.dart';
import '../../l10n/tr.dart';

/// Light or dark, and what colour the app is.
///
/// Both settings are applied the moment they are touched rather than behind a
/// Save: the result is the window you are looking at, so previewing it *is*
/// applying it.
class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preference = ref.watch(themeSettingsProvider);
    final settings = ref.read(themeSettingsProvider.notifier);

    return _Section(
      title: tr('Appearance'),
      children: [
        const LanguageTile(),
        const ThemeModeTile(),
        ControlTile(
          leading: const Icon(Icons.contrast_outlined),
          title: Text(tr('Contrast')),

          control: SegmentedButton<ContrastLevel>(
            showSelectedIcon: false,
            segments: [for (final level in ContrastLevel.values) ButtonSegment(value: level, label: Text(level.label))],
            selected: {preference.contrast},
            onSelectionChanged: (selection) => settings.setContrast(selection.first),
          ),
        ),
        ControlTile(
          leading: const Icon(Icons.gradient_outlined),
          title: Text(tr('Palette style')),
          subtitle: Text(switch (preference.variant) {
            PaletteVariant.tonalSpot => tr('Gentle colours.'),
            PaletteVariant.fidelity => tr('As strong as the accent itself.'),
            PaletteVariant.vibrant => tr('Maximum saturation!'),
            PaletteVariant.expressive => tr('A little off the accent.'),
            PaletteVariant.neutral => tr('Barely coloured at all.'),
            PaletteVariant.monochrome => tr('Grey. No colour anywhere.'),
            PaletteVariant.rainbow => tr('Playful, and never the accent.'),
            PaletteVariant.fruitSalad => tr('What even is happening here?'),
            PaletteVariant.swapped => tr('The accent\'s opposite.'),
          }),
          // Material 3's dropdown, not the older DropdownButton: this one is
          // a menu anchored to a field, sized rather than sized-to-content,
          // which is what keeps a nine-item list from setting the width of
          // the whole settings row.
          control: SizedBox(
            // Wide enough for the longest name beside the arrow, at any text size.
            width: 90 + MediaQuery.textScalerOf(context).scale(150),
            child: DropdownMenu<PaletteVariant>(
              // Re-applied when it changes, which is what keeps this in step
              // with the stored setting rather than only its first value.
              initialSelection: preference.variant,
              requestFocusOnTap: false,
              enableSearch: false,
              inputDecorationTheme: const InputDecorationTheme(isDense: true, border: OutlineInputBorder()),
              dropdownMenuEntries: [for (final variant in PaletteVariant.values) DropdownMenuEntry(value: variant, label: variant.label)],
              onSelected: (variant) {
                if (variant != null) settings.setVariant(variant);
              },
            ),
          ),
        ),
        // Only while the chosen style has somewhere to turn the picture.
        // Swapped rotates the seed outright; the playful styles and
        // expressive land elsewhere by a route of their own, which is
        // measurable but only when the palette came from the artwork in the
        // first place. Anywhere else this would be a control with nothing on
        // the other end of it.
        if (preference.variant.hueShift != 0 || (preference.variant.movesHueItself && preference.accent == AccentSource.adaptive))
          SwitchListTile(
            secondary: const Icon(Icons.blur_on_outlined),
            title: InfoTitle(
              tr('Turn artwork with the palette'),
              text: tr('This palette style moves away from the accent. On, the blurred cover behind a page turns its colours by as much, so that the two still match.'),
              scene: InfoScene.palette,
            ),
            subtitle: Text(preference.variant.hueShift != 0 ? tr('By {0} degrees.', [preference.variant.hueShift.round()]) : tr('So that the two match.')),
            value: ref.watch(backdropFollowsPaletteProvider),
            onChanged: (value) => ref.read(backdropFollowsPaletteProvider.notifier).set(value),
          ),
        ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: Text(tr('Accent colour')),
          subtitle: Text(accentDescription(preference.accent)),
        ),
        const AccentPickerRow(),
        const Divider(height: 1),
        const _ArtworkRenderingTile(),
      ],
    );
  }
}

/// The language of the app. Each is called what its speakers call it, so that
/// someone in the wrong one still finds theirs.
class LanguageTile extends ConsumerWidget {
  const LanguageTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ControlTile(
    leading: const Icon(Icons.translate),
    title: Text(tr('Language')),
    control: SegmentedButton<AppLanguage>(
      showSelectedIcon: false,
      segments: [
        for (final language in AppLanguage.values) ButtonSegment(value: language, label: Text(language.ownName ?? tr('System'))),
      ],
      selected: {ref.watch(languageProvider)},
      onSelectionChanged: (selection) => ref.read(languageProvider.notifier).set(selection.first),
    ),
  );
}

/// Light, dark, or whatever the system says. Here and on the setup page.
class ThemeModeTile extends ConsumerWidget {
  const ThemeModeTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ControlTile(
    leading: const Icon(Icons.brightness_6_outlined),
    title: Text(tr('Theme')),
    control: SegmentedButton<ThemeMode>(
      showSelectedIcon: false,
      segments: [
        for (final mode in ThemeMode.values)
          ButtonSegment(
            value: mode,
            label: Text(themeModeLabel(mode)),
            // The three with icons are wider than a small phone in French.
            icon: isCompact(context) ? null : Icon(switch (mode) {
              ThemeMode.system => Icons.contrast,
              ThemeMode.light => Icons.light_mode_outlined,
              ThemeMode.dark => Icons.dark_mode_outlined,
            }, size: 16),
          ),
      ],
      selected: {ref.watch(themeSettingsProvider).mode},
      onSelectionChanged: (selection) => ref.read(themeSettingsProvider.notifier).setMode(selection.first),
    ),
  );
}

/// An [AccentPicker] under its tile, in line with the other controls.
class AccentPickerRow extends StatelessWidget {
  const AccentPickerRow({super.key});

  @override
  Widget build(BuildContext context) => Container(
    // The whole width, or the column would centre it.
    width: double.infinity,
    padding: EdgeInsets.fromLTRB(isCompact(context) ? 16 : 56, 0, 16, 12),
    child: const AccentPicker(),
  );
}

/// What a source of the accent colour does, in a line.
String accentDescription(AccentSource accent) => switch (accent) {
  AccentSource.system => isDesktop ? tr('Match your desktop environment.') : tr('Match your wallpaper.'),
  AccentSource.adaptive => tr('Match the currently playing song.'),
  AccentSource.custom => tr('Pick your own color.'),
};

/// The sources of the accent colour, the last of them a colour picked by hand.
/// Here and on the setup page.
class AccentPicker extends ConsumerWidget {
  const AccentPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preference = ref.watch(themeSettingsProvider);
    final settings = ref.read(themeSettingsProvider.notifier);
    final custom = preference.accent == AccentSource.custom;
    final color = preference.customAccent;
    final name = accentChoices.where((c) => c.color.toARGB32() == color.toARGB32()).firstOrNull?.name;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: Text(isDesktop ? AccentSource.system.label : tr('System')),
          selected: preference.accent == AccentSource.system,
          onSelected: (_) => settings.setAccent(AccentSource.system),
        ),
        ChoiceChip(
          label: Text(AccentSource.adaptive.label),
          selected: preference.accent == AccentSource.adaptive,
          onSelected: (_) => settings.setAccent(AccentSource.adaptive),
        ),
        ChoiceChip(
          key: const Key('accent-colour'),
          showCheckmark: false,
          avatar: custom
              ? DecoratedBox(decoration: BoxDecoration(color: color, shape: BoxShape.circle))
              : const Icon(Icons.colorize, size: 18),
          label: Text(custom ? name ?? tr('Your colour') : tr('Custom')),
          selected: custom,
          onSelected: (_) async {
            final picked = await showDialog<Color>(
              context: context,
              builder: (context) => _ColourDialog(current: custom ? color : null),
            );
            if (picked != null) await settings.setCustomAccent(picked);
          },
        ),
      ],
    );
  }
}

/// The colours to choose from. Closes with the one that was.
class _ColourDialog extends StatelessWidget {
  const _ColourDialog({required this.current});

  final Color? current;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Accent colour')),
    content: SizedBox(
      width: 300,
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final choice in accentChoices)
            _Swatch(
              name: choice.name,
              color: choice.color,
              selected: current?.toARGB32() == choice.color.toARGB32(),
              onTap: () => Navigator.of(context).pop(choice.color),
            ),
        ],
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel')))],
  );
}

/// Testing knobs for a cover that looks softer than it should.
///
/// Not a fix in itself -- both of these trade something (CPU, memory) for a
/// chance at a sharper picture -- but a report of blurry artwork on one
/// monitor and not another cannot be chased from here, and these are the two
/// places a monitor-dependent resampling difference could actually live: how
/// hard the resample tries, and whether it runs at all before the codec's
/// own decode-time downscale gets there first.
class _ArtworkRenderingTile extends ConsumerWidget {
  const _ArtworkRenderingTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(artworkRenderSettingsProvider);
    final notifier = ref.read(artworkRenderSettingsProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ControlTile(
          leading: const Icon(Icons.deblur_outlined),
          title: InfoTitle(
            tr('Artwork resampling'),
            text: tr('How much work goes into a cover drawn at another size than its own. More looks sharper, and costs more computing.'),
            scene: InfoScene.sharpness,
          ),
          subtitle: Text(tr('Sharper covers, for more computing.')),
          control: SegmentedButton<ArtworkFilterQuality>(
            showSelectedIcon: false,
            segments: [for (final quality in ArtworkFilterQuality.values) ButtonSegment(value: quality, label: Text(quality.label))],
            selected: {settings.filterQuality},
            onSelectionChanged: (selection) => notifier.setFilterQuality(selection.first),
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.hd_outlined),
          title: InfoTitle(
            tr('Full resolution covers'),
            text: tr('Loads every cover at the size it is stored at, not the size it is shown at. A page of large covers can then use several gigabytes of memory and slow everything down. Leave it off unless you are comparing how sharp covers look.'),
            scene: InfoScene.sharpness,
          ),
          subtitle: Text(tr('Uses a lot of memory.')),
          value: settings.decodeAtFullResolution,
          onChanged: notifier.setFullResolution,
        ),
      ],
    );
  }
}

/// One pickable colour.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.name, required this.color, required this.selected, required this.onTap});

  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: selected,
        label: name,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: selected ? scheme.onSurface : scheme.outlineVariant, width: selected ? 3 : 1),
            ),
            child: selected
                ? Icon(
                    Icons.check,
                    size: 20,
                    // Against the swatch, not against the page.
                    color: ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : Colors.black,
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// A titled group, matching the rest of the settings page.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title, style: theme.textTheme.titleMedium),
        ),
        Card(
          color: theme.colorScheme.surfaceContainerLow,
          child: Column(children: children),
        ),
      ],
    );
  }
}
