import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A phone held upright.
const phoneSize = Size(411, 860);

/// The smallest phone worth caring about.
const smallPhoneSize = Size(360, 600);

/// Loads the fonts the app really uses. The test font draws every letter as a
/// square, twice as wide as real text, which overflows things that fit on a
/// phone.
///
/// A font once loaded stays for every test that comes after, so a group using
/// this goes last in its file.
Future<void> loadPhoneFonts() async {
  final fonts = p.join(
    Platform.environment['FLUTTER_ROOT'] ?? '',
    'bin/cache/artifacts/material_fonts',
  );
  for (final (family, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
  ]) {
    final bytes = File(p.join(fonts, file));
    if (!bytes.existsSync()) continue;
    await (FontLoader(family)
          ..addFont(Future.value(bytes.readAsBytesSync().buffer.asByteData())))
        .load();
  }
}

/// Makes the screen itself the size of a phone's, or of a window, not only the
/// surface drawn on: which layout to use is read from the screen.
void usePhoneScreen(WidgetTester tester, [Size size = phoneSize]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}
