import 'package:flutter/material.dart';

import '../core/os/platform_support.dart';

/// Opens a context menu on a long press, where there is no right button.
///
/// Wrapped around whatever already answers a right-click. With a mouse it is
/// not there at all: holding the button down on an album has always meant
/// picking it up.
class LongPressMenu extends StatelessWidget {
  const LongPressMenu({super.key, required this.onMenu, required this.child});

  /// Called with where the finger is. Null when there is no menu to open.
  final void Function(Offset at)? onMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isTouch || onMenu == null) return child;
    return GestureDetector(
      onLongPressStart: (details) {
        Feedback.forLongPress(context);
        onMenu!(details.globalPosition);
      },
      child: child,
    );
  }
}
