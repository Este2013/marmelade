import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/services/art/art_store.dart';

/// How a file finds its album, and what renaming an album leaves behind for it
/// to find.
///
/// A file carries the title its album had when it was tagged. Renaming the album
/// in the library rewrites nothing in the file, so the next time the file is
/// read its album is looked for under a name that no album has any more. Before
/// an album remembered what it had been called, that made a new album, moved the
/// songs into it, and left the renamed one empty.
void main() {
  late MarmeladeDatabase db;
  late CatalogWriter writer;
  late EditRepository edit;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    writer = CatalogWriter(db);
    edit = EditRepository(
      db: db,
      searchIndexer: SearchIndexer(db),
      artStore: ArtStore(Directory.systemTemp),
    );
  });

  tearDown(() => db.close());

  Future<int> artist(String name) => db.into(db.artists).insert(
        ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase()),
      );

  Future<List<AlbumAliase>> aliasesOf(int albumId) => (db.select(db.albumAliases)
        ..where((a) => a.albumId.equals(albumId))
        ..orderBy([(a) => OrderingTerm.asc(a.id)]))
      .get();

  Future<int> albumCount() async => (await db.select(db.albums).get()).length;

  const tagged = 'Genshin Impact - Emberfire (Original Game Soundtrack)';
  const renamed = 'Genshin Impact - Emberfire';

  group('finding an album by what it has been called', () {
    test('a renamed album is found again under the title it had', () async {
      final hoyo = await artist('HOYO-MiX');
      final first = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      expect(first.created, isTrue);
      await edit.saveAlbum(first.id, title: renamed);

      // The file still says the old title.
      final again = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);

      expect(again.created, isFalse);
      expect(again.id, first.id);
      expect(await albumCount(), 1);
    });

    test('and it is still found under its new title', () async {
      final hoyo = await artist('HOYO-MiX');
      final first = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      await edit.saveAlbum(first.id, title: renamed);

      final again = await writer.upsertAlbum(title: renamed, albumArtistId: hoyo);

      expect(again.created, isFalse);
      expect(again.id, first.id);
    });

    test('an album that is called that now is found before one that was',
        () async {
      final hoyo = await artist('HOYO-MiX');
      final once = await writer.upsertAlbum(title: 'Old Name', albumArtistId: hoyo);
      await edit.saveAlbum(once.id, title: 'New Name');
      // A different release that really is called "Old Name".
      final other = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Old Name',
              nameKey: 'old name',
              albumArtistId: Value(hoyo),
            ),
          );

      final found = await writer.upsertAlbum(title: 'Old Name', albumArtistId: hoyo);

      // Both match: one is called that, the other was. What an album is called
      // wins over what it used to be called.
      expect(found.id, other);
      expect(found.id, isNot(once.id));
      expect(found.created, isFalse);
    });

    test("another artist's album of that name is another album", () async {
      final hoyo = await artist('HOYO-MiX');
      final someoneElse = await artist('Someone Else');
      final first = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      await edit.saveAlbum(first.id, title: renamed);

      final other =
          await writer.upsertAlbum(title: tagged, albumArtistId: someoneElse);

      expect(other.created, isTrue);
      expect(other.id, isNot(first.id));
    });

    test('an album with no album artist is found among those with none',
        () async {
      final hoyo = await artist('HOYO-MiX');
      final bare = await writer.upsertAlbum(title: tagged);
      await edit.saveAlbum(bare.id, title: renamed);

      expect((await writer.upsertAlbum(title: tagged)).id, bare.id);
      // And not by an album that has an album artist.
      final byHoyo = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      expect(byHoyo.created, isTrue);
    });

    test('and a file that names no album artist does not find one that has one',
        () async {
      final hoyo = await artist('HOYO-MiX');
      final byHoyo = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      await edit.saveAlbum(byHoyo.id, title: renamed);

      // The same title under no album artist is another release, whether it is
      // the title the album had or the one it has.
      final byOldTitle = await writer.upsertAlbum(title: tagged);
      final byNewTitle = await writer.upsertAlbum(title: renamed);

      expect(byOldTitle.created, isTrue);
      expect(byNewTitle.created, isTrue);
      expect(byOldTitle.id, isNot(byHoyo.id));
      expect(byNewTitle.id, isNot(byHoyo.id));
    });

    test('a title the person added by hand finds it too', () async {
      final hoyo = await artist('HOYO-MiX');
      final first = await writer.upsertAlbum(title: renamed, albumArtistId: hoyo);
      await edit.addAlbumAlias(first.id, tagged);

      final again = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);

      expect(again.created, isFalse);
      expect(again.id, first.id);
    });

    test('where two have been called the same, the older one is found',
        () async {
      final hoyo = await artist('HOYO-MiX');
      final older = (await writer.upsertAlbum(title: 'Shared', albumArtistId: hoyo)).id;
      final second = await db.into(db.albums).insert(
            AlbumsCompanion.insert(
              title: 'Second',
              nameKey: 'second',
              albumArtistId: Value(hoyo),
            ),
          );

      // The newer album is given the title first, so the older one's comes
      // later in the table of titles: the answer must not be whichever of them
      // a database happens to reach first.
      await edit.addAlbumAlias(second, 'Shared');
      await edit.saveAlbum(older, title: 'Older now');

      final found = await writer.upsertAlbum(title: 'Shared', albumArtistId: hoyo);
      expect(found.id, older);
      expect(found.created, isFalse);
    });

    test('a title that folds to nothing is never matched to an other title',
        () async {
      // A title made only of punctuation has an empty key, and an empty key would
      // match any other title with one. None is written now, but a library that
      // was written by an older version may hold one.
      final hoyo = await artist('HOYO-MiX');
      final first = await writer.upsertAlbum(title: 'Alpha', albumArtistId: hoyo);
      await db.into(db.albumAliases).insert(
            AlbumAliasesCompanion.insert(
              albumId: first.id,
              alias: '!!!',
              aliasKey: '',
            ),
          );

      final found = await writer.upsertAlbum(title: '???', albumArtistId: hoyo);

      expect(found.created, isTrue);
      expect(found.id, isNot(first.id));
    });

    test('an album nobody has called that is created as before', () async {
      final hoyo = await artist('HOYO-MiX');
      final first = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      await edit.saveAlbum(first.id, title: renamed);

      final unrelated =
          await writer.upsertAlbum(title: 'Something Else', albumArtistId: hoyo);

      expect(unrelated.created, isTrue);
      expect(await albumCount(), 2);
    });

    test('a verified album is left as the person made it, an unverified one is '
        'filled in', () async {
      final hoyo = await artist('HOYO-MiX');
      final first = await writer.upsertAlbum(title: tagged, albumArtistId: hoyo);
      await edit.saveAlbum(first.id, title: renamed);

      await writer.upsertAlbum(title: tagged, albumArtistId: hoyo, year: 2024);
      var album = await (db.select(db.albums)..where((a) => a.id.equals(first.id)))
          .getSingle();
      expect(album.releaseYear, isNull, reason: 'a verified album is not filled in');
      expect(album.title, renamed);

      // The same album, unverified, found by a title added by hand.
      final loose = await writer.upsertAlbum(title: 'Loose', albumArtistId: hoyo);
      await edit.addAlbumAlias(loose.id, 'Loose (Remaster)');
      await writer.upsertAlbum(
        title: 'Loose (Remaster)',
        albumArtistId: hoyo,
        year: 2019,
      );
      album = await (db.select(db.albums)..where((a) => a.id.equals(loose.id)))
          .getSingle();
      expect(album.releaseYear, 2019);
    });
  });

  group('renaming an album', () {
    test('keeps the title it had as a former title', () async {
      final id = (await writer.upsertAlbum(title: tagged)).id;

      await edit.saveAlbum(id, title: renamed);

      final aliases = await aliasesOf(id);
      expect(aliases, hasLength(1));
      expect(aliases.single.alias, tagged);
      expect(aliases.single.kind, AliasKind.formerName);
      expect(aliases.single.source, DataSource.user);
      expect(aliases.single.aliasKey, 'genshin impact emberfire original game soundtrack');
    });

    test('keeps every title it has had', () async {
      final id = (await writer.upsertAlbum(title: 'First')).id;

      await edit.saveAlbum(id, title: 'Second');
      await edit.saveAlbum(id, title: 'Third');

      expect((await aliasesOf(id)).map((a) => a.alias), ['First', 'Second']);
    });

    test('says nothing new when only the case or the punctuation changed',
        () async {
      final id = (await writer.upsertAlbum(title: 'Antenna')).id;

      await edit.saveAlbum(id, title: 'ANTENNA!');

      // To the matcher it is the same name, so nothing could be missed.
      expect(await aliasesOf(id), isEmpty);
    });

    test('says nothing new when the title is not changed', () async {
      final id = (await writer.upsertAlbum(title: 'Antenna')).id;

      await edit.saveAlbum(id, title: 'Antenna', releaseYear: 2023);

      expect(await aliasesOf(id), isEmpty);
    });

    test('does not list the title among its own other titles when renamed back',
        () async {
      final id = (await writer.upsertAlbum(title: 'First')).id;
      await edit.saveAlbum(id, title: 'Second');
      expect((await aliasesOf(id)).map((a) => a.alias), ['First']);

      await edit.saveAlbum(id, title: 'First');

      // "Second" is a former title now; "First" is the title.
      expect((await aliasesOf(id)).map((a) => a.alias), ['Second']);
    });

    test('leaves a title the person added by hand as they added it', () async {
      final id = (await writer.upsertAlbum(title: tagged)).id;
      await edit.addAlbumAlias(id, tagged, kind: AliasKind.abbreviation);

      await edit.saveAlbum(id, title: renamed);

      final aliases = await aliasesOf(id);
      expect(aliases, hasLength(1));
      expect(aliases.single.kind, AliasKind.abbreviation);
    });

    test('keeps nothing for a title that folds to nothing', () async {
      // Such a title has no key to match a file by, so there is nothing to keep.
      final id = (await writer.upsertAlbum(title: '???')).id;

      await edit.saveAlbum(id, title: 'Question marks');

      expect(await aliasesOf(id), isEmpty);
    });

    test('an album that is not there is no reason to write anything', () async {
      await edit.saveAlbum(9999, title: 'Nothing');

      expect(await db.select(db.albumAliases).get(), isEmpty);
    });
  });
}
