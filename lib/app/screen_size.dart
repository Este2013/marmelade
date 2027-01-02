import 'package:flutter/material.dart';

import '../core/os/platform_support.dart';

/// Narrower than this, the app is laid out for a phone held upright: a bar of
/// sections along the bottom instead of the rail, one column instead of a
/// picture beside its text, and icons where a wide window has room for words.
///
/// About room, not about what the app runs on: a window on a computer can be made
/// this narrow too, and still has a mouse. What depends on fingers asks
/// `isTouch` instead.
const compactWidth = 600.0;

/// [compactWidth] on a computer. Later than on a phone held sideways, which is
/// short of height and wants its sections beside the page: a window that is
/// both narrow and has a rail leaves the page too little for two columns.
const compactWindowWidth = 720.0;

/// Whether the screen is as narrow as a phone's.
bool isCompact(BuildContext context) =>
    MediaQuery.sizeOf(context).width <
    (isDesktop ? compactWindowWidth : compactWidth);

/// Narrower than this, a row of buttons beside the rail keeps its icons and
/// leaves out their words: the rail takes some of the width, and on a computer
/// so do the window's own buttons.
const shortToolbarWidth = 860.0;

/// Whether toolbars are down to their icons. Always so where [isCompact] is.
bool isToolbarShort(BuildContext context) =>
    MediaQuery.sizeOf(context).width < shortToolbarWidth;

/// Whether the title bar has room for a page's name only if most buttons go.
///
/// A phone gives the whole width to it. A window this small gives a third to
/// its own buttons.
bool isTitleBarTight(BuildContext context) =>
    isDesktop && MediaQuery.sizeOf(context).width < 500;

/// The margin on either side of a page's content.
double pageMargin(BuildContext context) => isCompact(context) ? 16 : 24;

/// Brings dialogs closer to the sides of a narrow screen, where Material's own
/// margins leave a form less than two thirds of the width.
Widget fitDialogs(BuildContext context, Widget? child) {
  if (!isCompact(context)) return child!;
  final theme = Theme.of(context);
  return Theme(
    data: theme.copyWith(
      dialogTheme: theme.dialogTheme.copyWith(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      ),
    ),
    child: child!,
  );
}
