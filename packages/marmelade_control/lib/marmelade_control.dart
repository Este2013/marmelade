/// The wire contract of marmelade's local control API.
///
/// See docs/CONTROL-API.md for the prose version. Everything here is plain
/// Dart with no dependencies: the app serves it, the MCP adapter and any
/// other client read it, and neither side may grow its own copy.
library;

export 'src/api_version.dart';
export 'src/discovery.dart';
export 'src/dto.dart';
export 'src/edits.dart';
export 'src/events.dart';
export 'src/policy.dart';
export 'src/refs.dart';
