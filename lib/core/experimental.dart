import 'package:flutter/foundation.dart';

/// Whether the unfinished franchise work is on: parts and what is drawn from
/// them (Chapters, Path, Seasons, Map), Cast, versions and threads, and "theme
/// of".
///
/// On while developing and in tests, off in a release build unless it is built
/// with `--dart-define=MARMELADE_EXPERIMENTAL=true`. Off means not shown and not
/// offered to connected apps. The tables are there either way and nothing in
/// them is touched, so a library filled by one build opens in the other and
/// everything is back once this is on.
///
/// A variable only so that a test can turn it off.
bool experimentalFranchises = const bool.fromEnvironment(
  'MARMELADE_EXPERIMENTAL',
  defaultValue: !kReleaseMode,
);
