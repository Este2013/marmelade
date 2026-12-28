import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Resolves where marmelade keeps its data on disk.
///
/// This is the only place in the app that touches `path_provider`. Keeping it
/// here rather than inside the data layer means the database, the indexer and
/// the artwork store are all plain Dart: they can be driven from command-line
/// tools and tested without a Flutter binding.
abstract final class StoragePaths {
  /// Root of the app's private data.
  ///
  /// `MARMELADE_DATA` puts it somewhere else, so a build can be tried without
  /// going near the library of the person trying it.
  static Future<Directory> appSupport() async {
    final elsewhere = Platform.environment['MARMELADE_DATA'];
    return elsewhere == null || elsewhere.isEmpty
        ? getApplicationSupportDirectory()
        : Directory(elsewhere);
  }

  /// The library database.
  static Future<String> databaseFile() async =>
      p.join((await appSupport()).path, 'marmelade.db');

  /// The content-addressed artwork store.
  static Future<Directory> artworkDirectory() async =>
      Directory(p.join((await appSupport()).path, 'artwork'));

  /// Where lyrics files created by the app are kept.
  ///
  /// Lyrics linked from elsewhere on disk stay where they are; only documents
  /// the app itself creates live here.
  static Future<Directory> lyricsDirectory() async =>
      Directory(p.join((await appSupport()).path, 'lyrics'));

  /// Where an update is downloaded and made ready. Emptied afterwards.
  ///
  /// The Android side shares files out of this folder with the system
  /// installer, by name: see `res/xml/update_paths.xml`.
  static Future<Directory> updatesDirectory() async =>
      Directory(p.join((await appSupport()).path, 'updates'));

  /// Copies of the library, taken before an update changes the app.
  static Future<Directory> backupsDirectory() async =>
      Directory(p.join((await appSupport()).path, 'backups'));

  /// Where the control API writes how to reach it, one file per instance.
  static Future<Directory> controlDirectory() async =>
      Directory(p.join((await appSupport()).path, 'control'));

  /// Where crash and diagnostic logs are written.
  static Future<Directory> logsDirectory() async =>
      Directory(p.join((await appSupport()).path, 'logs'));
}
