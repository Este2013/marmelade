import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../data/repositories/settings_repository.dart';
import '../../services/feedback/issue_tracker.dart';
import '../../l10n/tr.dart';

final issueTrackerProvider = Provider<IssueTracker>((ref) {
  final tracker = IssueTracker(repository: 'Este2013/marmelade');
  ref.onDispose(tracker.dispose);
  return tracker;
});

/// What became of somebody's reports and requests.
Future<void> showFeedbackDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (context) => const FeedbackDialog());

class FeedbackDialog extends ConsumerStatefulWidget {
  const FeedbackDialog({super.key});

  @override
  ConsumerState<FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends ConsumerState<FeedbackDialog> {
  final _name = TextEditingController();

  /// Whose reports are listed. Null while it has to be asked for.
  String? _user;
  Future<List<TrackedIssue>>? _issues;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final user = await ref.read(settingsRepositoryProvider).get(SettingKeys.githubUser, '');
    if (mounted && user.isNotEmpty && _user == null) _look(user);
  }

  void _look(String user) {
    setState(() {
      _user = user;
      // Shown by the list; it may fail before the list is there to hear of it.
      _issues = ref.read(issueTrackerProvider).involving(user)..ignore();
    });
  }

  Future<void> _submit() async {
    final user = _name.text.trim().replaceFirst('@', '');
    if (!IssueTracker.isUserName(user)) return;
    _look(user);
    await ref.read(settingsRepositoryProvider).set(SettingKeys.githubUser, user);
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(tr('Your feedback'))),
          if (user != null)
            IconButton(tooltip: tr('Look again'), onPressed: () => _look(user), icon: const Icon(Icons.refresh)),
        ],
      ),
      content: SizedBox(width: 520, height: user == null ? null : 380, child: user == null ? _ask() : _list(user)),
      actions: [
        if (user != null)
          TextButton(
            onPressed: () => setState(() {
              _name.text = user;
              _user = null;
            }),
            child: Text(tr('Not you?')),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Close'))),
        if (user == null)
          FilledButton(
            onPressed: IssueTracker.isUserName(_name.text.trim().replaceFirst('@', '')) ? _submit : null,
            child: Text(tr('Show')),
          ),
      ],
    );
  }

  Widget _ask() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(tr('What is your name on GitHub?')),
      const SizedBox(height: 12),
      TextField(
        controller: _name,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: tr('GitHub user name'), border: OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
    ],
  );

  Widget _list(String user) => FutureBuilder(
    future: _issues,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final issues = snapshot.data;
      final String? message = issues == null
          ? '${snapshot.error}'
          : issues.isEmpty
              ? tr('Nothing from {0} yet.\nA new report can take a minute to show.', [user])
              : null;
      return Column(
        children: [
          Expanded(
            child: message != null
                ? Center(child: Text(message, textAlign: TextAlign.center))
                : ListView(
                    children: [for (final issue in issues!) _IssueTile(issue: issue, mine: issue.author.toLowerCase() == user.toLowerCase())],
                  ),
          ),
          const Divider(height: 1),
          // Only the account itself can see this list, on GitHub.
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.notifications_outlined),
            title: Text(tr('Issues you follow')),
            subtitle: Text(tr('On GitHub, signed in')),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => launchUrl(
              Uri.parse('https://github.com/notifications/subscriptions'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      );
    },
  );
}

class _IssueTile extends StatelessWidget {
  const _IssueTile({required this.issue, required this.mine});

  final TrackedIssue issue;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        issue.open ? Icons.adjust : Icons.check_circle_outline,
        color: issue.open ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: Text(issue.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          issue.open ? tr('Still open') : tr('Closed'),
          if (issue.comments > 0) tr('{0} {0:comment|comments}', [issue.comments]),
          if (!mine) tr('by {0}', [issue.author]),
        ].join(' · '),
      ),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => launchUrl(issue.url, mode: LaunchMode.externalApplication),
    );
  }
}
