import 'dart:io';

import 'package:marmelade/domain/version.dart';

/// Prints the Android version code of a version: `dart run
/// tool/android_version_code.dart 0.5.4`.
void main(List<String> args) {
  final version = args.length == 1 ? AppVersion.tryParse(args.single) : null;
  if (version == null) {
    stderr.writeln('Give one version, such as 0.5.4.');
    exit(64);
  }
  stdout.writeln(version.androidVersionCode);
}
