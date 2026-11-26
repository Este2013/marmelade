import 'package:flutter/semantics.dart';

import '../logging/app_log.dart';

/// Says in the log when the platform turns accessibility on or off.
///
/// On Windows the engine builds its accessibility bridge only once something
/// sends the window a UI Automation or MSAA query. A screen reader does, but so
/// does any tool that reads other programs' windows, and a program nobody asks
/// never has one. That bridge has a crash in it (flutter/flutter#175041) that
/// ends the whole process with nothing in the Dart log, so the log alone cannot
/// tell that crash from any other silent exit.
///
/// This line can. A run that ends without a `session end` and without a line
/// from here saying accessibility was on is not that bug; one that has it says
/// when the asking began, which is the thing to line up against whatever else
/// was running on the machine at the time.
///
/// Flutter-only, like [installErrorHandlers]: it needs the semantics binding.
class AccessibilityWatch {
  var _started = false;

  void start() {
    if (_started) return;
    _started = true;

    final binding = SemanticsBinding.instance;
    // The baseline, so that a session with no later line reads as "never
    // switched on" rather than "was not being watched".
    AppLog.instance.info(
      'accessibility is ${binding.semanticsEnabled ? 'on' : 'off'} at startup',
      tag: 'a11y',
    );
    binding.addSemanticsEnabledListener(_changed);
  }

  void stop() {
    if (!_started) return;
    _started = false;
    SemanticsBinding.instance.removeSemanticsEnabledListener(_changed);
  }

  void _changed() {
    final on = SemanticsBinding.instance.semanticsEnabled;
    AppLog.instance.info(
      'accessibility switched ${on ? 'on' : 'off'} by the platform',
      tag: 'a11y',
    );
  }
}
