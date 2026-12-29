import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/library_indexer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/metadata/tag_reader.dart';
import 'package:marmelade/data/metadata/track_metadata.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:path/path.dart' as p;

/// A tag reader that answers from a table, so a refresh can be run over plain
/// files with no audio in them -- and counts the files it was asked to read.
class _Tagged extends TagReader {
  _Tagged() : super();

  final tags = <String, TrackFileMetadata>{};

  /// File names read for their tags, once per read. The artwork pass reads a
  /// few files again for their pictures, and is not what is being counted.
  final reads = <String>[];

  @override
  TrackFileMetadata read(File file, {bool includePictures = false}) {
    final name = p.basename(file.path);
    if (!includePictures) reads.add(name);
    return tags[name]!;
  }
}

/// What a refresh must not undo.
///
/// Reported from a real library: albums renamed by hand -- the Genshin Impact
/// soundtracks, renamed to drop "(Original Game Soundtrack)" -- came back from
/// a refresh empty, with a new album holding the songs under the old title,
/// while other renamed albums were fine. Two things had to go wrong together.
/// A refresh read again every file whose timestamp has a fraction of a second,
/// because the library keeps a time to the second and compared it to the
/// microsecond; and reading a file again looked for its album by the title in
/// the file, which a renamed album no longer has.
void main() {
  late MarmeladeDatabase db;
  late Directory music;
  late Directory artRoot;
  late _Tagged reader;
  late LibraryIndexer indexer;
  late EditRepository edit;
  late int folderId;

  /// A time with a fraction of a second, which is what most files have: written
  /// by something that was not an archive, so stamped when it happened.
  final fractional = DateTime.utc(2026, 3, 4, 5, 6, 7, 123, 456);

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    music = Directory.systemTemp.createTempSync('marmelade_rescan_');
    artRoot = Directory.systemTemp.createTempSync('marmelade_rescan_art_');
    reader = _Tagged();
    indexer = LibraryIndexer(
      db: db,
      artStore: ArtStore(artRoot),
      tagReader: reader,
      // It counts, which only works where the test can see it.
      background: false,
    );
    edit = EditRepository(
      db: db,
      searchIndexer: SearchIndexer(db),
      artStore: ArtStore(artRoot),
    );
    folderId = await indexer.addFolder(music.path);
  });

  tearDown(() async {
    await db.close();
    if (music.existsSync()) music.deleteSync(recursive: true);
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  /// Writes a file with a modified time of [modified], and says what its tags
  /// say. The bytes differ per file, so none is taken for a copy of another.
  File song(
    String relativePath, {
    required String title,
    required String album,
    int trackNo = 1,
    DateTime? modified,
    String? albumArtist = 'HOYO-MiX',
    List<RawCredit> credits = const [
      RawCredit(
        value: 'HOYO-MiX',
        role: CreditRole.mainArtist,
        isPreSplit: true,
      ),
    ],
  }) {
    final file = File(p.join(music.path, relativePath));
    file.parent.createSync(recursive: true);
    final seed = relativePath.hashCode;
    file.writeAsBytesSync([for (var i = 0; i < 4096; i++) (seed + i * 31) & 0xFF]);
    file.setLastModifiedSync(modified ?? fractional);

    reader.tags[p.basename(relativePath)] = TrackFileMetadata(
      title: title,
      albumTitle: album,
      albumArtistRaw: albumArtist,
      credits: credits,
      trackNo: trackNo,
      codec: 'mp3',
    );
    return file;
  }

  Future<IndexOutcome> refresh() => indexer.indexFolder(folderId);

  Future<List<String>> albumTitles() async {
    final rows = await db.select(db.albums).get();
    return rows.map((a) => a.title).toList()..sort();
  }

  Future<List<String>> emptyAlbums() async {
    final rows = await db.customSelect(
      'SELECT title FROM albums al '
      'WHERE NOT EXISTS (SELECT 1 FROM tracks t WHERE t.album_id = al.id)',
      readsFrom: {db.albums, db.tracks},
    ).get();
    return rows.map((r) => r.read<String>('title')).toList();
  }

  const tagged = 'Genshin Impact - Emberfire (Original Game Soundtrack)';
  const renamed = 'Genshin Impact - Emberfire';
  const sibling = 'Genshin Impact - La vaguelette (Original Game Soundtrack)';

  /// The two albums of the report, on disk as they are in the library.
  List<File> placeAlbums({DateTime? modified}) => [
        song('Emberfire/01 - Emberfire.mp3',
            title: 'Emberfire', album: tagged, modified: modified),
        song('Emberfire/02 - Emberfire (Instrumental).mp3',
            title: 'Emberfire (Instrumental)',
            album: tagged,
            trackNo: 2,
            modified: modified),
        song('La vaguelette/01 - La vaguelette.mp3',
            title: 'La vaguelette', album: sibling, modified: modified),
      ];

  test('the files the tests write really do have a fraction of a second', () {
    final file = placeAlbums().first;

    // Or the tests below prove nothing: on a file system that rounds a time to
    // the second they would pass for the wrong reason.
    final micros = file.lastModifiedSync().toUtc().microsecondsSinceEpoch;
    expect(micros % Duration.microsecondsPerSecond, isNot(0));
  });

  group('a file whose timestamp has a fraction of a second', () {
    test('is not read again by the next refresh', () async {
      placeAlbums();
      final first = await refresh();
      expect(first.filesAdded, 3);
      final readsAfterFirst = reader.reads.length;

      final second = await refresh();

      expect(second.filesUpdated, 0);
      expect(second.changeCount, 0);
      expect(reader.reads.length, readsAfterFirst,
          reason: 'a file that has not changed is not read');
    });

    test('is still read again when it has changed', () async {
      final files = placeAlbums();
      await refresh();
      final readsAfterFirst = reader.reads.length;

      files.first.setLastModifiedSync(fractional.add(const Duration(minutes: 1)));
      final second = await refresh();

      expect(second.filesUpdated, 1);
      expect(reader.reads.length, readsAfterFirst + 1);
    });

    test('is not read again for a change of less than a second', () async {
      // The other direction: a time that moved by a tenth of a second is still
      // the same second, which is as fine as the library keeps it.
      final files = placeAlbums();
      await refresh();

      files.first.setLastModifiedSync(fractional.add(const Duration(milliseconds: 100)));
      final second = await refresh();

      expect(second.filesUpdated, 0);
    });
  });

  group('an album renamed by hand', () {
    test('is still that album after a refresh', () async {
      // The report, as it happened: the files are as they were, and so is every
      // timestamp -- and the albums were renamed in between.
      placeAlbums();
      await refresh();
      final album = await (db.select(db.albums)
            ..where((a) => a.title.equals(tagged)))
          .getSingle();
      await edit.saveAlbum(album.id, title: renamed);

      final second = await refresh();

      expect(second.albumsCreated, 0, reason: 'nothing is new');
      expect(await albumTitles(), [renamed, sibling]);
      expect(await emptyAlbums(), isEmpty);
    });

    test('is still that album when its files are read again', () async {
      // Whatever it is that makes a file be read again -- a retag, a drive that
      // came back, a file replaced -- the rename has to hold.
      final files = placeAlbums();
      await refresh();
      final album = await (db.select(db.albums)
            ..where((a) => a.title.equals(tagged)))
          .getSingle();
      await edit.saveAlbum(album.id, title: renamed);

      for (final file in files) {
        file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      }
      final second = await refresh();

      expect(second.filesUpdated, 3);
      expect(second.albumsCreated, 0, reason: 'no album is made for the old title');
      expect(await albumTitles(), [renamed, sibling]);
      expect(await emptyAlbums(), isEmpty);

      final tracks = await db.select(db.tracks).get();
      final emberfire = tracks.where((t) => t.title.startsWith('Emberfire'));
      expect(emberfire, hasLength(2));
      expect(emberfire.every((t) => t.albumId == album.id), isTrue);
    });

    test('keeps holding, refresh after refresh', () async {
      final files = placeAlbums();
      await refresh();
      final album = await (db.select(db.albums)
            ..where((a) => a.title.equals(tagged)))
          .getSingle();
      await edit.saveAlbum(album.id, title: renamed);

      for (var round = 1; round <= 3; round++) {
        for (final file in files) {
          file.setLastModifiedSync(fractional.add(Duration(minutes: round)));
        }
        final outcome = await refresh();
        expect(outcome.albumsCreated, 0, reason: 'round $round');
      }
      expect(await albumTitles(), [renamed, sibling]);
      expect(await emptyAlbums(), isEmpty);
    });

    test('takes a song added later that still carries the old title', () async {
      placeAlbums();
      await refresh();
      final album = await (db.select(db.albums)
            ..where((a) => a.title.equals(tagged)))
          .getSingle();
      await edit.saveAlbum(album.id, title: renamed);

      song('Emberfire/03 - Emberfire (Reprise).mp3',
          title: 'Emberfire (Reprise)', album: tagged, trackNo: 3);
      final second = await refresh();

      expect(second.filesAdded, 1);
      expect(second.albumsCreated, 0);
      final reprise = await (db.select(db.tracks)
            ..where((t) => t.title.equals('Emberfire (Reprise)')))
          .getSingle();
      expect(reprise.albumId, album.id);
    });

    test('leaves the albums that were not renamed as they were', () async {
      final files = placeAlbums();
      await refresh();
      final album = await (db.select(db.albums)
            ..where((a) => a.title.equals(tagged)))
          .getSingle();
      await edit.saveAlbum(album.id, title: renamed);
      final siblingBefore = await (db.select(db.albums)
            ..where((a) => a.title.equals(sibling)))
          .getSingle();

      for (final file in files) {
        file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      }
      await refresh();

      final siblingAfter = await (db.select(db.albums)
            ..where((a) => a.title.equals(sibling)))
          .getSingle();
      expect(siblingAfter.id, siblingBefore.id);
      final tracks = await (db.select(db.tracks)
            ..where((t) => t.albumId.equals(siblingAfter.id)))
          .get();
      expect(tracks.map((t) => t.title), ['La vaguelette']);
    });
  });

  /// The same thing for an artist. Reading a file again looks its artists up by
  /// the names in the file, and a renamed artist no longer has that name: a new
  /// artist was made, the credits moved to it, and the renamed one was left with
  /// nothing -- and an album found by its album artist was lost with them.
  group('an artist renamed by hand', () {
    Future<Artist> artistNamed(String name) =>
        (db.select(db.artists)..where((a) => a.name.equals(name))).getSingle();

    Future<List<String>> artistNames() async {
      final rows = await db.select(db.artists).get();
      return rows.map((a) => a.name).toList()..sort();
    }

    Future<List<int>> creditedArtists() async =>
        (await db.select(db.trackCredits).get()).map((c) => c.artistId).toList();

    test('is still that artist when a file that lists them separately is read '
        'again', () async {
      final file = song(
        'a/01.mp3',
        title: 'One',
        album: 'Album',
        albumArtist: null,
        credits: const [
          RawCredit(
            value: 'Old Artist',
            role: CreditRole.mainArtist,
            isPreSplit: true,
          ),
        ],
      );
      await refresh();
      final old = await artistNamed('Old Artist');
      await edit.saveArtist(old.id, name: 'New Artist');

      file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      final second = await refresh();

      expect(second.filesUpdated, 1);
      expect(second.artistsCreated, 0, reason: 'nobody is new');
      expect(await artistNames(), ['New Artist']);
      expect(await creditedArtists(), [old.id]);
    });

    test('is still that artist when the file names them in a field that is '
        'read as one string', () async {
      final file = song(
        'a/01.mp3',
        title: 'One',
        album: 'Album',
        albumArtist: null,
        credits: const [
          RawCredit(value: 'Old Artist', role: CreditRole.mainArtist),
        ],
      );
      await refresh();
      final old = await artistNamed('Old Artist');
      await edit.saveArtist(old.id, name: 'New Artist');

      file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      final second = await refresh();

      expect(second.artistsCreated, 0);
      expect(await artistNames(), ['New Artist']);
      expect(await creditedArtists(), [old.id]);
    });

    test('is still the album artist, so their albums are not made again',
        () async {
      // An album is found by its title and its album artist. Lose the artist
      // and the album goes with them, which is how one rename made two albums.
      final files = placeAlbums();
      await refresh();
      final hoyo = await artistNamed('HOYO-MiX');
      // A different name, not a different way of writing the same one: the
      // resolver bridges spellings that differ only in punctuation or spacing
      // on its own, which would hide whether the old name was kept at all.
      await edit.saveArtist(hoyo.id, name: 'Hoyoverse Music');

      for (final file in files) {
        file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      }
      final second = await refresh();

      expect(second.filesUpdated, 3);
      expect(second.artistsCreated, 0);
      expect(second.albumsCreated, 0);
      expect(await artistNames(), ['Hoyoverse Music']);
      expect(await albumTitles(), [tagged, sibling]);
      expect(await emptyAlbums(), isEmpty);
    });

    test('and a name that was one artist is not split when it turns up again',
        () async {
      // "Camellia x Nanahira" reached the library as one artist, the way a file
      // that listed it as a single value says it is. Renamed, it is still the
      // one artist for that exact string -- the splitter is not to read it again.
      final file = song(
        'a/01.mp3',
        title: 'One',
        album: 'Album',
        albumArtist: null,
        credits: const [
          RawCredit(
            value: 'Camellia x Nanahira',
            role: CreditRole.mainArtist,
            isPreSplit: true,
          ),
        ],
      );
      await refresh();
      final joint = await artistNamed('Camellia x Nanahira');
      await edit.saveArtist(joint.id, name: 'Camellia and Nanahira');

      // The same string, now arriving as an ordinary credit: the kind the
      // splitter reads.
      reader.tags['01.mp3'] = TrackFileMetadata(
        title: 'One',
        albumTitle: 'Album',
        credits: const [
          RawCredit(value: 'Camellia x Nanahira', role: CreditRole.mainArtist),
        ],
      );
      file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      await refresh();

      expect(await artistNames(), ['Camellia and Nanahira']);
      expect(await creditedArtists(), [joint.id]);
    });

    test('that an older version made again is put back together by a merge, '
        'and stays together', () async {
      // The damage as it was done before names were kept: the artist was
      // renamed, nothing remembered what they had been, and the next time the
      // file was read there was an artist under the old name again.
      final file = song(
        'a/01.mp3',
        title: 'One',
        album: 'Album',
        albumArtist: null,
        credits: const [
          RawCredit(
            value: 'Old Artist',
            role: CreditRole.mainArtist,
            isPreSplit: true,
          ),
        ],
      );
      await refresh();
      final renamed = await artistNamed('Old Artist');
      await edit.saveArtist(renamed.id, name: 'New Artist');
      await db.delete(db.artistAliases).go();
      file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      await refresh();
      expect(await artistNames(), ['New Artist', 'Old Artist']);
      expect(await creditedArtists(), [isNot(renamed.id)]);

      // Merging the one that was made again into the one that was renamed puts
      // the credit back...
      final again = await artistNamed('Old Artist');
      await edit.mergeArtists(renamed.id, [again.id]);
      expect(await artistNames(), ['New Artist']);
      expect(await creditedArtists(), [renamed.id]);

      // ...and, because the name that made the duplicate is kept, it stays put.
      file.setLastModifiedSync(fractional.add(const Duration(minutes: 10)));
      final later = await refresh();
      expect(later.artistsCreated, 0);
      expect(await artistNames(), ['New Artist']);
      expect(await creditedArtists(), [renamed.id]);
    });

    test('whose albums an older version made again are put back by merging the '
        'artist and combining the albums', () async {
      // The longer way round, the one a renamed album artist took: a new artist,
      // and with them a new album for every album they have.
      final files = placeAlbums();
      await refresh();
      final hoyo = await artistNamed('HOYO-MiX');
      await edit.saveArtist(hoyo.id, name: 'Hoyoverse Music');
      await db.delete(db.artistAliases).go();
      for (final file in files) {
        file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      }
      final damaged = await refresh();
      expect(damaged.artistsCreated, 1);
      expect(damaged.albumsCreated, 2);
      expect(await emptyAlbums(), unorderedEquals([tagged, sibling]));

      // The artist first, which takes the new albums over to the renamed one...
      final again = await artistNamed('HOYO-MiX');
      await edit.mergeArtists(hoyo.id, [again.id]);
      expect(await artistNames(), ['Hoyoverse Music']);

      // ...then each emptied album into the one that took its songs.
      final albums = await db.select(db.albums).get();
      for (final title in [tagged, sibling]) {
        final both = albums.where((a) => a.title == title).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
        expect(both, hasLength(2));
        // The first is the one that was there; the second took the songs.
        await edit.mergeAlbums(fromId: both.first.id, intoId: both.last.id);
      }
      expect(await albumTitles(), [tagged, sibling]);
      expect(await emptyAlbums(), isEmpty);

      // And a refresh after that makes nothing again.
      for (final file in files) {
        file.setLastModifiedSync(fractional.add(const Duration(minutes: 10)));
      }
      final later = await refresh();
      expect(later.artistsCreated, 0);
      expect(later.albumsCreated, 0);
      expect(await artistNames(), ['Hoyoverse Music']);
      expect(await albumTitles(), [tagged, sibling]);
      expect(await emptyAlbums(), isEmpty);
    });

    test('that was renamed and then merged into another is still found by the '
        'name in its files', () async {
      // Two steps, either of which was safe alone. The rename keeps the old name
      // with the artist; the merge used to keep only the artist's *current* name
      // and let the rest go with them, so the old one was forgotten at the end.
      // Named differently: the fake reader looks a file up by its name.
      final file = song(
        'a/old.mp3',
        title: 'One',
        album: 'Album',
        albumArtist: null,
        credits: const [
          RawCredit(
            value: 'Old Artist',
            role: CreditRole.mainArtist,
            isPreSplit: true,
          ),
        ],
      );
      song(
        'b/keeper.mp3',
        title: 'Two',
        album: 'Other',
        albumArtist: null,
        credits: const [
          RawCredit(
            value: 'Keeper',
            role: CreditRole.mainArtist,
            isPreSplit: true,
          ),
        ],
      );
      await refresh();
      final old = await artistNamed('Old Artist');
      final keeper = await artistNamed('Keeper');
      await edit.saveArtist(old.id, name: 'New Artist');
      await edit.mergeArtists(keeper.id, [old.id]);
      expect(await artistNames(), ['Keeper']);

      file.setLastModifiedSync(fractional.add(const Duration(minutes: 5)));
      final later = await refresh();

      expect(later.filesUpdated, 1);
      expect(later.artistsCreated, 0, reason: 'the old name still finds Keeper');
      expect(await artistNames(), ['Keeper']);
      expect(await creditedArtists(), [keeper.id, keeper.id]);
    });

    test('is not made again by a file that is not read again', () async {
      // The ordinary case, and the one that matters most: nothing about the
      // files changed, so nothing about the artists may either.
      song(
        'a/01.mp3',
        title: 'One',
        album: 'Album',
        albumArtist: null,
        credits: const [
          RawCredit(
            value: 'Old Artist',
            role: CreditRole.mainArtist,
            isPreSplit: true,
          ),
        ],
      );
      await refresh();
      final old = await artistNamed('Old Artist');
      await edit.saveArtist(old.id, name: 'New Artist');

      final second = await refresh();

      expect(second.changeCount, 0);
      expect(await artistNames(), ['New Artist']);
    });
  });
}
