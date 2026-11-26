import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/services/art/art_store.dart';

/// How a file finds its artist, and what renaming an artist leaves behind for it
/// to find.
///
/// A file carries the name its artist had when it was tagged. Renaming the
/// artist in the library rewrites nothing in the file, so the next time the file
/// is read the artist is looked for under a name that nobody has any more. Before
/// an artist remembered what they had been called, that made a new artist, moved
/// the credits to them, and left the renamed one with nothing.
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

  Future<List<ArtistAliase>> aliasesOf(int artistId) =>
      (db.select(db.artistAliases)
            ..where((a) => a.artistId.equals(artistId))
            ..orderBy([(a) => OrderingTerm.asc(a.id)]))
          .get();

  Future<int> artistCount() async => (await db.select(db.artists).get()).length;

  group('finding an artist by what they have been called', () {
    test('a renamed artist is found again under the name they had', () async {
      final first = await writer.upsertArtist('Old Name');
      expect(first.created, isTrue);
      await edit.saveArtist(first.id, name: 'New Name');

      // The file still says the old name.
      final again = await writer.upsertArtist('Old Name');

      expect(again.created, isFalse);
      expect(again.id, first.id);
      expect(await artistCount(), 1);
    });

    test('and they are still found under the name they have now', () async {
      final first = await writer.upsertArtist('Old Name');
      await edit.saveArtist(first.id, name: 'New Name');

      final again = await writer.upsertArtist('New Name');

      expect(again.created, isFalse);
      expect(again.id, first.id);
    });

    test('an artist who is called that now is found before one who was',
        () async {
      final once = await writer.upsertArtist('Old Name');
      await edit.saveArtist(once.id, name: 'New Name');
      // A different artist who really is called "Old Name".
      final other = await db.into(db.artists).insert(
            ArtistsCompanion.insert(name: 'Old Name', nameKey: 'old name'),
          );

      final found = await writer.upsertArtist('Old Name');

      // Both match: one is called that, the other was. What somebody is called
      // wins over what they used to be called.
      expect(found.id, other);
      expect(found.id, isNot(once.id));
      expect(found.created, isFalse);
    });

    test('where two have been called the same, the older one is found',
        () async {
      final older = (await writer.upsertArtist('Shared')).id;
      final second = (await writer.upsertArtist('Second')).id;

      // The newer artist is given the name first, so the older one's comes later
      // in the table of names: the answer must not be whichever of them a
      // database happens to reach first.
      await edit.addArtistAlias(second, 'Shared');
      await edit.saveArtist(older, name: 'Older now');

      final found = await writer.upsertArtist('Shared');
      expect(found.id, older);
      expect(found.created, isFalse);
    });

    test('a name the person added by hand finds them too', () async {
      final id = (await writer.upsertArtist('Camellia')).id;
      await edit.addArtistAlias(id, 'キャメリア');

      final again = await writer.upsertArtist('キャメリア');

      expect(again.created, isFalse);
      expect(again.id, id);
    });

    test('a name nobody has or had is a new artist, as before', () async {
      final first = await writer.upsertArtist('Old Name');
      await edit.saveArtist(first.id, name: 'New Name');

      final stranger = await writer.upsertArtist('Somebody Else');

      expect(stranger.created, isTrue);
      expect(await artistCount(), 2);
    });

    test('a name that folds to nothing is never matched to an other name',
        () async {
      // A name made only of punctuation has an empty key, and an empty key would
      // match any other name with one. None is written now, but a library that
      // was written by an older version may hold one.
      final alpha = (await writer.upsertArtist('Alpha')).id;
      await db.into(db.artistAliases).insert(
            ArtistAliasesCompanion.insert(
              artistId: alpha,
              alias: '!!!',
              aliasKey: '',
            ),
          );

      final found = await writer.upsertArtist('???');

      expect(found.created, isTrue);
      expect(found.id, isNot(alpha));
    });

    test('the candidates the resolver names still decide first', () async {
      final once = await writer.upsertArtist('Old Name');
      await edit.saveArtist(once.id, name: 'New Name');
      final chosen = (await writer.upsertArtist('Chosen')).id;

      final found = await writer.upsertArtist('Old Name', candidateIds: [chosen]);

      expect(found.id, chosen);
      expect(found.created, isFalse);
    });

    test('the names handed over are added to the artist that was found',
        () async {
      final first = await writer.upsertArtist('Old Name');
      await edit.saveArtist(first.id, name: 'New Name');

      await writer.upsertArtist('Old Name', aliases: ['Oldie']);

      expect((await aliasesOf(first.id)).map((a) => a.alias),
          ['Old Name', 'Oldie']);
    });
  });

  /// Merging is the way back from a duplicate: the credits come together, and the
  /// names that made the duplicate have to find the artist it was folded into --
  /// or the next scan to meet one of them makes the duplicate again.
  group('merging artists', () {
    test('keeps the other names the artist that goes had', () async {
      final keep = (await writer.upsertArtist('PinocchioP')).id;
      final gone = (await writer.upsertArtist('Pinocchio-P')).id;
      await edit.addArtistAlias(gone, 'ピノキオピー', kind: AliasKind.nativeScript);
      await edit.addArtistAlias(gone, 'Pino',
          kind: AliasKind.abbreviation, locale: 'en');

      await edit.mergeArtists(keep, [gone]);

      final aliases = {for (final a in await aliasesOf(keep)) a.alias: a};
      expect(aliases.keys, unorderedEquals(['Pinocchio-P', 'ピノキオピー', 'Pino']));
      // As they were: what kind of name each is, its language, and who said so.
      expect(aliases['ピノキオピー']!.kind, AliasKind.nativeScript);
      expect(aliases['Pino']!.kind, AliasKind.abbreviation);
      expect(aliases['Pino']!.locale, 'en');
      expect(aliases['Pino']!.source, DataSource.user);
    });

    test('keeps the name it had before it was renamed', () async {
      final keep = (await writer.upsertArtist('Keeper')).id;
      final gone = (await writer.upsertArtist('Old Name')).id;
      await edit.saveArtist(gone, name: 'Renamed');

      await edit.mergeArtists(keep, [gone]);

      final aliases = {for (final a in await aliasesOf(keep)) a.alias: a};
      expect(aliases.keys, unorderedEquals(['Renamed', 'Old Name']));
      expect(aliases['Old Name']!.kind, AliasKind.formerName);
    });

    test('and a scan finds the artist that stayed under any of them', () async {
      final keep = (await writer.upsertArtist('Keeper')).id;
      final gone = (await writer.upsertArtist('Old Name')).id;
      await edit.saveArtist(gone, name: 'Renamed');
      await edit.addArtistAlias(gone, 'Another Spelling');
      await edit.mergeArtists(keep, [gone]);

      for (final spelling in ['Old Name', 'Renamed', 'Another Spelling']) {
        final found = await writer.upsertArtist(spelling);
        expect(found.id, keep, reason: spelling);
        expect(found.created, isFalse, reason: spelling);
      }
      expect(await artistCount(), 1);
    });

    test('leaves a name the artist that stays already has as it is', () async {
      final keep = (await writer.upsertArtist('Keeper')).id;
      final gone = (await writer.upsertArtist('Gone')).id;
      await edit.addArtistAlias(keep, 'Shared', kind: AliasKind.abbreviation);
      await edit.addArtistAlias(gone, 'Shared', kind: AliasKind.nativeScript);

      await edit.mergeArtists(keep, [gone]);

      final shared = (await aliasesOf(keep)).where((a) => a.alias == 'Shared');
      expect(shared, hasLength(1));
      expect(shared.single.kind, AliasKind.abbreviation);
    });

    test('does not list the name of the artist that stays among its own other '
        'names', () async {
      final keep = (await writer.upsertArtist('Keeper')).id;
      final gone = (await writer.upsertArtist('Gone')).id;
      // The same name to the matcher, written another way.
      await edit.addArtistAlias(gone, 'KEEPER!');
      await edit.addArtistAlias(gone, 'Elsewhere');

      await edit.mergeArtists(keep, [gone]);

      expect((await aliasesOf(keep)).map((a) => a.alias),
          unorderedEquals(['Gone', 'Elsewhere']));
    });

    test('carries the names of every artist that is merged at once', () async {
      final keep = (await writer.upsertArtist('Keeper')).id;
      final one = (await writer.upsertArtist('One')).id;
      final two = (await writer.upsertArtist('Two')).id;
      await edit.addArtistAlias(one, 'Uno');
      await edit.saveArtist(two, name: 'Deux');

      await edit.mergeArtists(keep, [one, two]);

      expect((await aliasesOf(keep)).map((a) => a.alias),
          unorderedEquals(['One', 'Uno', 'Deux', 'Two']));
    });

    test('leaves behind a name that folds to nothing', () async {
      final keep = (await writer.upsertArtist('Keeper')).id;
      final gone = (await writer.upsertArtist('Gone')).id;
      await db.into(db.artistAliases).insert(
            ArtistAliasesCompanion.insert(
              artistId: gone,
              alias: '!!!',
              aliasKey: '',
            ),
          );

      await edit.mergeArtists(keep, [gone]);

      expect((await aliasesOf(keep)).map((a) => a.alias), ['Gone']);
    });

    test('merging an artist into itself changes nothing', () async {
      final id = (await writer.upsertArtist('Solo')).id;
      await edit.addArtistAlias(id, 'Solitaire');

      await edit.mergeArtists(id, [id]);

      expect((await aliasesOf(id)).map((a) => a.alias), ['Solitaire']);
    });
  });

  group('renaming an artist', () {
    test('keeps the name they had as a former name', () async {
      final id = (await writer.upsertArtist('Old Name')).id;

      await edit.saveArtist(id, name: 'New Name');

      final aliases = await aliasesOf(id);
      expect(aliases, hasLength(1));
      expect(aliases.single.alias, 'Old Name');
      expect(aliases.single.aliasKey, 'old name');
      expect(aliases.single.kind, AliasKind.formerName);
      expect(aliases.single.source, DataSource.user);
    });

    test('keeps every name they have had', () async {
      final id = (await writer.upsertArtist('First')).id;

      await edit.saveArtist(id, name: 'Second');
      await edit.saveArtist(id, name: 'Third');

      expect((await aliasesOf(id)).map((a) => a.alias), ['First', 'Second']);
    });

    test('says nothing new when only the case or the punctuation changed',
        () async {
      final id = (await writer.upsertArtist('Camellia')).id;

      await edit.saveArtist(id, name: 'CAMELLIA!');

      // To the matcher it is the same name, so nothing could be missed.
      expect(await aliasesOf(id), isEmpty);
    });

    test('says nothing new when the name is not changed', () async {
      final id = (await writer.upsertArtist('Camellia')).id;

      await edit.saveArtist(id, name: 'Camellia', description: 'Composer');

      expect(await aliasesOf(id), isEmpty);
    });

    test('does not list the name among their own other names when renamed back',
        () async {
      final id = (await writer.upsertArtist('First')).id;
      await edit.saveArtist(id, name: 'Second');
      expect((await aliasesOf(id)).map((a) => a.alias), ['First']);

      await edit.saveArtist(id, name: 'First');

      // "Second" is a former name now; "First" is the name.
      expect((await aliasesOf(id)).map((a) => a.alias), ['Second']);
    });

    test('leaves a name the person added by hand as they added it', () async {
      final id = (await writer.upsertArtist('Old Name')).id;
      await edit.addArtistAlias(id, 'Old Name', kind: AliasKind.abbreviation);

      await edit.saveArtist(id, name: 'New Name');

      final aliases = await aliasesOf(id);
      expect(aliases, hasLength(1));
      expect(aliases.single.kind, AliasKind.abbreviation);
    });

    test('keeps nothing for a name that folds to nothing', () async {
      // Such a name has no key to match a file by, so there is nothing to keep.
      final id = (await writer.upsertArtist('!!!')).id;

      await edit.saveArtist(id, name: 'Chk Chk Chk');

      expect(await aliasesOf(id), isEmpty);
    });

    test('an artist that is not there is no reason to write anything',
        () async {
      await edit.saveArtist(9999, name: 'Nobody');

      expect(await db.select(db.artistAliases).get(), isEmpty);
    });
  });
}
