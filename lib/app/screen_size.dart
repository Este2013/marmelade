import 'package:flutter/material.dart';

/// Narrower than this, the app is laid out for a phone held upright: a bar of
/// sections along the bottom instead of the rail, one column instead of a
/// picture beside its text, and icons where a wide window has room for words.
///
/// About width alone, not about the platform. The app's window on a computer
/// cannot be made this narrow, so nothing there ever sees it.
const compactWidth = 600.0;

/// Whether the screen is as narrow as a phone's.
bool isCompact(BuildContext context) =>
    MediaQuery.sizeOf(context).width < compactWidth;

/// The margin on either side of a page's content.
double pageMargin(BuildContext context) => isCompact(context) ? 16 : 24;
