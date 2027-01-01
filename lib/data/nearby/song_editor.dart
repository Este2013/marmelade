import 'dart:io';

import 'package:drift/drift.dart' show ResultSetImplementation, UpdateKind, Variable;
import 'package:path/path.dart' as p;

import '../../core/logging/app_log.dart';
import '../../domain/text/normalize.dart';
import '../db/database.dart' show SearchEntity;
import '../db/enums.dart';
import '../repositories/edit_repository.dart';
import 'song_file.dart';
import 'song_remover.dart' show FileDeleter, countFiles;

/// What somebody corrected about a song, to be told to the device it is on.
///
/// Artists and albums go by name, since the two devices number them differently.
/// Only what is in here changes, and null empties it.
class SongChanges {
  const SongChanges(this._values);

  final Map<String, Object?> _values;

  static const title = 'title';
  static const artists = 'artists';
  static const album = 'album';

  /// Whose album it is, for one that is there already.
  static const albumBy = 'albumBy';
  static const trackNo = 'trackNo';
  static const discNo = 'discNo';
  static const year = 'year';

  bool get isEmpty => _values.isEmpty;
  bool has(String field) => _values.containsKey(field);
  T? read<T>(String field) => _values[field] as T?;
  List<String> get artistNames => _values[artists]! as List<String>;

  Map<String, Object?> toJson() => _values;

  /// Throws a [FormatException] for anything that is not one.
  factory SongChanges.fromJson(Map<String, Object?> json) {
    String? text(Object? value) {
      if (value == null) return null;
      if (value is! String || value.trim().isEmpty || value.length > 1000) throw const FormatException('not a name');
      return value.trim();
    }

    int? number(Object? value) {
      if (value == null) return null;
      if (value is! int || value < 0 || value > 99999) throw const FormatException('not a number');
      return value;
    }

    return SongChanges({
      if (json.containsKey(title)) title: text(json[title]) ?? (throw const FormatException('no title')),
      if (json[artists] case final List<Object?> names when names.length <= 100)
        artists: [for (final name in names) text(name) ?? (throw const FormatException('no name'))],
      if (json.containsKey(album)) album: text(json[album]),
      if (json.containsKey(albumBy)) albumBy: text(json[albumBy]),
      for (final field in const [trackNo, discNo, year])
        if (json.containsKey(field)) field: number(json[field]),
    });
  }
}

/// Corrects or deletes a song of this device, for whoever looks at both
/// libraries, here or on the other one.
class SongEditor {
  const SongEditor({required this.edit, required this.delete});

  final EditRepository edit;
  final FileDeleter delete;

  /// Whether the song was there to be changed.
  Future<bool> change(int trackId, SongChanges changes) async {
    final song = await edit.watchTrack(trackId).first;
    if (song == null) return false;
    await edit.db.transaction(() async {
      T? now<T>(String field, T? was) => changes.has(field) ? changes.read<T>(field) : was;
      await edit.saveTrack(
        trackId,
        title: now(SongChanges.title, song.title)!,
        sortTitle: song.sortTitle,
        trackNo: now(SongChanges.trackNo, song.trackNo),
        discNo: now(SongChanges.discNo, song.discNo),
        releaseYear: now(SongChanges.year, song.releaseYear),
      );

      var main = [for (final c in song.credits) if (c.role == CreditRole.mainArtist) c];
      if (changes.has(SongChanges.artists)) {
        final known = {for (final c in song.credits) normalizeKey(c.name): c.artistId};
        main = [
          for (final name in changes.artistNames)
            CreditEdit(
              artistId: known[normalizeKey(name)] ??= await _artist(name),
              name: name,
              role: CreditRole.mainArtist,
              creditedAs: main.where((c) => normalizeKey(c.name) == normalizeKey(name)).firstOrNull?.creditedAs,
            ),
        ];
        await edit.setTrackCredits(trackId, [
          for (final c in [...main, ...song.credits.where((c) => c.role != CreditRole.mainArtist)])
            (artistId: c.artistId, role: c.role, creditedAs: c.creditedAs),
        ]);
      }

      if (changes.has(SongChanges.album)) {
        final title = changes.read<String>(SongChanges.album);
        final album = title == null ? null : await _album(title, changes.read<String>(SongChanges.albumBy), main.firstOrNull);
        if (album != song.albumId) {
          await edit.setTrackAlbum(trackId, album);
          if (song.albumId case final old?) await edit.deleteEmptyAlbums([old]);
        }
      }
    });
    return true;
  }

  Future<int> _artist(String name) async {
    final key = normalizeKey(name);
    final found = await edit.findArtists(name);
    return found.where((a) => normalizeKey(a.name) == key).firstOrNull?.id ?? await edit.createArtist(name);
  }

  /// The album of that name by [by], or else by the song's own artist. A new one
  /// when there is none.
  Future<int> _album(String title, String? by, CreditEdit? artist) async {
    final key = normalizeKey(title);
    final whose = normalizeKey(by ?? artist?.name ?? '');
    final found = await edit.findAlbums(title);
    return found.where((a) => normalizeKey(a.title) == key && normalizeKey(a.artistName ?? '') == whose).firstOrNull?.id ??
        await edit.createAlbum(
          title,
          albumArtistId: by != null && whose != normalizeKey(artist?.name ?? '') ? await _artist(by) : artist?.artistId,
        );
  }

  /// Deletes the files of a song and everything this library knows about it, for
  /// good. [file] is the one the person saw: a song that has become another one
  /// since is left alone. Whether it is gone.
  Future<bool> deleteForGood(int trackId, SongFile file) async {
    final db = edit.db;
    final rows = await db.customSelect(
      'SELECT mf.*, lf.path AS folder_path FROM media_files mf '
      'JOIN library_folders lf ON lf.id = mf.folder_id WHERE mf.track_id = ?1',
      variables: [Variable(trackId)],
    ).get();
    final isIt = rows.any((row) => file.quickKey == null
        ? row.read<String>('relative_path') == file.relativePath && row.read<int>('size_bytes') == file.sizeBytes
        : row.readNullable<String>('quick_key') == file.quickKey);
    if (!isIt) return false;

    final paths = [
      for (final row in rows)
        if (p.joinAll([row.read<String>('folder_path'), ...row.read<String>('relative_path').split(RegExp(r'[/\\]'))])
            case final path when await File(path).exists())
          path,
    ];
    try {
      await delete(paths);
    } catch (error, stack) {
      AppLog.instance.warn('a song could not be deleted', tag: 'nearby', error: error, stack: stack);
    }
    for (final path in paths) {
      if (await File(path).exists()) return false;
    }

    final album = (await db.customSelect('SELECT album_id FROM tracks WHERE id = ?1', variables: [Variable(trackId)]).getSingle())
        .readNullable<int>('album_id');
    await db.transaction(() async {
      for (final (sql, table) in <(String, ResultSetImplementation<dynamic, dynamic>)>[
        ('DELETE FROM media_files WHERE track_id = ?1', db.mediaFiles),
        ("DELETE FROM home_items WHERE kind = 'track' AND ref_id = ?1", db.homeItems),
        ('DELETE FROM tracks WHERE id = ?1', db.tracks),
      ]) {
        await db.customUpdate(sql, variables: [Variable(trackId)], updates: {table}, updateKind: UpdateKind.delete);
      }
    });
    await edit.searchIndexer.removeEntity(SearchEntity.track, trackId);
    if (album != null) await edit.deleteEmptyAlbums([album]);
    for (final folder in {for (final row in rows) row.read<int>('folder_id')}) {
      await countFiles(db, folder);
    }
    AppLog.instance.warn('deleted a song for good', tag: 'nearby', fields: {'track': trackId, 'files': paths.length});
    return true;
  }
}
