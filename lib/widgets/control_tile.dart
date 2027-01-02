import 'package:flutter/material.dart';

import '../app/screen_size.dart';
import 'mouse_scrolls_sideways.dart';

/// A setting with a control too wide to share a line on a phone: a row of
/// choices, a dropdown.
///
/// An ordinary [ListTile] where there is room, the control at its end. On a
/// phone the control goes under the text, in line with it.
class ControlTile extends StatelessWidget {
  const ControlTile({
    super.key,
    required this.leading,
    required this.title,
    required this.control,
    this.subtitle,
  });

  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final Widget control;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // By its own room rather than the screen's: a narrow card on a wide
    // screen has no more of it than a phone.
    builder: (context, box) => _build(context, stacked: box.maxWidth < compactWidth),
  );

  Widget _build(BuildContext context, {required bool stacked}) {
    if (!stacked) {
      return ListTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: control,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(leading: leading, title: title, subtitle: subtitle),
        Padding(
          padding: EdgeInsets.fromLTRB(isCompact(context) ? 16 : 56, 0, 16, 12),
          // Scrolls rather than overflows, for large text on a small phone.
          child: MouseScrollsSideways(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: control,
            ),
          ),
        ),
      ],
    );
  }
}
