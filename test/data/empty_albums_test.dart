import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/empty_albums_repository.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/domain/text/normalize.dart';
import 'package:marmelade/services/art/art_store.dart';

/// Albums with nothing in them: finding them, putting them aside, and the two
/// ways of getting rid of one -- deleting it, or folding it into the album it
/// turned into.
///
/// What matters most is what is *not* touched. An album with songs on it must
/// never be deleted, whatever is asked, and folding one into another must not
/// overwrite a single thing the target already had.
void main() {
  late MarmeladeDatabase db;
  late EmptyAlbumsRepository empty;
  late EditRepository edit;
  late Directory artRoot;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    empty = EmptyAlbumsRepository(db);
    artRoot = Directory.systemTemp.createTempSync('marmelade_empty_albums_');
    edit = EditRepository(
      db: db,
      searchIndexer: SearchIndexer(db),
      artStore: ArtStore(artRoot),
    );
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  Future<int> artist(String name) => db.into(db.artists).insert(
        ArtistsCompanion.insert(name: name, nameKey: normalizeKey(name)),
      );

  Future<int> album(
    String title, {
    int? artistId,
    int? year,
    int? month,
    int? day,
    int? imageId,
    String? description,
    String? label,
    bool favourite = false,
    bool various = false,
  }) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: normalizeKey(title),
            albumArtistId: Value(artistId),
            releaseYear: Value(year),
            releaseMonth: Value(month),
            releaseDay: Value(day),
            imageId: Value(imageId),
            description: Value(description),
            label: Value(label),
            isFavorite: Value(favourite),
            isVariousArtists: Value(various),
          ));

  Future<int> song(String title, {int? albumId}) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: normalizeKey(title),
            albumId: Value(albumId),
          ));

  Future<void> alias(int albumId, String text) =>
      db.into(db.albumAliases).insert(AlbumAliasesCompanion.insert(
            albumId: albumId,
            alias: text,
            aliasKey: normalizeKey(text),
          ));

  Future<int> tag(String name) => db
      .into(db.tags)
      .insert(TagsCompanion.insert(name: name, nameKey: normalizeKey(name)));

  Future<void> tagAlbum(int albumId, int tagId) => db
      .into(db.albumTags)
      .insert(AlbumTagsCompanion.insert(albumId: albumId, tagId: tagId));

  Future<int> image(String path) => db.into(db.images).insert(
        ImagesCompanion.insert(
          sha256: path,
          storedPath: path,
          mimeType: 'image/jpeg',
          byteSize: 10,
          kind: ImageKind.userProvided,
        ),
      );

  Future<void> credit(int albumId, int artistId) =>
      db.into(db.albumCredits).insert(
            AlbumCreditsCompanion.insert(albumId: albumId, artistId: artistId),
          );

  Future<int> homeTile(int albumId, {int? sectionId}) async {
    final home = HomeRepository(db);
    final section = sectionId ?? await home.addSection(title: 'Mine');
    await home.addItem(
      sectionId: section,
      kind: HomeItemKind.album,
      refId: albumId,
    );
    return section;
  }

  Future<List<String>> titles() async =>
      [for (final one in (await empty.load()).albums) one.title];

  group('finding them', () {
    test('an album with songs in it is not empty', () async {
      final id = await album('Antenna');
      await song('Viyella', albumId: id);

      expect(await titles(), isEmpty);
    });

    test('an album with none is', () async {
      await album('Antenna');

      expect(await titles(), ['Antenna']);
    });

    test('an album whose songs have all lost their files is not', () async {
      // That is a different problem with a different answer -- the drive may
      // come back -- and it is counted with the missing files, not here.
      final id = await album('Antenna');
      await song('Viyella', albumId: id);
      final folder = await db
          .into(db.libraryFolders)
          .insert(LibraryFoldersCompanion.insert(path: r'C:\Music'));
      final trackId = (await db.select(db.tracks).getSingle()).id;
      await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
            folderId: folder,
            relativePath: 'a.flac',
            fileName: 'a.flac',
            extension: 'flac',
            sizeBytes: 1,
            modifiedAt: DateTime.utc(2026),
            trackId: Value(trackId),
            status: const Value(FileStatus.missing),
          ));

      expect(await titles(), isEmpty);
    });

    test('an album that has just lost its last song is', () async {
      final id = await album('Antenna');
      final trackId = await song('Viyella', albumId: id);
      expect(await titles(), isEmpty);

      await (db.delete(db.tracks)..where((t) => t.id.equals(trackId))).go();

      expect(await titles(), ['Antenna']);
    });

    test('are listed by title, whatever the case', () async {
      await album('beta');
      await album('Alpha');
      await album('Gamma');

      expect(await titles(), ['Alpha', 'beta', 'Gamma']);
    });

    test('names the album artist, or says it is a compilation', () async {
      final by = await artist('PinocchioP');
      await album('Antenna', artistId: by, year: 2013);
      await album('Mixed', various: true);

      final found = (await empty.load()).albums;

      expect(found.firstWhere((a) => a.title == 'Antenna').artistName,
          'PinocchioP');
      expect(found.firstWhere((a) => a.title == 'Antenna').releaseYear, 2013);
      expect(found.firstWhere((a) => a.title == 'Mixed').isVariousArtists,
          isTrue);
    });
  });

  group('what an empty album carries', () {
    test('nothing, for one that was only ever a record of its files', () async {
      final by = await artist('PinocchioP');
      await album('Antenna', artistId: by, year: 2013);

      final one = (await empty.load()).albums.single;

      expect(one.carriesData, isFalse,
          reason: 'its title, artist and year came from files it no longer has');
    });

    test('other titles, tags and a picture', () async {
      final id = await album('Antenna', imageId: await image('a.jpg'));
      await alias(id, 'アンテナ');
      await alias(id, 'Antenna (2013)');
      await tagAlbum(id, await tag('vocaloid'));

      final one = (await empty.load()).albums.single;

      expect(one.aliases, 2);
      expect(one.tags, 1);
      expect(one.imagePath, 'a.jpg');
      expect(one.carriesData, isTrue);
    });

    test('a description, a heart, and a tile on the home page', () async {
      final id = await album('Antenna', description: 'First album.');
      final loved = await album('Loved', favourite: true);
      await homeTile(id);

      final found = (await empty.load()).albums;

      expect(found.firstWhere((a) => a.id == id).hasDescription, isTrue);
      expect(found.firstWhere((a) => a.id == id).homeTiles, 1);
      expect(found.firstWhere((a) => a.id == loved).isFavorite, isTrue);
      expect(found.every((a) => a.carriesData), isTrue);
    });

    test('a description of only spaces is not one', () async {
      await album('Antenna', description: '   ');

      expect((await empty.load()).albums.single.carriesData, isFalse);
    });
  });

  group('putting one aside', () {
    test('takes it off the list, and counts it', () async {
      final keep = await album('Keep');
      await album('Other');

      await empty.ignore(keep);
      final loaded = await empty.load();

      expect([for (final a in loaded.albums) a.title], ['Other']);
      expect(loaded.ignored, 1);
    });

    test('is remembered', () async {
      final id = await album('Keep');
      await empty.ignore(id);

      expect((await EmptyAlbumsRepository(db).load()).ignored, 1,
          reason: 'by a repository that never saw it happen');
    });

    test('can be undone for one album, or for all of them', () async {
      final a = await album('A');
      final b = await album('B');
      await empty.ignore(a);
      await empty.ignore(b);

      await empty.stopIgnoring(a);
      expect([for (final x in (await empty.load()).albums) x.title], ['A']);

      await empty.stopIgnoringAll();
      expect((await empty.load()).albums, hasLength(2));
      expect((await empty.load()).ignored, 0);
    });

    test('ignoring many at once skips any that have songs, and undoing leaves '
        'the others', () async {
      final earlier = await album('Earlier');
      final a = await album('A');
      final filled = await album('Filled');
      await song('Viyella', albumId: filled);
      await empty.ignore(earlier);

      await empty.ignoreAll([a, filled]);
      expect((await empty.load()).ignored, 2, reason: 'earlier and A');

      await empty.stopIgnoringMany([a, filled]);
      final loaded = await empty.load();
      expect(loaded.ignored, 1);
      expect(loaded.albums.map((x) => x.title), ['A']);
    });

    test('ignoring the same one twice is the same as once', () async {
      final id = await album('Keep');
      await empty.ignore(id);
      await empty.ignore(id);

      expect((await empty.load()).ignored, 1);
    });

    test('stops applying once the album has songs', () async {
      // The answer was about being empty, so it does not outlive that.
      final id = await album('Keep');
      await empty.ignore(id);
      await song('Viyella', albumId: id);

      final loaded = await empty.load();
      expect(loaded.albums, isEmpty);
      expect(loaded.ignored, 0, reason: 'not empty, so nothing to have ignored');
    });

    test('is forgotten when something else is ignored after it has gone',
        () async {
      final gone = await album('Gone');
      final later = await album('Later');
      await empty.ignore(gone);
      await song('Viyella', albumId: gone);
      await empty.ignore(later);

      // Emptied again afterwards, it is worth hearing about a second time.
      await (db.delete(db.tracks)).go();

      expect([for (final a in (await empty.load()).albums) a.title], ['Gone']);
    });

    test('is pruned of what is no longer there, or no longer empty', () async {
      final deleted = await album('Deleted');
      final filled = await album('Filled');
      final still = await album('Still');
      await empty.ignore(deleted);
      await empty.ignore(filled);
      await empty.ignore(still);
      await (db.delete(db.albums)..where((t) => t.id.equals(deleted))).go();
      await song('Viyella', albumId: filled);
      Future<List<dynamic>> stored() => SettingsRepository(db)
          .get<List<dynamic>>(SettingKeys.ignoredEmptyAlbums, const []);
      expect(await stored(), hasLength(3), reason: 'reading changes nothing');

      await empty.pruneIgnored();

      expect(await stored(), [still]);
    });

    test('shows up in the live list straight away', () async {
      final id = await album('Keep');
      final seen = <int>[];
      final sub = empty.watch().listen((e) => seen.add(e.albums.length));

      await pumpEventQueue();
      await empty.ignore(id);
      await pumpEventQueue();
      await sub.cancel();

      expect(seen.first, 1);
      expect(seen.last, 0, reason: 'the list followed the change');
    });
  });

  group('suggesting where to fold one', () {
    test('puts the album that contains its title first', () async {
      final target = await album('The Shimmering Voyage Vol. 2');
      await song('One', albumId: target);
      final other = await album('A Completely Different Record');
      await song('Two', albumId: other);
      final left = await album('The Shimmering Voyage');

      final matches = await empty.suggestMerges(left);

      expect(matches.first.id, target);
      expect(matches.first.score, greaterThan(0.8));
    });

    test('offers only albums that have songs in them', () async {
      final left = await album('Antenna');
      await album('Antenna Deluxe');

      expect(await empty.suggestMerges(left), isEmpty,
          reason: 'folding one empty album into another leaves an empty album');
    });

    test('never offers the album itself', () async {
      final left = await album('Antenna');
      await song('Viyella', albumId: left);

      expect(await empty.suggestMerges(left), isEmpty);
    });

    test('compares other titles on either side', () async {
      final target = await album('アンテナ');
      await song('One', albumId: target);
      await alias(target, 'Antenna (Deluxe)');
      final left = await album('Antenna (Deluxe)');

      final matches = await empty.suggestMerges(left);

      expect(matches.single.id, target);
      expect(matches.single.score, 1);
    });

    test('lets a shared album artist break a tie', () async {
      final by = await artist('PinocchioP');
      final other = await artist('Somebody Else');
      final plain = await album('Antenna Remaster', artistId: other);
      final same = await album('Antenna Remaster', artistId: by);
      await song('One', albumId: plain);
      await song('Two', albumId: same);
      final left = await album('Antenna', artistId: by);

      final matches = await empty.suggestMerges(left);

      expect([for (final m in matches) m.id], [same, plain]);
    });

    test('does not offer something with nothing in common', () async {
      final far = await album('Zzzzzz');
      await song('One', albumId: far);
      final left = await album('Antenna');

      expect(await empty.suggestMerges(left), isEmpty,
          reason: 'a short list that says "none of these" beats six wrong ones');
    });

    test('stops at the limit, best first', () async {
      for (var i = 0; i < 8; i++) {
        final id = await album('Antenna $i');
        await song('One', albumId: id);
      }
      final left = await album('Antenna');

      final matches = await empty.suggestMerges(left, limit: 3);

      expect(matches, hasLength(3));
      expect(matches.map((m) => m.score).toList(),
          orderedEquals([...matches.map((m) => m.score)]..sort((a, b) => b.compareTo(a))));
    });

    test('says how many songs and who by, to tell two of them apart', () async {
      final by = await artist('PinocchioP');
      final target = await album('Antenna Deluxe', artistId: by, year: 2013);
      await song('One', albumId: target);
      await song('Two', albumId: target);
      final left = await album('Antenna');

      final one = (await empty.suggestMerges(left)).single;

      expect(one.trackCount, 2);
      expect(one.artistName, 'PinocchioP');
      expect(one.releaseYear, 2013);
    });

    test('an album that is not there has no suggestions', () async {
      expect(await empty.suggestMerges(9999), isEmpty);
    });
  });

  group('deleting', () {
    test('removes an empty album and says how many went', () async {
      final a = await album('A');
      final b = await album('B');

      expect(await edit.deleteEmptyAlbums([a, b]), 2);
      expect(await titles(), isEmpty);
      expect(await db.select(db.albums).get(), isEmpty);
    });

    test('never an album that has songs, whatever it is asked', () async {
      final full = await album('Full');
      final songId = await song('Viyella', albumId: full);
      final bare = await album('Bare');

      expect(await edit.deleteEmptyAlbums([full, bare]), 1);

      final kept = await (db.select(db.tracks)
            ..where((t) => t.id.equals(songId)))
          .getSingle();
      expect(kept.albumId, full, reason: 'the song still has its album');
      expect(await db.select(db.albums).get(), hasLength(1));
    });

    test('ignores an album that is not there', () async {
      expect(await edit.deleteEmptyAlbums([9999]), 0);
    });

    test('takes what it carried with it', () async {
      final id = await album('Carrier');
      await alias(id, 'Other title');
      await tagAlbum(id, await tag('vocaloid'));

      await edit.deleteEmptyAlbums([id]);

      expect(await db.select(db.albumAliases).get(), isEmpty);
      expect(await db.select(db.albumTags).get(), isEmpty);
    });

    test('and the home page tiles that pointed at it, but no others', () async {
      final gone = await album('Gone');
      final stays = await album('Stays');
      await song('Viyella', albumId: stays);
      final section = await homeTile(gone);
      await homeTile(stays, sectionId: section);

      await edit.deleteEmptyAlbums([gone]);

      final items = await db.select(db.homeItems).get();
      expect(items.map((i) => i.refId), [stays]);
    });

    test('takes it out of the search index', () async {
      final id = await album('Antenna Record');
      await SearchIndexer(db).rebuildAll();
      Future<int> indexed() async => (await db.customSelect(
                "SELECT COUNT(*) AS n FROM search_tokens "
                "WHERE entity_type = 'alb' AND entity_id = '$id'",
              ).getSingle())
              .read<int>('n');
      expect(await indexed(), 1, reason: 'the control: it was there');

      await edit.deleteEmptyAlbums([id]);

      expect(await indexed(), 0);
    });

    test('the same id twice is deleted once', () async {
      final id = await album('A');

      expect(await edit.deleteEmptyAlbums([id, id]), 1);
    });
  });

  group('folding one into another', () {
    Future<({int from, int into})> pair({
      int? fromImage,
      int? intoImage,
      String? fromDescription,
      String? intoDescription,
      int? fromYear,
      int? intoYear,
    }) async {
      final into = await album(
        'The Shimmering Voyage',
        imageId: intoImage,
        description: intoDescription,
        year: intoYear,
      );
      await song('One', albumId: into);
      final from = await album(
        'The Shimmering Voyage (Old)',
        imageId: fromImage,
        description: fromDescription,
        year: fromYear,
      );
      return (from: from, into: into);
    }

    test('the empty one is gone afterwards', () async {
      final p = await pair();

      expect(await edit.mergeAlbums(fromId: p.from, intoId: p.into), isTrue);

      final left = await db.select(db.albums).get();
      expect(left.map((a) => a.id), [p.into]);
    });

    test('its title survives as another title of the album it joined',
        () async {
      final p = await pair();

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      final aliases = await db.select(db.albumAliases).get();
      expect(aliases.map((a) => a.alias), ['The Shimmering Voyage (Old)']);
      expect(aliases.single.albumId, p.into);
    });

    test('and so do its other titles, without doubling any the target has',
        () async {
      final p = await pair();
      await alias(p.from, 'アンテナ');
      await alias(p.from, 'Shared');
      await alias(p.into, 'Shared');

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      final names = (await db.select(db.albumAliases).get())
          .where((a) => a.albumId == p.into)
          .map((a) => a.alias)
          .toList()
        ..sort();
      expect(names, ['Shared', 'The Shimmering Voyage (Old)', 'アンテナ']);
    });

    test('a title the same as the target\'s is not added as one', () async {
      final into = await album('Antenna');
      await song('One', albumId: into);
      final from = await album('ANTENNA!');

      await edit.mergeAlbums(fromId: from, intoId: into);

      expect(await db.select(db.albumAliases).get(), isEmpty,
          reason: 'it would match nothing the title does not');
    });

    test('tags and credits are added to, not replaced', () async {
      final p = await pair();
      final shared = await tag('shared');
      await tagAlbum(p.from, shared);
      await tagAlbum(p.from, await tag('only on the empty one'));
      await tagAlbum(p.into, shared);
      await tagAlbum(p.into, await tag('only on the target'));
      final by = await artist('PinocchioP');
      final also = await artist('Somebody');
      await credit(p.from, by);
      await credit(p.from, also);
      await credit(p.into, by);

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      expect(await db.select(db.albumTags).get(), hasLength(3));
      expect(
        (await db.select(db.albumCredits).get()).map((c) => c.artistId).toSet(),
        {by, also},
      );
    });

    test('takes a picture and a description only where the target has none',
        () async {
      final p = await pair(
        fromImage: await image('from.jpg'),
        fromDescription: 'From the old one.',
      );

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      final into = await (db.select(db.albums)
            ..where((t) => t.id.equals(p.into)))
          .getSingle();
      expect(into.description, 'From the old one.');
      final path = await (db.select(db.images)
            ..where((t) => t.id.equals(into.imageId ?? -1)))
          .getSingle();
      expect(path.storedPath, 'from.jpg');
    });

    test('never overwrites what the target already has', () async {
      final p = await pair(
        fromImage: await image('from.jpg'),
        intoImage: await image('into.jpg'),
        fromDescription: 'From the old one.',
        intoDescription: 'Already here.',
        fromYear: 2010,
        intoYear: 2020,
      );

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      final into = await (db.select(db.albums)
            ..where((t) => t.id.equals(p.into)))
          .getSingle();
      expect(into.description, 'Already here.');
      expect(into.releaseYear, 2020);
      final path = await (db.select(db.images)
            ..where((t) => t.id.equals(into.imageId!)))
          .getSingle();
      expect(path.storedPath, 'into.jpg');
    });

    test('a release date comes across whole or not at all', () async {
      final into = await album('Antenna', year: null);
      await song('One', albumId: into);
      final from = await album('Antenna Old', year: 2013, month: 4, day: 5);

      await edit.mergeAlbums(fromId: from, intoId: into);

      final merged = await (db.select(db.albums)
            ..where((t) => t.id.equals(into)))
          .getSingle();
      expect((merged.releaseYear, merged.releaseMonth, merged.releaseDay),
          (2013, 4, 5));
    });

    test('a year already there keeps its own month and day, too', () async {
      final into = await album('Antenna', year: 2020, month: 1, day: 2);
      await song('One', albumId: into);
      final from = await album('Antenna Old', year: 2013, month: 4, day: 5);

      await edit.mergeAlbums(fromId: from, intoId: into);

      final merged = await (db.select(db.albums)
            ..where((t) => t.id.equals(into)))
          .getSingle();
      expect((merged.releaseYear, merged.releaseMonth, merged.releaseDay),
          (2020, 1, 2));
    });

    test('a favourite stays one, from either side', () async {
      final into = await album('Antenna');
      await song('One', albumId: into);
      final from = await album('Antenna Old', favourite: true);

      await edit.mergeAlbums(fromId: from, intoId: into);

      expect(
        (await (db.select(db.albums)..where((t) => t.id.equals(into)))
                .getSingle())
            .isFavorite,
        isTrue,
      );
    });

    test('the target is marked as checked by hand', () async {
      final p = await pair();

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      expect(
        (await (db.select(db.albums)..where((t) => t.id.equals(p.into)))
                .getSingle())
            .isVerified,
        isTrue,
      );
    });

    test('home page tiles follow the album they stood for', () async {
      final p = await pair();
      await homeTile(p.from);

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      expect((await db.select(db.homeItems).get()).single.refId, p.into);
    });

    test('a tile each in one section is one tile for the album that stays',
        () async {
      // Two tiles for the same album side by side is not a layout anybody
      // chose: it is what a tile for each of two albums becomes once they are
      // one. The tile that was already the target's is the one that stays.
      final p = await pair();
      final section = await homeTile(p.from);
      await homeTile(p.into, sectionId: section);
      final before = await db.select(db.homeItems).get();
      final stays = before.singleWhere((i) => i.refId == p.into).id;

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      final tiles = await db.select(db.homeItems).get();
      expect(tiles.map((i) => (i.id, i.refId)), [(stays, p.into)]);
    });

    test('one in each of two sections stays two: that is a page arranged',
        () async {
      final p = await pair();
      await homeTile(p.from);
      await homeTile(p.into);

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      expect((await db.select(db.homeItems).get()).map((i) => i.refId),
          [p.into, p.into]);
    });

    test('songs on it come along, so none is left without an album', () async {
      // The warnings never offer this -- an empty album has no songs -- but a
      // merge that quietly orphaned them if it were ever called on a full one
      // would be a trap for whoever called it next.
      final into = await album('Antenna');
      await song('One', albumId: into);
      final from = await album('Antenna Old');
      final moved = await song('Two', albumId: from);

      await edit.mergeAlbums(fromId: from, intoId: into);

      final track = await (db.select(db.tracks)
            ..where((t) => t.id.equals(moved)))
          .getSingle();
      expect(track.albumId, into);
    });

    test('is refused for an album and itself, or one that is not there',
        () async {
      final id = await album('Antenna');

      expect(await edit.mergeAlbums(fromId: id, intoId: id), isFalse);
      expect(await edit.mergeAlbums(fromId: id, intoId: 9999), isFalse);
      expect(await edit.mergeAlbums(fromId: 9999, intoId: id), isFalse);
      expect(await db.select(db.albums).get(), hasLength(1),
          reason: 'nothing was touched');
    });

    test('takes the empty album out of the search index', () async {
      final p = await pair();
      await SearchIndexer(db).rebuildAll();
      Future<int> indexed(int id) async => (await db.customSelect(
                "SELECT COUNT(*) AS n FROM search_tokens "
                "WHERE entity_type = 'alb' AND entity_id = '$id'",
              ).getSingle())
              .read<int>('n');
      expect(await indexed(p.from), 1);

      await edit.mergeAlbums(fromId: p.from, intoId: p.into);

      expect(await indexed(p.from), 0);
      expect(await indexed(p.into), 1);
    });
  });
}
