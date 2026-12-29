import 'package:flutter/material.dart';

import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/time_text.dart';
import '../../l10n/tr.dart';

/// Matches one of [AppLog]'s own lines: `HH:MM:SS.mmm  LEVEL  [tag] message`.
/// Whitespace is matched loosely rather than assuming the exact column
/// widths the writer pads to, so this survives a formatting tweak there.
/// The date is optional so that logs written before timestamps carried one
/// still colour correctly rather than falling back to plain grey -- a log
/// file outlives the build that wrote it, and the one worth reading is
/// usually the one from before the thing being investigated was changed.
final _logLinePattern = RegExp(
    r'^((?:\d{2}-\d{2} )?\d{2}:\d{2}:\d{2}\.\d{3})\s+(\S+)\s+(?:\[(\w+)\]\s+)?(.*)$');

/// Colours one already-formatted log line for display: the timestamp in
/// green, the level in a colour keyed to its severity, a `[tag]` in grey,
/// and the message itself left as the theme's own text colour.
///
/// A line this cannot parse -- a wrapped stack frame, an error's own indented
/// detail line -- is not a bug to fail loudly over: it prints uncoloured
/// rather than disappearing.
///
/// Every colour is picked separately for light and dark, rather than derived
/// from one value: green legible on a near-black background reads as barely
/// there on a near-white one, and the reverse for a colour picked the other
/// way -- there is no single shade that works against both, only two that
/// agree on what they mean.
TextSpan _colourLogLine(String line, ColorScheme scheme) {
  final match = _logLinePattern.firstMatch(line);
  if (match == null) {
    return TextSpan(
      text: line,
      style: TextStyle(color: scheme.onSurfaceVariant),
    );
  }

  final dark = scheme.brightness == Brightness.dark;
  final timestamp = match.group(1)!;
  final levelTag = match.group(2)!;
  final tag = match.group(3);
  final rest = match.group(4) ?? '';
  final level = LogLevel.values.where((l) => l.tag.trim() == levelTag.trim()).firstOrNull;

  final timestampColor = dark ? const Color(0xFF7EE2A0) : const Color(0xFF1B7A38);
  final levelColor = switch (level) {
    LogLevel.trace => dark ? const Color(0xFF98A5B3) : const Color(0xFF5B6472),
    LogLevel.debug => dark ? const Color(0xFFBFC8D2) : const Color(0xFF3F4750),
    LogLevel.info => dark ? const Color(0xFF8AC1FF) : const Color(0xFF11579E),
    LogLevel.warn => dark ? const Color(0xFFFFC24D) : const Color(0xFF8A5A00),
    LogLevel.error => dark ? const Color(0xFFFF8A8A) : const Color(0xFFB3261E),
    null => scheme.onSurface,
  };
  final tagColor = dark ? const Color(0xFFA6ADB4) : const Color(0xFF6B7280);

  return TextSpan(
    style: TextStyle(color: scheme.onSurface),
    children: [
      TextSpan(
        text: timestamp,
        style: TextStyle(color: timestampColor, fontWeight: FontWeight.w600),
      ),
      const TextSpan(text: '  '),
      TextSpan(
        text: levelTag,
        style: TextStyle(color: levelColor, fontWeight: FontWeight.w600),
      ),
      const TextSpan(text: '  '),
      if (tag != null)
        TextSpan(
          text: '[$tag] ',
          style: TextStyle(color: tagColor),
        ),
      TextSpan(text: rest),
    ],
  );
}

/// The lines of a log, newest last and in sight first.
class LogLines extends StatelessWidget {
  const LogLines(this.lines, {super.key});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: lines.isEmpty
          ? Center(child: Text(tr('Nothing logged yet.'), style: theme.textTheme.bodySmall))
          : SelectionArea(
              child: ListView.builder(
                reverse: true,
                itemCount: lines.length,
                itemBuilder: (context, index) => Text.rich(
                  _colourLogLine(lines[lines.length - 1 - index], theme.colorScheme),
                  // Android has no Consolas, but it has a "monospace".
                  style: TextStyle(fontFamily: isTouch ? 'monospace' : 'Consolas', fontSize: 11, height: 1.45),
                ),
              ),
            ),
    );
  }
}

/// This session's log in a window of its own, where there is no room for it on
/// the page.
Future<void> showLogDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const _LogDialog(),
);

class _LogDialog extends StatefulWidget {
  const _LogDialog();

  @override
  State<_LogDialog> createState() => _LogDialogState();
}

class _LogDialogState extends State<_LogDialog> {
  late var _lines = AppLog.instance.readAllLines();

  @override
  Widget build(BuildContext context) {
    final file = AppLog.instance.file;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(tr('Session log'))),
          IconButton(
            tooltip: tr('Reload'),
            onPressed: () => setState(() => _lines = AppLog.instance.readAllLines()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      content: SizedBox(
        width: 640,
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('{0}, newest last', [pluralize(_lines.length, 'line')]), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Expanded(child: LogLines(_lines)),
          ],
        ),
      ),
      actions: [
        if (isTouch && file != null) TextButton(onPressed: () => shareFile(file), child: Text(tr('Share'))),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Close'))),
      ],
    );
  }
}
