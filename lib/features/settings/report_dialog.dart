import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/logging/app_log.dart';
import '../../core/logging/log_excerpt.dart';
import '../../core/os/platform_support.dart';
import '../../services/feedback/issue_report.dart';
import 'settings_view.dart' show repositoryUrl;

/// How long an address may be. Windows opens none past 2083 characters, and
/// GitHub refuses one well past this after sending somebody through its sign-in.
int get _maxAddress => Platform.isWindows ? 2000 : 4000;

/// Writes to the project: a bug, with what is needed to find it, or an idea.
Future<void> showReportDialog(BuildContext context, IssueKind kind) =>
    showDialog<void>(
      context: context,
      // Tapping beside it would throw away what was typed.
      barrierDismissible: false,
      builder: (context) => ReportDialog(kind: kind),
    );

class ReportDialog extends ConsumerStatefulWidget {
  const ReportDialog({super.key, required this.kind, this.logExcerptOverride});

  final IssueKind kind;

  /// The log to offer, for tests, which write none.
  final String? logExcerptOverride;

  @override
  ConsumerState<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends ConsumerState<ReportDialog> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  late final _log = TextEditingController(
    text: widget.logExcerptOverride ?? _readLog(),
  );
  late final _device = describeDevice();

  var _withDevice = true;
  late var _withLog = _isBug && _log.text.isNotEmpty;

  bool get _isBug => widget.kind == IssueKind.bug;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _log.dispose();
    super.dispose();
  }

  static String _readLog() {
    final log = AppLog.instance;
    final environment = Platform.environment;
    return withoutPrivateDetails(
      logExcerpt(current: log.readAllLines(), previous: _sessionBefore(log.file)),
      names: [
        environment['USERNAME'] ?? environment['USER'],
        if (!Platform.isAndroid) Platform.localHostname,
      ],
    );
  }

  static List<String> _sessionBefore(File? current) {
    if (current == null) return const [];
    try {
      // Named after when they started, so by name is by age.
      final older = [
        for (final file in current.parent.listSync().whereType<File>())
          if (p.extension(file.path) == '.log' &&
              p.basename(file.path).compareTo(p.basename(current.path)) < 0)
            file,
      ]..sort((a, b) => b.path.compareTo(a.path));
      return older.isEmpty ? const [] : older.first.readAsLinesSync();
    } on FileSystemException {
      return const [];
    }
  }

  Future<IssueReport> _report() async {
    final version = await ref.read(appVersionProvider.future);
    return IssueReport(
      kind: widget.kind,
      title: _title.text,
      description: _description.text,
      environment: _withDevice ? 'Marmelade $version\n${await _device}' : null,
      log: _withLog ? _log.text : null,
    );
  }

  Future<void> _open() async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final report = await _report();
    final form = report.form(repositoryUrl, maxLength: _maxAddress);
    if (!form.complete) {
      await Clipboard.setData(ClipboardData(text: report.body));
    }
    var opened = false;
    try {
      opened = await launchUrl(form.uri, mode: LaunchMode.externalApplication);
    } catch (error, stack) {
      AppLog.instance.warn('could not open the report page', error: error, stack: stack);
    }
    if (!mounted) return;
    if (opened) navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          !opened
              ? 'No browser could be opened.'
              : form.complete
                  ? 'Check it on GitHub, then send it there.'
                  : 'The report was too long to hand over, so it is on the clipboard. Paste it on GitHub.',
        ),
      ),
    );
  }

  /// For somebody without a GitHub account: to whoever can pass it on.
  Future<void> _passOn() async {
    final messenger = ScaffoldMessenger.of(context);
    final report = await _report();
    final text = '${report.title.trim()}\n\n${report.body}';
    if (Platform.isAndroid) {
      await shareText(text, subject: report.title.trim());
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(const SnackBar(content: Text('Report copied')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final version = ref.watch(appVersionProvider).value;
    final small = theme.textTheme.bodySmall;

    return AlertDialog(
      title: Text(_isBug ? 'Report a bug' : 'Request a feature'),
      scrollable: true,
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This fills in a form on GitHub, where anybody can read it. '
              'Nothing is sent until you submit it there, which takes a GitHub '
              'account. Without one, ${Platform.isAndroid ? 'share' : 'copy'} '
              'the report and pass it on.',
              style: small,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'In a few words'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              textCapitalization: TextCapitalization.sentences,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(
                labelText: _isBug
                    ? 'What happened, and what you did before'
                    : 'What you would like, and what for',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            FutureBuilder<String>(
              future: _device,
              builder: (context, device) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Add the version and the device'),
                subtitle: Text('Marmelade ${version ?? '…'}, ${device.data ?? '…'}'),
                value: _withDevice,
                onChanged: (value) => setState(() => _withDevice = value),
              ),
            ),
            if (_isBug && (_withLog || _log.text.isNotEmpty)) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Add the log'),
                subtitle: const Text(
                  'File paths, song titles and your name are taken out where '
                  'they are recognised. Read it, and remove what you would '
                  'rather keep to yourself.',
                ),
                value: _withLog,
                onChanged: (value) => setState(() => _withLog = value),
              ),
              if (_withLog)
                TextField(
                  controller: _log,
                  minLines: 4,
                  maxLines: 10,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 11, height: 1.45),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    labelText: 'What goes along',
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _title.text.trim().isEmpty ? null : _passOn,
          child: Text(Platform.isAndroid ? 'Share' : 'Copy'),
        ),
        FilledButton(
          onPressed: _title.text.trim().isEmpty ? null : _open,
          child: const Text('Open on GitHub'),
        ),
      ],
    );
  }
}
