import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/logging/app_log.dart';
import '../../domain/version.dart';
import '../../l10n/tr.dart';
import 'update_download.dart' show UpdateException;

/// What a check for updates found.
sealed class UpdateStatus {
  const UpdateStatus();
}

/// The running version is the newest published one.
class UpToDate extends UpdateStatus {
  const UpToDate(this.current);

  final AppVersion current;
}

/// The file a release carries for one platform.
class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final String name;
  final Uri url;
  final int size;

  /// What GitHub measured the file to be when it was uploaded, in lower-case
  /// hex. A download that does not match is never used.
  final String sha256;

  /// Reads one entry of a release's `assets`. Null when it is incomplete,
  /// still uploading, or has no digest: a file that cannot be checked is not
  /// one the app will install.
  static UpdateAsset? fromJson(Object? json) {
    if (json is! Map) return null;
    if (json['state'] case final String state when state != 'uploaded') {
      return null;
    }
    final name = json['name'];
    final url = json['browser_download_url'];
    final size = json['size'];
    final digest = json['digest'];
    if (name is! String || url is! String || size is! int) return null;
    if (digest is! String) return null;
    final match =
        RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch(digest.toLowerCase());
    final uri = Uri.tryParse(url);
    if (match == null || uri == null) return null;
    return UpdateAsset(
      name: name,
      url: uri,
      size: size,
      sha256: match.group(1)!,
    );
  }
}

/// Which of a release's files this build updates itself from.
enum UpdatePlatform {
  windows('-windows-x64.zip'),
  android('-android.apk');

  const UpdatePlatform(this.assetSuffix);

  /// How the release workflow ends the file's name.
  final String assetSuffix;
}

/// Something newer is published.
class UpdateAvailable extends UpdateStatus {
  const UpdateAvailable({
    required this.current,
    required this.latest,
    required this.url,
    this.asset,
    this.notes,
    this.publishedAt,
  });

  final AppVersion current;
  final AppVersion latest;

  /// The release page, which is where a person goes to get it.
  final String url;

  /// What to install, or null when the release has nothing this build can
  /// install by itself. The release page is then the only way.
  final UpdateAsset? asset;

  final String? notes;
  final DateTime? publishedAt;
}

/// The check could not be made, or could not be understood.
///
/// A distinct state rather than "up to date": no network is not the same as no
/// update, and quietly reporting the latter is how an app stops being trusted.
class UpdateCheckFailed extends UpdateStatus {
  const UpdateCheckFailed(this.reason, {this.current});

  final String reason;
  final AppVersion? current;
}

/// Asks GitHub whether there is a newer release.
///
/// Read-only and unauthenticated: it fetches the releases list and compares
/// versions. Downloading and installing what it finds is somebody else's job --
/// see `UpdateController`.
class UpdateService {
  UpdateService({
    required this.repository,
    required this.currentVersion,
    this.platform = UpdatePlatform.windows,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// `owner/name` on GitHub.
  final String repository;

  /// The version this build reports.
  final String currentVersion;

  /// Whose file to look for in a release.
  final UpdatePlatform platform;

  final http.Client _client;

  /// Where releases are listed. Only a build made to test updating points this
  /// anywhere else, with `--dart-define`; a finished build cannot be redirected.
  static const _api = String.fromEnvironment(
    'MARMELADE_UPDATE_API',
    defaultValue: 'https://api.github.com',
  );

  static const _headers = {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  static const _timeout = Duration(seconds: 10);

  /// Checks for a newer release.
  ///
  /// [includePreReleases] follows the channel setting: someone on the stable
  /// channel should not be offered a beta, and someone who opted into betas
  /// should not have to watch for them by hand.
  Future<UpdateStatus> check({bool includePreReleases = false}) async {
    final current = AppVersion.tryParse(currentVersion);
    if (current == null) {
      return UpdateCheckFailed(tr('This build has no readable version number.'));
    }

    // Enough to find the newest release even when the last few were drafts or
    // pre-releases that this channel ignores.
    final uri = Uri.parse('$_api/repos/$repository/releases?per_page=15');

    try {
      final response = await _client.get(
        uri,
        headers: _headers,
      ).timeout(_timeout);

      if (response.statusCode == 404) {
        return UpdateCheckFailed(
          tr('No releases have been published yet.'),
          current: current,
        );
      }
      if (response.statusCode != 200) {
        return UpdateCheckFailed(
          tr('GitHub answered {0}.', [response.statusCode]),
          current: current,
        );
      }

      final body = jsonDecode(response.body);
      if (body is! List) {
        return UpdateCheckFailed(
          tr('GitHub sent something unreadable.'),
          current: current,
        );
      }

      ({
        AppVersion version,
        Map<String, dynamic> release,
        UpdateAsset? asset,
      })? best;
      for (final entry in body) {
        if (entry is! Map<String, dynamic>) continue;
        if (entry['draft'] == true) continue;
        if (entry['prerelease'] == true && !includePreReleases) continue;

        final tag = entry['tag_name'];
        if (tag is! String) continue;
        final version = AppVersion.tryParse(tag);
        // A tag that is not a version is somebody else's tag.
        if (version == null) continue;
        final asset = _assetOf(entry);
        // A release without an APK is no update to a phone, and the ones from
        // before the Android version have none.
        if (asset == null && platform == UpdatePlatform.android) continue;
        if (best == null || version > best.version) {
          best = (version: version, release: entry, asset: asset);
        }
      }

      if (best == null) {
        return UpdateCheckFailed(
          includePreReleases
              ? tr('No releases found.')
              : tr('No stable releases found. Try the beta channel.'),
          current: current,
        );
      }

      if (!(best.version > current)) return UpToDate(current);

      final publishedAt = best.release['published_at'];
      final notes = best.release['body'];
      return UpdateAvailable(
        current: current,
        latest: best.version,
        url: best.release['html_url'] as String? ??
            'https://github.com/$repository/releases',
        asset: best.asset,
        notes: notes is String && notes.trim().isNotEmpty ? notes.trim() : null,
        publishedAt:
            publishedAt is String ? DateTime.tryParse(publishedAt) : null,
      );
    } catch (error) {
      // Offline, DNS, a proxy, a rate limit: all the same to someone looking
      // at the screen, and none of them mean "up to date".
      AppLog.instance.warn(
        'the update check could not reach GitHub',
        fields: {'error': '$error'},
      );
      return UpdateCheckFailed(
        tr('Could not reach GitHub. Check your connection.'),
        current: current,
      );
    }
  }

  /// The file called [name] in the release of the running version itself, beta
  /// or not. Throws an [UpdateException] when it cannot be had.
  Future<UpdateAsset> fileOfThisVersion(String name) async {
    final http.Response response;
    try {
      response = await _client.get(
        Uri.parse('$_api/repos/$repository/releases/tags/v$currentVersion'),
        headers: _headers,
      ).timeout(_timeout);
    } catch (error) {
      AppLog.instance.warn(
        'a file of this version could not be looked up on GitHub',
        fields: {'file': name, 'error': '$error'},
      );
      throw UpdateException(tr('Could not reach GitHub. Check your connection.'));
    }
    if (response.statusCode != 200 && response.statusCode != 404) {
      throw UpdateException(tr('GitHub answered {0}.', [response.statusCode]));
    }
    if (response.statusCode == 200) {
      final Object? release;
      try {
        release = jsonDecode(response.body);
      } on FormatException {
        throw UpdateException(tr('GitHub sent something unreadable.'));
      }
      final assets = release is Map ? release['assets'] : null;
      for (final entry in assets is List ? assets : const []) {
        final asset = UpdateAsset.fromJson(entry);
        if (asset != null && asset.name == name) return asset;
      }
    }
    throw UpdateException(tr('Version {0} has no such file on GitHub.', [currentVersion]));
  }

  UpdateAsset? _assetOf(Map<String, dynamic> release) {
    final assets = release['assets'];
    if (assets is! List) return null;
    for (final entry in assets) {
      final asset = UpdateAsset.fromJson(entry);
      if (asset != null && asset.name.endsWith(platform.assetSuffix)) {
        return asset;
      }
    }
    return null;
  }

  void dispose() => _client.close();
}
