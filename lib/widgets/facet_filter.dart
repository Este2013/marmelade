import 'package:flutter/material.dart';

import '../domain/text/normalize.dart' show normalizeKey;
import '../l10n/tr.dart';

/// One thing a list can be narrowed to: "Groups", "Favourites", a tag.
class Facet<T> {
  const Facet({
    required this.key,
    required this.label,
    required this.test,
    this.icon,
  });

  /// Unique across every group of a list, so what was chosen can be kept as a
  /// set of these: `kind:group`, `tag:chiptune`.
  final String key;
  final String label;
  final bool Function(T item) test;
  final IconData? icon;
}

/// A heading of facets in the panel: "Type", "Tags".
///
/// Within a group any chosen facet will do -- Groups *or* Characters -- and
/// every group with something chosen in it has to pass: Groups *and* tagged
/// chiptune. That is how people read a panel of chips, and the only way two
/// choices under one heading can ever both be useful.
class FacetGroup<T> {
  const FacetGroup({required this.title, required this.facets});

  final String title;
  final List<Facet<T>> facets;
}

/// Whether [item] passes what is [chosen]. See [FacetGroup] for how choices
/// combine. A chosen key that no facet has any more -- a tag since deleted --
/// is ignored rather than hiding everything.
bool passesFacets<T>(
  T item,
  List<FacetGroup<T>> groups,
  Set<String> chosen,
) {
  if (chosen.isEmpty) return true;
  for (final group in groups) {
    final picked = [
      for (final facet in group.facets)
        if (chosen.contains(facet.key)) facet,
    ];
    if (picked.isEmpty) continue;
    if (!picked.any((facet) => facet.test(item))) return false;
  }
  return true;
}

/// What is chosen and still means something: see [passesFacets].
Set<String> liveFacetChoices<T>(
  List<FacetGroup<T>> groups,
  Set<String> chosen,
) =>
    {
      for (final group in groups)
        for (final facet in group.facets)
          if (chosen.contains(facet.key)) facet.key,
    };

/// The decade a year is in, as a facet label: "1990s". Null for no year.
String? decadeOf(int? year) =>
    year == null || year <= 0 ? null : '${year ~/ 10 * 10}s';

/// Facets for the decades [years] fall in, newest first, plus "No year" for
/// the items without one.
List<Facet<T>> decadeFacets<T>(Iterable<int?> years, int? Function(T) yearOf) {
  final decades = {for (final year in years) ?decadeOf(year)}.toList()
    ..sort((a, b) => b.compareTo(a));
  return [
    for (final decade in decades)
      Facet<T>(
        key: 'decade:$decade',
        label: decade,
        test: (item) => decadeOf(yearOf(item)) == decade,
      ),
    Facet<T>(
      key: 'decade:none',
      label: tr('No year'),
      test: (item) => decadeOf(yearOf(item)) == null,
    ),
  ];
}

/// A facet per tag the items carry, alphabetically.
List<Facet<T>> tagFacets<T>(
  Iterable<T> items,
  List<String> Function(T) tagsOf,
) {
  final names = <String, String>{};
  for (final item in items) {
    for (final tag in tagsOf(item)) {
      names.putIfAbsent(tag.toLowerCase(), () => tag);
    }
  }
  final keys = names.keys.toList()
    ..sort((a, b) => normalizeKey(a).compareTo(normalizeKey(b)));
  return [
    for (final key in keys)
      Facet<T>(
        key: 'tag:$key',
        label: names[key]!,
        icon: Icons.label_outline,
        test: (item) => tagsOf(item).any((t) => t.toLowerCase() == key),
      ),
  ];
}

/// The filter button at the left of a list's filter box, and the panel it
/// opens.
///
/// A way to find out what a list can be narrowed by without knowing the smart
/// query words for it: the box still takes those, and the two combine. Each
/// chip says how many of the list it would match, and a chip that would match
/// nothing is left out unless it is already chosen.
class FacetFilterButton<T> extends StatelessWidget {
  const FacetFilterButton({
    super.key,
    required this.items,
    required this.groups,
    required this.chosen,
    required this.onChanged,
  });

  /// The whole list, before anything is filtered out: what the counts count.
  final List<T> items;
  final List<FacetGroup<T>> groups;
  final Set<String> chosen;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final live = liveFacetChoices(groups, chosen);

    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: [
        FacetPanel<T>(
          items: items,
          groups: groups,
          chosen: chosen,
          onChanged: onChanged,
        ),
      ],
      builder: (context, controller, _) => IconButton(
        key: const Key('facet-filter-button'),
        tooltip: live.isEmpty
            ? tr('Filter by type, tag and more')
            : tr('{0} {0:filter|filters} on', [live.length]),
        isSelected: live.isNotEmpty,
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
        // Sized to sit inside a filter box, in place of the plain icon there.
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        iconSize: 18,
        icon: Badge(
          isLabelVisible: live.isNotEmpty,
          label: Text('${live.length}'),
          child: Icon(live.isEmpty ? Icons.filter_alt_outlined : Icons.filter_alt),
        ),
      ),
    );
  }
}

/// The panel's contents: a heading per group, a chip per facet.
class FacetPanel<T> extends StatelessWidget {
  const FacetPanel({
    super.key,
    required this.items,
    required this.groups,
    required this.chosen,
    required this.onChanged,
  });

  final List<T> items;
  final List<FacetGroup<T>> groups;
  final Set<String> chosen;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final live = liveFacetChoices(groups, chosen);

    void toggle(String key) {
      final next = {...live};
      if (!next.remove(key)) next.add(key);
      onChanged(next);
    }

    final sections = <Widget>[];
    for (final group in groups) {
      final chips = <Widget>[];
      for (final facet in group.facets) {
        final count = items.where(facet.test).length;
        final selected = live.contains(facet.key);
        if (count == 0 && !selected) continue;
        chips.add(FilterChip(
          key: Key('facet-${facet.key}'),
          avatar: facet.icon == null || selected ? null : Icon(facet.icon, size: 16),
          label: Text.rich(
            TextSpan(children: [
              TextSpan(text: facet.label),
              TextSpan(
                text: '  $count',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ]),
          ),
          selected: selected,
          visualDensity: VisualDensity.compact,
          onSelected: (_) => toggle(facet.key),
        ));
      }
      if (chips.isEmpty) continue;
      sections.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              group.title,
              style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: chips),
          ],
        ),
      ));
    }

    // No scroll view of its own: the menu it sits in scrolls already, and
    // fits itself to the window. A second one would share its scroll
    // controller and trip the scrollbar.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(tr('Filter by'), style: theme.textTheme.titleSmall)),
                TextButton(
                  onPressed: live.isEmpty ? null : () => onChanged(const {}),
                  child: Text(tr('Clear')),
                ),
              ],
            ),
            if (sections.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tr('Nothing to filter by yet.'),
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ...sections,
          ],
        ),
      ),
    );
  }
}
