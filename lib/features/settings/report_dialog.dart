import 'dart:async';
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
import '../../services/feedback/report_draft.dart';
import 'settings_view.dart' show repositoryUrl;
import '../../l10n/tr.dart';

/// How long an address may be. Windows opens none past 2083 characters, and
/// GitHub refuses one well past this after sending somebody through its sign-in.
int get _maxAddress => Platform.isWindows ? 2000 : 4000;

final reportDraftsProvider =
    Provider((ref) => ReportDrafts(ref.watch(settingsRepositoryProvider)));

final reportDraftProvider = StreamProvider.autoDispose
    .family<ReportDraft, IssueKind>((ref, kind) => ref.watch(reportDraftsProvider).watch(kind));

/// Writes to the project: a bug, with what is needed to find it, or an idea.
Future<void> showReportDialog(BuildContext context, IssueKind kind) =>
    showDialog<void>(
      context: context,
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

  late final _drafts = ref.read(reportDraftsProvider);
  Timer? _saving;

  /// The draft was opened on GitHub or shared before.
  var _handedOver = false;

  bool get _hasText => _title.text.trim().isNotEmpty || _description.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final draft = await _drafts.load(widget.kind);
    // Somebody may have begun typing before it was read.
    if (!mounted || draft.isEmpty || _hasText) return;
    setState(() {
      _title.text = draft.title;
      _description.text = draft.description;
      _handedOver = draft.handedOver;
    });
  }

  /// Written down as it is typed: the app may be closed from outside, and a
  /// phone does not ask before it does that.
  void _changed() {
    setState(() => _handedOver = false);
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() {
    _saving?.cancel();
    _saving = null;
    return _drafts.save(
      widget.kind,
      ReportDraft(title: _title.text, description: _description.text, handedOver: _handedOver),
    );
  }

  Future<void> _discard() async {
    _saving?.cancel();
    _saving = null;
    setState(() {
      _title.clear();
      _description.clear();
      _handedOver = false;
    });
    await _drafts.discard(widget.kind);
  }

  @override
  void dispose() {
    if (_saving != null) unawaited(_save());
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
    if (opened) {
      _handedOver = true;
      await _save();
      if (!mounted) return;
      navigator.pop();
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          !opened
              ? tr('No browser could be opened.')
              : form.complete
                  ? tr('Check it on GitHub, then send it there.')
                  : tr('The report was too long to hand over, so it is on the clipboard. Paste it on GitHub.'),
        ),
      ),
    );
  }

  /// To whoever can pass it on.
  Future<void> _passOn() async {
    final messenger = ScaffoldMessenger.of(context);
    final report = await _report();
    final text = '${report.title.trim()}\n\n${report.body}';
    if (Platform.isAndroid) {
      await shareText(text, subject: report.title.trim());
    } else {
      await Clipboard.setData(ClipboardData(text: text));
      messenger.showSnackBar(SnackBar(content: Text(tr('Report copied'))));
    }
    if (!mounted) return;
    setState(() => _handedOver = true);
    await _save();
  }

  /// The two ways on for somebody who has no GitHub account.
  Future<void> _withoutAccount() async {
    final share = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('No GitHub account?')),
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: Icon(Platform.isAndroid ? Icons.share_outlined : Icons.copy_all_outlined),
            title: Text(Platform.isAndroid ? tr('Share the report') : tr('Copy the report')),
            subtitle: Text(tr('Send it to whoever gave you Marmelade.')),
            onTap: () => Navigator.of(context).pop(true),
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.person_add_alt),
            title: Text(tr('Create an account')),
            subtitle: Text(tr('It is free. Your draft waits here.')),
            onTap: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
    if (share == null || !mounted) return;
    if (share) return _passOn();
    await _save();
    await launchUrl(Uri.parse('https://github.com/signup'), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final version = ref.watch(appVersionProvider).value;
    final small = theme.textTheme.bodySmall;

    return AlertDialog(
      title: Text(_isBug ? tr('Report a bug') : tr('Request a feature')),
      scrollable: true,
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _handedOver
                  ? tr('You already passed this one on. Start over for a new one.')
                  : tr('Opens a form on GitHub, where anybody can read it. You send it there.'),
              style: small,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('In a few words')),
              onChanged: (_) => _changed(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              textCapitalization: TextCapitalization.sentences,
              minLines: 3,
              maxLines: 8,
              onChanged: (_) => _changed(),
              decoration: InputDecoration(
                labelText: _isBug
                    ? tr('What happened, and what you did before')
                    : tr('What you would like, and what for'),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            FutureBuilder<String>(
              future: _device,
              builder: (context, device) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Add the version and the device')),
                subtitle: Text('Marmelade ${version ?? '…'}, ${device.data ?? '…'}'),
                value: _withDevice,
                onChanged: (value) => setState(() => _withDevice = value),
              ),
            ),
            if (_isBug && (_withLog || _log.text.isNotEmpty)) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Add the log')),
                subtitle: Text(
                  tr('Without the names and paths it recognised. Remove what you like.'),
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
                  decoration: InputDecoration(
                    border: OutlineInputBorder(),
                    labelText: tr('What goes along'),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        if (_hasText)
          TextButton(
            onPressed: _discard,
            child: Text(_handedOver ? tr('Start over') : tr('Discard')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_hasText ? tr('Keep for later') : tr('Close')),
        ),
        TextButton(
          onPressed: _title.text.trim().isEmpty ? null : _withoutAccount,
          child: Text(tr('No account?')),
        ),
        FilledButton(
          onPressed: _title.text.trim().isEmpty ? null : _open,
          child: Text(tr('Open on GitHub')),
        ),
      ],
    );
  }
}
