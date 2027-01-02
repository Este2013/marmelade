import 'package:flutter/material.dart';

import 'filter_field.dart';
import '../l10n/tr.dart';

/// A list's toolbar on a phone.
///
/// The same title, count, filter and buttons as the wide one, which do not fit
/// beside each other here. The filter box is what gives way: it is a button
/// until it is wanted, and then takes the strip to itself.
class CompactToolbar extends StatefulWidget {
  const CompactToolbar({
    super.key,
    required this.label,
    required this.count,
    this.filter,
    this.onFilterChanged,
    this.filterHint = '',
    this.facets,
    this.actions = const [],
  });

  final String label;
  final String count;

  /// What the list is filtered by. Null for a list with no filter.
  final String? filter;
  final ValueChanged<String>? onFilterChanged;
  final String filterHint;

  /// The button that opens the list's filter panel.
  final Widget? facets;

  /// Icon buttons, kept at the end of the strip.
  final List<Widget> actions;

  @override
  State<CompactToolbar> createState() => _CompactToolbarState();
}

class _CompactToolbarState extends State<CompactToolbar> {
  /// Starts open on a list that is already filtered, so what is hiding the
  /// rest of it is on screen.
  late var _filtering = widget.filter?.isNotEmpty ?? false;

  @override
  void didUpdateWidget(CompactToolbar old) {
    super.didUpdateWidget(old);
    // Filtered from elsewhere: search's "N more" does that.
    if ((widget.filter?.isNotEmpty ?? false) && (old.filter?.isEmpty ?? true)) {
      _filtering = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_filtering) {
      return Row(
        children: [
          IconButton(
            tooltip: tr('Close the filter'),
            onPressed: () {
              widget.onFilterChanged?.call('');
              setState(() => _filtering = false);
            },
            icon: const Icon(Icons.arrow_back),
          ),
          Expanded(
            child: FilterField(
              value: widget.filter ?? '',
              width: null,
              hint: widget.filterHint,
              leading: widget.facets,
              autofocus: widget.filter?.isEmpty ?? true,
              onChanged: (value) => widget.onFilterChanged?.call(value),
            ),
          ),
          const SizedBox(width: 8),
        ],
      );
    }

    return Row(
      children: [
        const SizedBox(width: 8),
        // Not a control: pressing on it moves the window, like the rest of the
        // title bar that has nothing on it.
        Expanded(
          child: IgnorePointer(child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(height: 1.15),
              ),
              Text(
                widget.count,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          )),
        ),
        if (widget.onFilterChanged != null)
          IconButton(
            tooltip: widget.filterHint,
            onPressed: () => setState(() => _filtering = true),
            icon: const Icon(Icons.search),
          ),
        ?widget.facets,
        ...widget.actions,
      ],
    );
  }
}
