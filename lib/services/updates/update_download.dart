import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'update_service.dart';
import '../../l10n/tr.dart';

/// Something about an update went wrong, in words for the person reading them.
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The person stopped the download.
class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

/// Fetches the file of a release, and proves it is the one that was published.
class UpdateDownloader {
  UpdateDownloader({http.Client? client, this.stallTimeout = const Duration(seconds: 30)})
      : _client = client ?? http.Client();

  final http.Client _client;

  /// How long the connection may say nothing before it counts as lost. There
  /// is no limit on the whole download: a slow line is still a working one.
  final Duration stallTimeout;

  /// Downloads [asset] into [directory] and returns the checked file.
  ///
  /// A file that is already there and matches is used as it is, so stopping
  /// halfway through installing does not cost a second download. Anything that
  /// does not match in size or in SHA-256 is deleted, never returned.
  Future<File> fetch(
    UpdateAsset asset,
    Directory directory, {
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    await directory.create(recursive: true);
    final target = File(p.join(directory.path, p.basename(asset.name)));
    if (await target.exists()) {
      if (await _matches(target, asset)) return target;
      await target.delete();
    }

    final partial = File('${target.path}.part');
    final sink = partial.openWrite();
    var open = true;
    try {
      final response = await _client
          .send(http.Request('GET', asset.url))
          .timeout(stallTimeout);
      if (response.statusCode != 200) {
        throw UpdateException(
            tr('The download was refused ({0}).', [response.statusCode]));
      }

      var received = 0;
      await for (final chunk in response.stream.timeout(stallTimeout)) {
        if (isCancelled?.call() ?? false) throw const UpdateCancelled();
        received += chunk.length;
        if (received > asset.size) throw _notWhatWasPublished;
        sink.add(chunk);
        // Lets the disk keep up, rather than holding the file in memory.
        await sink.flush();
        onProgress?.call(received / asset.size);
      }
      await sink.close();
      open = false;

      if (!await _matches(partial, asset)) {
        throw _notWhatWasPublished;
      }
      return await partial.rename(target.path);
    } on UpdateException {
      rethrow;
    } on UpdateCancelled {
      rethrow;
    } on FileSystemException catch (error) {
      throw UpdateException(tr('The update could not be saved: {0}.', [error.message]));
    } on Exception {
      throw UpdateException(
          tr('The download stopped. Check your connection and try again.'));
    } finally {
      if (open) {
        try {
          await sink.close();
        } catch (_) {
          // Already being reported.
        }
      }
      if (await partial.exists()) await partial.delete();
    }
  }

  static UpdateException get _notWhatWasPublished => UpdateException(
    tr('The download does not match what was published, so it was thrown away. Try again.'),
  );

  Future<bool> _matches(File file, UpdateAsset asset) async {
    if (await file.length() != asset.size) return false;
    return '${await sha256.bind(file.openRead()).first}' == asset.sha256;
  }

  void dispose() => _client.close();
}
