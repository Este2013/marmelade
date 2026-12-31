import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/logging/app_log.dart';
import '../db/database.dart';

/// The application's settings, as a typed key/value store.
///
/// In the database rather than a preferences file so settings, the library and
/// the debug tooling all read from one place. The value is JSON and the type is
/// recorded next to it, so a setting that changes shape between versions is a
/// decode that fails loudly rather than a string that silently means something
/// else.
class SettingsRepository {
  SettingsRepository(this.db);

  final MarmeladeDatabase db;

  /// Reads a setting, returning [fallback] when it is absent or unreadable.
  ///
  /// A stored value that no longer decodes is a settings file half-upgraded,
  /// which should cost the default rather than the app's startup.
  Future<T> get<T>(String key, T fallback) async {
    final row = await db
        .customSelect(
          'SELECT value, value_type FROM settings WHERE key = ?1',
          variables: [Variable(key)],
          readsFrom: {db.settings},
        )
        .getSingleOrNull();
    if (row == null) return fallback;
    return _decode(key, row.read<String>('value'), fallback);
  }

  /// Watches a setting, so a change reaches every screen at once.
  Stream<T> watch<T>(String key, T fallback) => db
      .customSelect(
        'SELECT value, value_type FROM settings WHERE key = ?1',
        variables: [Variable(key)],
        readsFrom: {db.settings},
      )
      .watch()
      .map((rows) {
        if (rows.isEmpty) return fallback;
        return _decode(key, rows.first.read<String>('value'), fallback);
      });

  Future<void> set<T>(String key, T value) async {
    await db.into(db.settings).insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: key,
            value: jsonEncode(value),
            valueType: _typeOf(value),
            updatedAt: Value(DateTime.now().toUtc()),
          ),
        );
  }

  Future<void> remove(String key) async {
    await db.customUpdate(
      'DELETE FROM settings WHERE key = ?1',
      variables: [Variable(key)],
      updates: {db.settings},
      updateKind: UpdateKind.delete,
    );
  }

  /// Every setting, for the diagnostics view.
  Future<Map<String, String>> all() async {
    final rows = await db
        .customSelect('SELECT key, value FROM settings ORDER BY key')
        .get();
    return {
      for (final row in rows) row.read<String>('key'): row.read<String>('value'),
    };
  }

  T _decode<T>(String key, String encoded, T fallback) {
    try {
      final value = jsonDecode(encoded);
      if (value is T) return value;
      // An int written where a double is expected, which JSON does routinely.
      if (fallback is double && value is num) return value.toDouble() as T;
      AppLog.instance.warn(
        'a setting was stored as the wrong type',
        fields: {'key': key, 'stored': '${value.runtimeType}'},
      );
      return fallback;
    } catch (error) {
      AppLog.instance.warn(
        'a setting could not be decoded',
        fields: {'key': key, 'error': '$error'},
      );
      return fallback;
    }
  }

  static String _typeOf(Object? value) => switch (value) {
        bool() => 'bool',
        int() => 'int',
        double() => 'double',
        String() => 'string',
        _ => 'json',
      };
}

/// The keys the app stores, in one place so they cannot drift apart.
abstract final class SettingKeys {
  /// Whether the setup page has been gone through. It is shown until it has.
  static const setupDone = 'setup.done';

  static const themeMode = 'appearance.themeMode';
  static const accentSource = 'appearance.accentSource';
  static const customAccent = 'appearance.customAccent';

  /// An [AppLanguage] by name; the system's unless one was picked.
  static const language = 'appearance.language';
  /// How far apart the palette's foreground and background tones sit.
  static const contrast = 'appearance.contrast';

  /// How the palette is derived from the seed colour.
  static const paletteVariant = 'appearance.paletteVariant';

  /// Whether blurred artwork behind a page turns with the palette style.
  static const backdropFollowsPalette = 'appearance.backdropFollowsPalette';

  /// How aggressively artwork is resampled when drawn at a different size
  /// than it decoded at. A testing knob for reports of soft-looking covers.
  static const artworkFilterQuality = 'appearance.artworkFilterQuality';

  /// Skips the decode-time downscale and decodes every cover at its full
  /// stored resolution instead. Also a testing knob, for the same reports.
  static const artworkFullResolution = 'appearance.artworkFullResolution';

  static const updateChannel = 'updates.channel';

  /// Whether the app looks for a newer version by itself. On unless switched off.
  static const checkForUpdates = 'updates.checkOnStartup';
  static const lastUpdateCheck = 'updates.lastCheck';
  static const skippedVersion = 'updates.skippedVersion';

  /// The version last offered as the app started, and when: `0.5.7 2026-...`.
  static const offeredVersion = 'updates.offeredVersion';

  /// Whose reports "Follow your feedback" lists.
  static const githubUser = 'feedback.githubUser';

  /// A bug report, or a request, that was begun and not finished: its title and
  /// its text.
  /// Songs that look alike and are not the same, as pairs of ids.
  static const notDuplicates = 'library.notDuplicates';

  static const bugDraft = 'feedback.draft.bug';
  static const featureDraft = 'feedback.draft.feature';

  /// Keep songs whose files have gone out of the lists, rather than showing
  /// something that cannot be played. Off, because a missing file is usually
  /// an unplugged drive and hiding it silently would be its own confusion.
  static const hideMissing = 'library.hideMissing';

  /// The ids of empty albums somebody chose to leave be, as a JSON list. Only
  /// meaningful while they stay empty -- see `EmptyAlbumsRepository.ignore`.
  static const ignoredEmptyAlbums = 'library.ignoredEmptyAlbums';

  /// The ids of missing songs somebody chose to leave be, as a JSON list. Only
  /// meaningful while they stay missing -- see `MissingFilesRepository.ignoreAll`.
  static const ignoredMissingTracks = 'library.ignoredMissingTracks';

  /// Minimum [LogLevel] a line must meet to be written. Stored as the
  /// enum's name (e.g. "debug"); an unset or unrecognised value falls back to
  /// the same default `AppLog.initialize` already uses.
  static const logLevel = 'diagnostics.logLevel';

  static const changelogCache = 'changelog.cache';
  static const lastSeenVersion = 'changelog.lastSeenVersion';

  /// `queue_items.id` of the track that was playing when the app last closed,
  /// so pressing play after a restart resumes there instead of at the top of
  /// the restored queue.
  static const lastQueueItemId = 'player.lastQueueItemId';

  /// This installation's random, stable id, so a shared folder can hold one
  /// bundle per computer without them writing over each other.
  static const machineId = 'transfer.machineId';

  /// What to call this computer in the UI. Defaults to the hostname.
  static const machineName = 'transfer.machineName';

  /// Folder the library is shared through, if any. Ordinarily somewhere a
  /// cloud client already syncs.
  static const syncFolder = 'transfer.syncFolder';
  static const syncIncludeArtwork = 'transfer.includeArtwork';
  static const syncIncludeHome = 'transfer.includeHome';
  static const syncIncludeAudio = 'transfer.includeAudio';
  static const lastSyncAt = 'transfer.lastSyncAt';

  /// The certificate this installation proves itself with to nearby devices, the
  /// devices it was paired with, and the folder their songs go to.
  static const nearbyCertificate = 'nearby.certificate';
  static const nearbyDevices = 'nearby.devices';
  static const nearbyFolder = 'nearby.folder';

  /// Whether received songs get a subfolder for each device they come from.
  static const nearbySubfolder = 'nearby.subfolder';

  /// When a particular machine's bundle was last read, so an unchanged one
  /// can be skipped. Keyed per machine.
  static String lastImportOf(String machineId) =>
      'transfer.lastImport.$machineId';
}
