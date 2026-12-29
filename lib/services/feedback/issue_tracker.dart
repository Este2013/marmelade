import 'dart:convert';

import 'package:http/http.dart' as http;
import '../../l10n/tr.dart';

/// One report on GitHub, as the list of somebody's feedback shows it.
class TrackedIssue {
  const TrackedIssue({
    required this.number,
    required this.title,
    required this.url,
    required this.author,
    required this.open,
    required this.comments,
    required this.updatedAt,
  });

  final int number;
  final String title;
  final Uri url;
  final String author;
  final bool open;
  final int comments;
  final DateTime updatedAt;

  static TrackedIssue? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = Uri.tryParse('${json['html_url']}');
    final updated = DateTime.tryParse('${json['updated_at']}');
    final user = json['user'];
    if (json['number'] is! int || url == null || updated == null || user is! Map) return null;
    // Opened from here, so only ever a page on GitHub.
    if (url.scheme != 'https' || url.host != 'github.com') return null;
    return TrackedIssue(
      number: json['number'] as int,
      title: '${json['title']}',
      url: url,
      author: '${user['login']}',
      open: json['state'] == 'open',
      comments: json['comments'] is int ? json['comments'] as int : 0,
      updatedAt: updated,
    );
  }
}

/// Why the list could not be had, in words for the person.
class IssueTrackerException implements Exception {
  const IssueTrackerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Finds the reports somebody wrote or took part in.
///
/// Without signing in, which the app has no way to do safely, GitHub says who
/// wrote an issue, commented on it or was named in it -- but not who follows
/// it. That list is only for the account itself, on GitHub's own page.
class IssueTracker {
  IssueTracker({required this.repository, http.Client? client}) : _client = client ?? http.Client();

  /// `owner/name` on GitHub.
  final String repository;
  final http.Client _client;

  /// What GitHub allows in a user name, which also keeps anything else typed
  /// out of the search.
  static final _userName = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$');

  static bool isUserName(String text) => _userName.hasMatch(text);

  Future<List<TrackedIssue>> involving(String user) async {
    final http.Response response;
    try {
      response = await _client.get(
        Uri.https('api.github.com', '/search/issues', {
          'q': 'repo:$repository is:issue involves:$user',
          'sort': 'updated',
          'per_page': '50',
        }),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
      ).timeout(const Duration(seconds: 12));
    } catch (_) {
      throw IssueTrackerException(tr('Could not reach GitHub. Check your connection.'));
    }
    switch (response.statusCode) {
      case 200:
        break;
      case 422:
        throw IssueTrackerException('GitHub knows nobody called $user.');
      case 403 || 429:
        throw const IssueTrackerException('GitHub is asking for a break. Try again in a minute.');
      case final status:
        throw IssueTrackerException('GitHub answered $status.');
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    final items = body is Map ? body['items'] : null;
    return [
      if (items is List)
        for (final item in items) ?TrackedIssue.fromJson(item),
    ];
  }

  void dispose() => _client.close();
}
