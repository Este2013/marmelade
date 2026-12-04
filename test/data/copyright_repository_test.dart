import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/services/art/art_store.dart';

/// Copyrights: franchises that characters, albums and songs belong to.
///
/// Anime and game soundtracks come with character songs credited to "Madoka
/// Kaname CV:Aoi Yuki" and a dozen other spellings by franchise, and the person
/// who plays them has other roles and songs of their own. A copyright is where
/// those are gathered: it owns characters, a character knows who voices it, and
/// the songs follow without anybody tagging each of them by hand.
void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;
  late CatalogWriter writer;
  late SearchIndexer indexer;
  late CopyrightRepository copyrights;
  late EditRepository edit;
  late LibraryRepository library;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_copyright_art_');
    writer = CatalogWriter(db);
    indexer = SearchIndexer(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: indexer);
    edit = EditRepository(
      db: db,
      searchIndexer: indexer,
      artStore: ArtStore(artRoot),
    );
    library = LibraryRepository(db);
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  Future<int> artist(String name, {ArtistKind? kind}) async {
    final id = (await writer.upsertArtist(name)).id;
    if (kind != null) await copyrights.setArtistKind(id, kind);
    return id;
  }

  Future<int> character(String name, {int? copyright}) async {
    final id = await artist(name, kind: ArtistKind.character);
    if (copyright != null) await copyrights.setCharacterCopyright(id, copyright);
    return id;
  }

  Future<int> franchise(String name) async => (await copyrights.create(name))!;

  Future<int> album(String title, {int? copyright, int? albumArtist}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            copyrightId: Value(copyright),
            albumArtistId: Value(albumArtist),
          ));

  Future<int> track(String title, {int? albumId, int? copyright}) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumId: Value(albumId),
            copyrightId: Value(copyright),
          ));

  Future<void> credit(int trackId, int artistId,
          {CreditRole role = CreditRole.mainArtist}) =>
      db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: trackId,
            artistId: artistId,
            role: Value(role),
          ));

  Future<List<(int, String)>> routesOf(int trackId) async {
    final rows = await db.customSelect(
      'SELECT copyright_id, source FROM v_track_copyrights '
      'WHERE track_id = ?1 ORDER BY copyright_id, source',
      variables: [Variable(trackId)],
    ).get();
    return [
      for (final r in rows) (r.read<int>('copyright_id'), r.read<String>('source')),
    ];
  }

  Future<List<(int, String)>> albumRoutesOf(int albumId) async {
    final rows = await db.customSelect(
      'SELECT copyright_id, source FROM v_album_copyrights '
      'WHERE album_id = ?1 ORDER BY copyright_id, source',
      variables: [Variable(albumId)],
    ).get();
    return [
      for (final r in rows) (r.read<int>('copyright_id'), r.read<String>('source')),
    ];
  }

  Future<List<String>> aliasesOf(int id) async => [
        for (final a in await (db.select(db.copyrightAliases)
              ..where((t) => t.copyrightId.equals(id))
              ..orderBy([(t) => OrderingTerm.asc(t.id)]))
            .get())
          a.alias,
      ];

  /// What the search index holds for one entity: its title, aliases and text.
  Future<List<({String title, String aliases, String secondary})>> indexed(
    SearchEntity entity,
    int id,
  ) async {
    final rows = await db.customSelect(
      'SELECT title, aliases, secondary FROM $ftsTokenTable '
      'WHERE entity_type = ?1 AND entity_id = ?2',
      variables: [Variable(entity.key), Variable('$id')],
    ).get();
    return [
      for (final r in rows)
        (
          title: r.read<String>('title'),
          aliases: r.read<String>('aliases'),
          secondary: r.read<String>('secondary'),
        ),
    ];
  }

  group('the franchises a song belongs to', () {
    test('its own word wins over its album\'s', () async {
      final madoka = await franchise('Madoka');
      final other = await franchise('Compilation Series');
      final onAlbum = await album('Hits', copyright: other);
      final song = await track('Magia', albumId: onAlbum, copyright: madoka);

      // A crossover track on somebody else's compilation is not that
      // compilation's franchise.
      expect(await routesOf(song), [(madoka, 'track')]);
    });

    test('follows its album when it says nothing', () async {
      final madoka = await franchise('Madoka');
      final onAlbum = await album('Soundtrack', copyright: madoka);
      final song = await track('Credens justitiam', albumId: onAlbum);

      expect(await routesOf(song), [(madoka, 'album')]);
    });

    test('a character credited on it brings the franchise, in any role',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final solo = await track('Solo');
      final guest = await track('Duet');
      await credit(solo, kaname);
      await credit(guest, kaname, role: CreditRole.featured);

      expect(await routesOf(solo), [(madoka, 'character')]);
      expect(await routesOf(guest), [(madoka, 'character')]);
    });

    test('a song with two franchises is in both', () async {
      final madoka = await franchise('Madoka');
      final fate = await franchise('Fate');
      final onAlbum = await album('Soundtrack', copyright: madoka);
      final kiara = await character('Kiara', copyright: fate);
      final song = await track('Crossover', albumId: onAlbum);
      await credit(song, kiara);

      expect(await routesOf(song), [(madoka, 'album'), (fate, 'character')]);
    });

    test('an artist that is not a character brings nothing, whatever its '
        'franchise says', () async {
      // The link is kept when the kind is changed away, so it must not leak.
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      await copyrights.setArtistKind(kaname, ArtistKind.person);
      final song = await track('Song');
      await credit(song, kaname);

      expect(await routesOf(song), isEmpty);
    });

    test('a song of no franchise is in none', () async {
      final song = await track('Plain', albumId: await album('Plain Album'));

      expect(await routesOf(song), isEmpty);
    });
  });

  group('the franchises an album belongs to', () {
    test('the one it was filed under', () async {
      final madoka = await franchise('Madoka');
      final soundtrack = await album('Soundtrack', copyright: madoka);

      expect(await albumRoutesOf(soundtrack), [(madoka, 'album')]);
    });

    test('the one of the character it is credited to, filed or not', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final single = await album('Character Single', albumArtist: kaname);

      expect(await albumRoutesOf(single), [(madoka, 'character')]);
    });

    test('both, when it is filed and credited to a character of that '
        'franchise -- one franchise by two routes', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final both = await album('Both', copyright: madoka, albumArtist: kaname);

      expect(await albumRoutesOf(both), [(madoka, 'album'), (madoka, 'character')]);
    });

    test('nothing for an artist that is not a character, whatever its '
        'franchise says', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      await copyrights.setArtistKind(kaname, ArtistKind.person);
      final single = await album('Single', albumArtist: kaname);

      expect(await albumRoutesOf(single), isEmpty);
    });

    test('its page lists them by name, once each', () async {
      final fate = await franchise('Fate');
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      // Filed under one, and credited to a character of the other; and a
      // character of the franchise it is filed under, which adds nothing.
      final crossover =
          await album('Crossover', copyright: fate, albumArtist: kaname);
      final plain = await album('Plain');

      final found = await copyrights.watchCopyrightsOfAlbum(crossover).first;

      expect(found.map((c) => c.name), ['Fate', 'Madoka']);
      expect(await copyrights.watchCopyrightsOfAlbum(plain).first, isEmpty);
    });

    test('its page says it once when both routes lead to one franchise',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final both = await album('Both', copyright: madoka, albumArtist: kaname);

      final found = await copyrights.watchCopyrightsOfAlbum(both).first;

      expect(found.map((c) => c.id), [madoka]);
    });

    test('a track credited to a character does not drag its album in',
        () async {
      // The album is somebody else's: a compilation with one song of the
      // franchise on it.
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final compilation = await album('Compilation');
      final song = await track('Crossover', albumId: compilation);
      await credit(song, kaname);

      expect(await albumRoutesOf(compilation), isEmpty);
    });
  });

  group('making a copyright', () {
    test('creates one, and finds it again under the same name', () async {
      final first = await copyrights.create('Puella Magi Madoka Magica');

      // Another case, other punctuation: the same name to every lookup.
      expect(await copyrights.create('puella magi madoka magica!'), first);
      expect(await db.select(db.copyrights).get(), hasLength(1));
    });

    test('refuses a name that folds to nothing', () async {
      expect(await copyrights.create('???'), isNull);
      expect(await copyrights.create('   '), isNull);
      expect(await db.select(db.copyrights).get(), isEmpty);
    });
  });

  group('saving one', () {
    test('keeps the name it had as a former name', () async {
      final id = await franchise('Madoka Magica');

      expect(await copyrights.save(id, name: 'Puella Magi Madoka Magica'), isTrue);

      expect(await aliasesOf(id), ['Madoka Magica']);
      final alias = await db.select(db.copyrightAliases).getSingle();
      expect(alias.kind, AliasKind.formerName);
    });

    test('says nothing new when only the case changed, and nothing when it is '
        'renamed back', () async {
      final id = await franchise('Madoka');
      await copyrights.save(id, name: 'MADOKA');
      expect(await aliasesOf(id), isEmpty);

      await copyrights.save(id, name: 'Madoka Magica');
      expect(await aliasesOf(id), ['MADOKA']);
      await copyrights.save(id, name: 'Madoka');
      // "Madoka Magica" is a former name now; "Madoka" is the name.
      expect(await aliasesOf(id), ['Madoka Magica']);
    });

    test('is refused when another copyright already goes by the name',
        () async {
      final one = await franchise('Madoka');
      await franchise('Fate');

      expect(await copyrights.save(one, name: 'FATE'), isFalse);
      expect((await db.select(db.copyrights).get()).map((c) => c.name),
          unorderedEquals(['Madoka', 'Fate']));
    });

    test('stores notes, and a blank one as nothing', () async {
      final id = await franchise('Madoka');
      await copyrights.save(id, name: 'Madoka', description: 'An anime.');
      expect((await db.select(db.copyrights).getSingle()).description,
          'An anime.');

      await copyrights.save(id, name: 'Madoka', description: '   ');
      expect((await db.select(db.copyrights).getSingle()).description, isNull);
    });

    test('is refused for one that is not there, or a blank name', () async {
      final id = await franchise('Madoka');

      expect(await copyrights.save(9999, name: 'Nothing'), isFalse);
      expect(await copyrights.save(id, name: '  '), isFalse);
    });
  });

  group('other titles', () {
    test('are added, but not the name itself or one already there', () async {
      final id = await franchise('Puella Magi Madoka Magica');

      await copyrights.addAlias(id, '魔法少女まどか☆マギカ');
      await copyrights.addAlias(id, '魔法少女まどか☆マギカ');
      await copyrights.addAlias(id, 'puella magi madoka magica');
      await copyrights.addAlias(id, '   ');

      expect(await aliasesOf(id), ['魔法少女まどか☆マギカ']);
    });

    test('can be removed, and are searchable while they are there', () async {
      final id = await franchise('Madoka');
      await copyrights.addAlias(id, 'Mahou Shoujo');
      expect((await indexed(SearchEntity.copyright, id)).single.aliases,
          contains('Mahou Shoujo'));

      final alias = await db.select(db.copyrightAliases).getSingle();
      await copyrights.removeAlias(alias.id);

      expect(await aliasesOf(id), isEmpty);
      expect((await indexed(SearchEntity.copyright, id)).single.aliases, '');
    });
  });

  group('characters and the people who play them', () {
    test('a character lists its voices in the order they were added',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final aoi = await artist('Aoi Yuki');
      final other = await artist('Someone Else');

      // Not in alphabetical order: the order is the one they were added in.
      expect(await copyrights.addVoice(kaname, other), isTrue);
      expect(await copyrights.addVoice(kaname, aoi), isTrue);
      // Again: one link, not two.
      expect(await copyrights.addVoice(kaname, other), isTrue);

      final found = (await copyrights.watchCharacter(kaname).first)!;
      expect(found.voices.map((v) => v.name), ['Someone Else', 'Aoi Yuki']);
      expect(found.copyrightName, 'Madoka');
    });

    test('an artist cannot be their own voice', () async {
      final kaname = await character('Madoka Kaname');

      expect(await copyrights.addVoice(kaname, kaname), isFalse);
      expect(await db.select(db.characterVoices).get(), isEmpty);
    });

    test('a voice can be taken away, and with it the search text that found '
        'them', () async {
      final kaname = await character('Madoka Kaname');
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          contains('Aoi Yuki'));
      expect((await indexed(SearchEntity.artist, aoi)).single.secondary,
          contains('Madoka Kaname'));

      await copyrights.removeVoice(kaname, aoi);

      expect((await copyrights.watchCharacter(kaname).first)!.voices, isEmpty);
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          isNot(contains('Aoi Yuki')));
      expect((await indexed(SearchEntity.artist, aoi)).single.secondary,
          isNot(contains('Madoka Kaname')));
    });

    test('whoever plays a character finds it in their roles, with its franchise',
        () async {
      final madoka = await franchise('Madoka');
      final idolm = await franchise('The Idolmaster');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final haruka = await character('Haruka', copyright: idolm);
      final loose = await character('Loose Character');
      final aoi = await artist('Aoi Yuki');
      for (final role in [kaname, haruka, loose]) {
        await copyrights.addVoice(role, aoi);
      }

      final roles = await copyrights.watchRoles(aoi).first;

      // By franchise name, then the character's; one with no franchise last.
      expect(roles.map((r) => r.name), ['Madoka Kaname', 'Haruka', 'Loose Character']);
      expect(roles.map((r) => r.copyrightName), ['Madoka', 'The Idolmaster', null]);
    });

    test('an artist that is not a character is not one', () async {
      final aoi = await artist('Aoi Yuki');

      expect(await copyrights.watchCharacter(aoi).first, isNull);
      expect(await copyrights.watchRoles(aoi).first, isEmpty);
    });

    test('a copyright lists its characters', () async {
      final madoka = await franchise('Madoka');
      await character('Madoka Kaname', copyright: madoka);
      await character('Homura Akemi', copyright: madoka);
      await character('Somebody Else', copyright: await franchise('Fate'));

      final found = await copyrights.watchCharacters(madoka).first;

      expect(found.map((c) => c.name), ['Homura Akemi', 'Madoka Kaname']);
    });

    test('a character can be taken out of its franchise, and put in another',
        () async {
      final madoka = await franchise('Madoka');
      final fate = await franchise('Fate');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          contains('Madoka Kaname'));

      await copyrights.setCharacterCopyright(kaname, fate);
      expect((await copyrights.watchCharacter(kaname).first)!.copyrightName, 'Fate');
      // Both franchises' text, and the character's, follow it across.
      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          isNot(contains('Madoka Kaname')));
      expect((await indexed(SearchEntity.copyright, fate)).single.secondary,
          contains('Madoka Kaname'));
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          contains('Fate'));

      await copyrights.setCharacterCopyright(kaname, null);
      expect((await copyrights.watchCharacter(kaname).first)!.copyrightId, isNull);
      expect((await indexed(SearchEntity.copyright, fate)).single.secondary,
          isNot(contains('Madoka Kaname')));
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          isNot(contains('Fate')));
    });

    test('the franchise stays on an artist whose kind is changed away and back',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);

      await copyrights.setArtistKind(kaname, ArtistKind.person);

      // Not a character, so nothing lists it as one: not its franchise, not
      // its voice's roles, not the franchise's search text.
      expect(await copyrights.watchCharacter(kaname).first, isNull);
      expect(await copyrights.watchCharacters(madoka).first, isEmpty);
      expect(await copyrights.watchRoles(aoi).first, isEmpty);
      expect((await copyrights.watchCopyright(madoka).first)!.characterCount, 0);
      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          isNot(contains('Madoka Kaname')));
      expect((await indexed(SearchEntity.artist, aoi)).single.secondary,
          isNot(contains('Madoka Kaname')));
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          allOf(isNot(contains('Aoi Yuki')), isNot(contains('Madoka'))));

      await copyrights.defineCharacter(kaname);

      // And everything is as it was: nothing was forgotten.
      expect((await copyrights.watchCharacter(kaname).first)!.copyrightName, 'Madoka');
      expect((await copyrights.watchCharacters(madoka).first).map((c) => c.name),
          ['Madoka Kaname']);
      expect((await copyrights.watchRoles(aoi).first).map((c) => c.name),
          ['Madoka Kaname']);
      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          contains('Madoka Kaname'));
      expect((await indexed(SearchEntity.artist, aoi)).single.secondary,
          contains('Madoka Kaname'));
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          allOf(contains('Aoi Yuki'), contains('Madoka')));
    });

    test('the editor\'s form can change the kind, and the franchise\'s text '
        'follows', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          contains('Madoka Kaname'));

      await edit.saveArtist(kaname, name: 'Madoka Kaname', kind: ArtistKind.person);

      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          isNot(contains('Madoka Kaname')));
    });

    test('renaming a character reaches the franchise that lists it and the '
        'people who play it', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);

      await edit.saveArtist(kaname, name: 'Kaname Madoka');

      expect((await indexed(SearchEntity.copyright, madoka)).single.secondary,
          allOf(contains('Kaname Madoka'), isNot(contains('Madoka Kaname'))));
      expect((await indexed(SearchEntity.artist, aoi)).single.secondary,
          allOf(contains('Kaname Madoka'), isNot(contains('Madoka Kaname'))));
    });

    test('renaming the person who plays one reaches the character', () async {
      final kaname = await character('Madoka Kaname');
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);

      await edit.saveArtist(aoi, name: 'Yuki Aoi');

      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          allOf(contains('Yuki Aoi'), isNot(contains('Aoi Yuki'))));
    });

    test('splitting an artist whom a character is played by does not take '
        'the role with it', () async {
      // The split deletes the artist it took apart once nothing points at it:
      // a role is something pointing at it.
      final kaname = await character('Madoka Kaname');
      final composite = await artist('Aoi Yuki x Someone');
      await copyrights.addVoice(kaname, composite);
      final song = await track('Song');
      await credit(song, composite);

      await edit.splitArtist(composite, ['Aoi Yuki', 'Someone']);

      expect((await db.select(db.artists).get()).map((a) => a.name),
          contains('Aoi Yuki x Someone'));
      expect((await copyrights.watchCharacter(kaname).first)!.voices.map((v) => v.name),
          ['Aoi Yuki x Someone']);
    });

    test('and a composite that nothing is played by goes, as it always did',
        () async {
      final composite = await artist('Aoi Yuki x Someone');
      final song = await track('Song');
      await credit(song, composite);

      await edit.splitArtist(composite, ['Aoi Yuki', 'Someone']);

      expect((await db.select(db.artists).get()).map((a) => a.name),
          unorderedEquals(['Aoi Yuki', 'Someone']));
    });

    test('the artist editor sees voices and franchise', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);

      final editing = (await edit.watchArtist(kaname).first)!;

      expect(editing.kind, ArtistKind.character);
      expect(editing.copyrightName, 'Madoka');
      expect(editing.voices.map((v) => v.name), ['Aoi Yuki']);
    });
  });

  group('the grid', () {
    test('counts what belongs to each, by every route', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      // An album of its own, and a character's single nobody filed.
      final soundtrack = await album('Soundtrack', copyright: madoka);
      final single = await album('Character Single', albumArtist: kaname);
      // Filed *and* credited to its character: one album, by two routes.
      await album('Both Ways', copyright: madoka, albumArtist: kaname);
      final one = await track('One', albumId: soundtrack);
      final two = await track('Two', albumId: single);
      final loose = await track('Three');
      await credit(two, kaname);
      // On the soundtrack *and* by the character: one song, not two.
      await credit(one, kaname);
      await credit(loose, kaname);

      final card = (await copyrights.watchCopyright(madoka).first)!;

      expect(card.characterCount, 1);
      expect(card.albumCount, 3);
      expect(card.trackCount, 3);
    });

    test('lists the other titles of each', () async {
      final madoka = await franchise('Madoka');
      await copyrights.addAlias(madoka, 'Mahou Shoujo');
      await copyrights.addAlias(madoka, '魔法少女まどか☆マギカ');
      await franchise('Fate');

      final cards = await copyrights.watchCopyrights().first;

      expect({for (final c in cards) c.name: c.aliases.toSet()}, {
        'Fate': <String>{},
        'Madoka': {'Mahou Shoujo', '魔法少女まどか☆マギカ'},
      });
    });

    test('can be limited to some of them, and none is none', () async {
      final madoka = await franchise('Madoka');
      await franchise('Fate');

      expect((await copyrights.watchCopyrights(ids: [madoka]).first).map((c) => c.name),
          ['Madoka']);
      expect(await copyrights.watchCopyrights(ids: const []).first, isEmpty);
    });

    test('newest first when asked', () async {
      await franchise('Alpha');
      await franchise('Beta');
      await franchise('Gamma');

      expect(
        (await copyrights.watchCopyrights(sort: LibrarySort.recentlyAdded).first)
            .map((c) => c.name),
        ['Gamma', 'Beta', 'Alpha'],
      );
    });

    test('is ordered by name, or by how much is in each', () async {
      final small = await franchise('Beta');
      final big = await franchise('Alpha');
      await franchise('Gamma');
      final onAlbum = await album('A', copyright: small);
      await track('1', albumId: onAlbum);
      await track('2', albumId: onAlbum);

      expect((await copyrights.watchCopyrights().first).map((c) => c.name),
          ['Alpha', 'Beta', 'Gamma']);
      expect(
        (await copyrights.watchCopyrights(sort: LibrarySort.nameDescending).first)
            .map((c) => c.name),
        ['Gamma', 'Beta', 'Alpha'],
      );
      expect(
        (await copyrights.watchCopyrights(sort: LibrarySort.trackCount).first)
            .map((c) => c.name),
        ['Beta', 'Alpha', 'Gamma'],
      );
      expect(big, isNot(small));
    });
  });

  group('what a franchise lists', () {
    test('songs by every route, and nothing else', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final soundtrack = await album('Soundtrack', copyright: madoka);
      final byAlbum = await track('By Album', albumId: soundtrack);
      final byCharacter = await track('By Character');
      await credit(byCharacter, kaname);
      final byOwnWord = await track('By Own Word', copyright: madoka);
      final unrelated = await track('Unrelated');

      final tracks = await library.watchTracks(copyrightId: madoka).first;

      expect(tracks.map((t) => t.id),
          unorderedEquals([byAlbum, byCharacter, byOwnWord]));
      expect(tracks.map((t) => t.id), isNot(contains(unrelated)));
    });

    test('albums it was given, and albums credited to one of its characters',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final given = await album('Soundtrack', copyright: madoka);
      final byCharacter = await album('Character Single', albumArtist: kaname);
      await album('Unrelated');
      // A track of the franchise on somebody else's album does not drag the
      // album in: it is somebody else's.
      final onOther = await album('Compilation');
      final song = await track('Crossover', albumId: onOther);
      await credit(song, kaname);

      final albums = await library.watchAlbums(copyrightId: madoka).first;

      expect(albums.map((a) => a.id), unorderedEquals([given, byCharacter]));
    });

    test('who is on its row: its characters and the artists on its songs, '
        'not a voice that is only a voice here', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      // A character of the franchise with no song yet is still one of its own.
      await character('Kyubey', copyright: madoka);
      final voice = await artist('Aoi Yuki');
      final composer = await artist('Yuki Kajiura');
      final bystander = await artist('Bystander');
      await copyrights.addVoice(kaname, voice);
      final soundtrack = await album('Soundtrack', copyright: madoka);
      final song = await track('Theme', albumId: soundtrack);
      await credit(song, composer);
      await credit(song, kaname);
      final elsewhere = await track('Elsewhere');
      await credit(elsewhere, bystander);
      // Another franchise's character is not this one's.
      await character('Tohka', copyright: await franchise('Date a Live'));

      final found = await copyrights.watchPeople(madoka).first;

      expect(found.map((a) => a.name),
          ['Kyubey', 'Madoka Kaname', 'Yuki Kajiura']);
    });

    test('a voice who is also on one of its songs under their own name stays',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final voice = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, voice);
      final song = await track('Her own single', copyright: madoka);
      await credit(song, voice);

      final found = await copyrights.watchPeople(madoka).first;

      expect(found.map((a) => a.name), ['Aoi Yuki', 'Madoka Kaname']);
    });
  });

  group('deleting one', () {
    test('lets go of everything that belonged to it, and keeps all of it',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final soundtrack = await album('Soundtrack', copyright: madoka);
      final song = await track('Theme', albumId: soundtrack, copyright: madoka);
      await copyrights.addAlias(madoka, 'Mahou Shoujo');

      await copyrights.delete(madoka);

      expect(await db.select(db.copyrights).get(), isEmpty);
      expect(await db.select(db.copyrightAliases).get(), isEmpty);
      expect((await db.select(db.albums).getSingle()).copyrightId, isNull);
      expect((await db.select(db.tracks).getSingle()).copyrightId, isNull);
      final character_ = await (db.select(db.artists)
            ..where((a) => a.id.equals(kaname)))
          .getSingle();
      expect(character_.copyrightId, isNull);
      expect(character_.kind, ArtistKind.character, reason: 'still a character');
      expect(await routesOf(song), isEmpty);
    });

    test('tells the lists that were showing its albums, songs and characters',
        () async {
      // The links are cleared by the foreign key, which only the database sees:
      // a list that is not told keeps showing what is gone.
      final madoka = await franchise('Madoka');
      await character('Madoka Kaname', copyright: madoka);
      final soundtrack = await album('Soundtrack', copyright: madoka);
      await track('Theme', albumId: soundtrack);

      final albums = <int>[];
      final tracks = <int>[];
      final characters = <int>[];
      final subs = [
        library
            .watchAlbums(copyrightId: madoka)
            .listen((v) => albums.add(v.length)),
        library
            .watchTracks(copyrightId: madoka)
            .listen((v) => tracks.add(v.length)),
        copyrights
            .watchCharacters(madoka)
            .listen((v) => characters.add(v.length)),
      ];
      addTearDown(() async {
        for (final s in subs) {
          await s.cancel();
        }
      });
      await pumpEventQueue();
      expect([albums.last, tracks.last, characters.last], [1, 1, 1]);

      await copyrights.delete(madoka);
      await pumpEventQueue();

      expect(albums.last, 0, reason: 'its albums');
      expect(tracks.last, 0, reason: 'its songs');
      expect(characters.last, 0, reason: 'its characters');
    });

    test('and takes its name out of the search index, and out of its '
        'characters\'', () async {
      final madoka = await franchise('Madoka Magica');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          contains('Madoka Magica'));

      await copyrights.delete(madoka);

      expect(await indexed(SearchEntity.copyright, madoka), isEmpty);
      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          isNot(contains('Madoka Magica')));
    });
  });

  group('filing an album or a song', () {
    test('an album, and taking it out again', () async {
      final madoka = await franchise('Madoka');
      final id = await album('Soundtrack');

      await copyrights.setAlbumCopyright(id, madoka);
      expect((await copyrights.copyrightOfAlbum(id)).name, 'Madoka');

      await copyrights.setAlbumCopyright(id, null);
      expect((await copyrights.copyrightOfAlbum(id)).id, isNull);
    });

    test('the album editor sees where its album is filed', () async {
      final madoka = await franchise('Madoka');
      final id = await album('Soundtrack');
      expect((await edit.watchAlbum(id).first)!.copyrightId, isNull);

      await copyrights.setAlbumCopyright(id, madoka);

      final editing = (await edit.watchAlbum(id).first)!;
      expect(editing.copyrightId, madoka);
      expect(editing.copyrightName, 'Madoka');
    });

    test('the track editor sees its own franchise, and the one its album is '
        'in', () async {
      final madoka = await franchise('Madoka');
      final fate = await franchise('Fate');
      final onAlbum = await album('Soundtrack', copyright: madoka);
      final song = await track('Theme', albumId: onAlbum);

      var editing = (await edit.watchTrack(song).first)!;
      expect(editing.copyrightId, isNull);
      expect(editing.copyrightName, isNull);
      expect(editing.albumCopyrightName, 'Madoka',
          reason: 'it follows its album until it says otherwise');

      await copyrights.setTrackCopyright(song, fate);

      editing = (await edit.watchTrack(song).first)!;
      expect(editing.copyrightId, fate);
      expect(editing.copyrightName, 'Fate');
      expect(editing.albumCopyrightName, 'Madoka');
    });

    test('a song, which then goes its own way from its album', () async {
      final madoka = await franchise('Madoka');
      final fate = await franchise('Fate');
      final onAlbum = await album('Soundtrack', copyright: madoka);
      final song = await track('Crossover', albumId: onAlbum);

      await copyrights.setTrackCopyright(song, fate);
      expect(await routesOf(song), [(fate, 'track')]);

      await copyrights.setTrackCopyright(song, null);
      expect(await routesOf(song), [(madoka, 'album')]);
    });
  });

  group('finding one', () {
    test('by name or by another title, and everything when nothing is typed',
        () async {
      final madoka = await franchise('Puella Magi Madoka Magica');
      await copyrights.addAlias(madoka, 'Mahou Shoujo');
      await franchise('Fate/stay night');

      expect((await copyrights.find('madoka')).map((c) => c.name),
          ['Puella Magi Madoka Magica']);
      expect((await copyrights.find('shoujo')).map((c) => c.name),
          ['Puella Magi Madoka Magica']);
      expect((await copyrights.find('')).map((c) => c.name),
          ['Fate/stay night', 'Puella Magi Madoka Magica']);
      expect(await copyrights.find('madoka', exclude: {madoka}), isEmpty);
    });

    test('the one called exactly that comes first', () async {
      await franchise('A Madoka Tale');
      await franchise('Madoka');

      // Alphabetically "A Madoka Tale" is first; what was typed is a name.
      expect((await copyrights.find('madoka')).map((c) => c.name),
          ['Madoka', 'A Madoka Tale']);
    });

    test('and knows which artists are characters, so a picker for the person '
        'behind one can leave them out', () async {
      final kaname = await character('Madoka Kaname');
      await artist('Aoi Yuki');

      expect(await copyrights.characterIds(), {kaname});
    });
  });

  group('finding for the query box', () {
    test('characters by name or another name, with where they are from',
        () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      await db.into(db.artistAliases).insert(ArtistAliasesCompanion.insert(
            artistId: kaname,
            alias: 'Kaname Madoka',
            aliasKey: 'kaname madoka',
          ));
      await character('Homura Akemi');
      // An artist who is not a character, with the same word in the name.
      await artist('Madoka Singer');

      final byName = await copyrights.findCharacters('madoka');
      expect(byName.map((c) => c.name), ['Madoka Kaname']);
      expect(byName.single.copyrightName, 'Madoka');

      // By the other name, found once, not once per name it matches.
      final byAlias = await copyrights.findCharacters('kaname');
      expect(byAlias.map((c) => c.id), [kaname]);

      expect((await copyrights.findCharacters('homura')).single.copyrightName,
          isNull);
      expect(await copyrights.findCharacters('nobody'), isEmpty);
    });

    test('the exact name comes first', () async {
      await character('Aoi Madoka');
      await character('Madoka');

      expect((await copyrights.findCharacters('madoka')).map((c) => c.name),
          ['Madoka', 'Aoi Madoka']);
    });

    test('voices are artists who play somebody, with how many', () async {
      final aoi = await artist('Aoi Yuki');
      final other = await artist('Aoi Someone');
      await artist('Aoi Nobody');
      final kaname = await character('Madoka Kaname');
      final haruka = await character('Haruka Amami');
      await copyrights.addVoice(kaname, aoi);
      await copyrights.addVoice(haruka, aoi);
      await copyrights.addVoice(haruka, other);

      final found = await copyrights.findVoices('aoi');

      expect({for (final v in found) v.name: v.roleCount},
          {'Aoi Yuki': 2, 'Aoi Someone': 1});
    });

    test('a role of somebody who is no longer a character is not counted',
        () async {
      final aoi = await artist('Aoi Yuki');
      final kaname = await character('Madoka Kaname');
      await copyrights.addVoice(kaname, aoi);
      expect(await copyrights.findVoices('aoi'), hasLength(1));

      await copyrights.setArtistKind(kaname, ArtistKind.person);

      expect(await copyrights.findVoices('aoi'), isEmpty);
    });

    test('nothing is offered for a query with nothing in it', () async {
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(await character('Madoka Kaname'), aoi);

      expect(await copyrights.findCharacters('???'), isEmpty);
      expect(await copyrights.findCharacters('   '), isEmpty);
      expect(await copyrights.findVoices('???'), isEmpty);
    });
  });

  group('what search can find', () {
    test('a copyright by its name, its other titles and its characters',
        () async {
      final madoka = await franchise('Puella Magi Madoka Magica');
      await copyrights.addAlias(madoka, 'Mahou Shoujo');
      await character('Madoka Kaname', copyright: madoka);

      final row = (await indexed(SearchEntity.copyright, madoka)).single;

      expect(row.title, 'Puella Magi Madoka Magica');
      expect(row.aliases, 'Mahou Shoujo');
      expect(row.secondary, 'Madoka Kaname');
    });

    test('a character by its franchise and its voices; a voice by its '
        'characters', () async {
      final madoka = await franchise('Puella Magi Madoka Magica');
      final kaname = await character('Madoka Kaname', copyright: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(kaname, aoi);

      final characterRow = (await indexed(SearchEntity.artist, kaname)).single;
      final actorRow = (await indexed(SearchEntity.artist, aoi)).single;

      expect(characterRow.secondary, contains('Puella Magi Madoka Magica'));
      expect(characterRow.secondary, contains('Aoi Yuki'));
      expect(actorRow.secondary, contains('Madoka Kaname'));
    });

    test('a rename reaches the characters that carry the name', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', copyright: madoka);

      await copyrights.save(madoka, name: 'Puella Magi Madoka Magica');

      expect((await indexed(SearchEntity.artist, kaname)).single.secondary,
          contains('Puella Magi Madoka Magica'));
    });

    test('everything can be rebuilt from scratch, copyrights included',
        () async {
      final madoka = await franchise('Madoka');
      await indexer.rebuildAll();

      expect(await indexed(SearchEntity.copyright, madoka), hasLength(1));
    });
  });

  group('a picture', () {
    File png(String name) {
      final file = File('${artRoot.path}/$name');
      file.writeAsBytesSync(const [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ]);
      return file;
    }

    test('is chosen, shown on the card and the editor, and cleared', () async {
      final id = await franchise('Madoka');

      expect(await edit.setCopyrightPicture(id, png('cover.png')), isTrue);
      expect((await copyrights.watchCopyright(id).first)!.imagePath, isNotNull);
      expect((await copyrights.watchCopyrightEdit(id).first)!.imagePath,
          isNotNull);

      await edit.clearCopyrightPicture(id);
      expect((await copyrights.watchCopyright(id).first)!.imagePath, isNull);
    });

    test('can come from bytes, and a file that is not an image is refused',
        () async {
      final id = await franchise('Madoka');
      final junk = File('${artRoot.path}/notes.txt')..writeAsStringSync('no');

      expect(await edit.setCopyrightPicture(id, junk), isFalse);
      expect(
        await edit.setCopyrightPictureFromBytes(
          id,
          png('bytes.png').readAsBytesSync(),
          source: 'from a test',
        ),
        isTrue,
      );
    });
  });

  test('the editor sees the name, notes, other titles and characters',
      () async {
    final madoka = await franchise('Madoka');
    await copyrights.save(madoka, name: 'Madoka', description: 'An anime.');
    await copyrights.addAlias(madoka, 'Mahou Shoujo');
    final kaname = await character('Madoka Kaname', copyright: madoka);
    await copyrights.addVoice(kaname, await artist('Aoi Yuki'));
    final soundtrack = await album('Soundtrack', copyright: madoka);
    await track('Theme', albumId: soundtrack);
    // A character's single, filed nowhere: still the franchise's, and counted
    // as the grid counts it.
    await album('Character Single', albumArtist: kaname);

    final editing = (await copyrights.watchCopyrightEdit(madoka).first)!;
    final card = (await copyrights.watchCopyright(madoka).first)!;

    expect(editing.name, 'Madoka');
    expect(editing.description, 'An anime.');
    expect(editing.aliases.map((a) => a.alias), ['Mahou Shoujo']);
    expect(editing.characters.single.voices.single.name, 'Aoi Yuki');
    expect(editing.albumCount, 2);
    expect(editing.albumCount, card.albumCount);
    expect(editing.trackCount, 1);
    expect(editing.trackCount, card.trackCount);
    expect(await copyrights.watchCopyrightEdit(9999).first, isNull);
  });

  group('who a song is about', () {
    Future<List<int>> artistTracks(int artistId) async {
      final rows = await db.customSelect(
        'SELECT track_id FROM v_artist_tracks WHERE artist_id = ?1 ORDER BY track_id',
        variables: [Variable(artistId)],
      ).get();
      return [for (final r in rows) r.read<int>('track_id')];
    }

    test('kept in the order given, once each; an empty list clears them',
        () async {
      final lune = await character('Lune');
      final sciel = await character('Sciel');
      final song = await track('Lune');
      await edit.setTrackSubjects(song, [sciel, lune, sciel]);
      expect([for (final a in await edit.subjectsOf(song)) a.id], [sciel, lune]);
      expect((await edit.watchTrack(song).first)!.subjects.map((a) => a.name),
          ['Sciel', 'Lune']);
      expect(await edit.watchThemeIds(lune).first, [song]);

      await edit.setTrackSubjects(song, const []);
      expect(await edit.subjectsOf(song), isEmpty);
    });

    test('is not a credit: no song of theirs, no franchise', () async {
      final clair = await franchise('Clair Obscur');
      final renoir = await character('Renoir');
      final song = await track('Renoir');
      await edit.setTrackSubjects(song, [renoir]);
      await copyrights.setCharacterCopyright(renoir, clair);
      expect(await artistTracks(renoir), isEmpty);
      expect(await routesOf(song), isEmpty,
          reason: 'being about a character does not file the song');
      expect((await edit.watchTrack(song).first)!.credits, isEmpty);
    });

    test('a merge carries them to the artist kept; a delete takes them along',
        () async {
      final keep = await character('Maelle');
      final gone = await character('Maëlle');
      final one = await track('One');
      final both = await track('Both');
      await edit.setTrackSubjects(one, [gone]);
      await edit.setTrackSubjects(both, [keep, gone]);

      await edit.mergeArtists(keep, [gone]);
      expect(await edit.watchThemeIds(keep).first..sort(), [one, both]..sort());
      expect([for (final a in await edit.subjectsOf(both)) a.id], [keep]);

      final verso = await character('Verso');
      await edit.setTrackSubjects(one, [keep, verso]);
      await edit.deleteArtistIfUnused(verso);
      expect([for (final a in await edit.subjectsOf(one)) a.id], [keep, verso],
          reason: 'a song about them is a use');
      await (db.delete(db.artists)..where((a) => a.id.equals(verso))).go();
      expect([for (final a in await edit.subjectsOf(one)) a.id], [keep]);
    });

    test("the cast: the franchise's characters' songs and the songs about "
        'anyone, with their voices', () async {
      final dal = await franchise('Date A Live');
      final tohka = await character('Tohka', copyright: dal);
      final inoue = await artist('Marina Inoue');
      await copyrights.addVoice(tohka, inoue);
      final mio = await character('Mio');
      final outsider = await character('Somebody else');
      final sung = await track('Sung');
      await credit(sung, tohka);
      final about = await track('About', copyright: dal);
      await edit.setTrackSubjects(about, [mio, tohka]);
      final elsewhere = await track('Elsewhere');
      await edit.setTrackSubjects(elsewhere, [outsider]);

      final (people, links) = await copyrights.watchCast(dal).first;
      expect({for (final p in people) p.name}, {'Tohka', 'Mio'});
      expect(people.firstWhere((p) => p.name == 'Tohka').voices, ['Marina Inoue']);
      expect(
        {for (final l in links) (l.artistId, l.trackId, l.isTheme)},
        {(tohka, sung, false), (tohka, about, true), (mio, about, true)},
      );
    });
  });
}
