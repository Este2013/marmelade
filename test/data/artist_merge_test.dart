import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/services/art/art_store.dart';

/// What merging one artist into another carries across.
///
/// A merge is the way back from a duplicate -- an artist a scan made again, or
/// two spellings of one person -- so it has to bring *everything* the artist that
/// goes had onto the one that stays, or the recovery quietly costs something.
/// It used to move the credits and nothing else: the tags, the links, the
/// picture, the favourite mark, the credits held on albums and the tile on the
/// home page all went with the artist that was deleted. Merging albums has always
/// carried its equivalents, and these are the same rules: nothing the artist that
/// stays already has is overwritten, a blank is filled, and what is a list is
/// added to.
void main() {
  late MarmeladeDatabase db;
  late CatalogWriter writer;
  late EditRepository edit;
  late TagRepository tags;
  late HomeRepository home;
  late CopyrightRepository copyrights;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    final indexer = SearchIndexer(db);
    writer = CatalogWriter(db);
    edit = EditRepository(
      db: db,
      searchIndexer: indexer,
      artStore: ArtStore(Directory.systemTemp),
    );
    tags = TagRepository(db: db, searchIndexer: indexer);
    home = HomeRepository(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: indexer);
  });

  tearDown(() => db.close());

  Future<int> artist(String name) async => (await writer.upsertArtist(name)).id;

  Future<Artist> artistRow(int id) =>
      (db.select(db.artists)..where((a) => a.id.equals(id))).getSingle();

  Future<List<String>> tagNames(int artistId) async {
    final rows = await db.customSelect(
      'SELECT g.name AS name FROM artist_tags at '
      'JOIN tags g ON g.id = at.tag_id WHERE at.artist_id = ?1 ORDER BY g.name',
      variables: [Variable(artistId)],
      readsFrom: {db.artistTags, db.tags},
    ).get();
    return rows.map((r) => r.read<String>('name')).toList();
  }

  Future<List<ArtistLink>> linksOf(int artistId) => (db.select(db.artistLinks)
        ..where((l) => l.artistId.equals(artistId))
        ..orderBy([
          (l) => OrderingTerm.asc(l.sortOrder),
          (l) => OrderingTerm.asc(l.id),
        ]))
      .get();

  Future<int> image(String path) => db.into(db.images).insert(
        ImagesCompanion.insert(
          sha256: path,
          storedPath: path,
          mimeType: 'image/jpeg',
          byteSize: 10,
          kind: ImageKind.userProvided,
        ),
      );

  Future<void> setArtist(int id, ArtistsCompanion values) =>
      (db.update(db.artists)..where((a) => a.id.equals(id))).write(values);

  group('tags', () {
    test('come across, and the artist keeps the ones it had', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final vocaloid = await tags.upsertTag('Vocaloid');
      final live = await tags.upsertTag('Live');
      final japan = await tags.upsertTag('Japan');
      await tags.attach(TagTarget.artist, gone, vocaloid);
      await tags.attach(TagTarget.artist, gone, live);
      await tags.attach(TagTarget.artist, keep, live);
      await tags.attach(TagTarget.artist, keep, japan);

      await edit.mergeArtists(keep, [gone]);

      expect(await tagNames(keep), ['Japan', 'Live', 'Vocaloid']);
    });

    test('still reach the songs, which are credited to the artist that stays '
        'now', () async {
      // An artist's tag is a tag on all of its songs, through the credits. The
      // credits moved before; the tag has to move with them or the songs lose it.
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final vocaloid = await tags.upsertTag('Vocaloid');
      await tags.attach(TagTarget.artist, gone, vocaloid);
      final song = await db.into(db.tracks).insert(
            TracksCompanion.insert(title: 'Song', nameKey: 'song'),
          );
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: song, artistId: gone),
          );

      await edit.mergeArtists(keep, [gone]);

      final reach = await db.customSelect(
        'SELECT tag_id FROM v_track_effective_tags WHERE track_id = ?1',
        variables: [Variable(song)],
      ).get();
      expect(reach.map((r) => r.read<int>('tag_id')), contains(vocaloid));
    });

    test('from every artist merged at once', () async {
      final keep = await artist('Keeper');
      final one = await artist('One');
      final two = await artist('Two');
      await tags.attach(TagTarget.artist, one, await tags.upsertTag('Alpha'));
      await tags.attach(TagTarget.artist, two, await tags.upsertTag('Beta'));

      await edit.mergeArtists(keep, [one, two]);

      expect(await tagNames(keep), ['Alpha', 'Beta']);
    });
  });

  group('links', () {
    test('come across, after the ones the artist already has', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      await edit.addArtistLink(keep, 'https://keeper.example/',
          label: 'Site', kind: LinkKind.website);
      await edit.addArtistLink(gone, 'https://gone.example/videos',
          label: 'Videos', kind: LinkKind.youtube);
      await edit.addArtistLink(gone, 'https://gone.example/shop');

      await edit.mergeArtists(keep, [gone]);

      final links = await linksOf(keep);
      expect(links.map((l) => l.url), [
        'https://keeper.example/',
        'https://gone.example/videos',
        'https://gone.example/shop',
      ]);
      // As they were: the label and the kind of each.
      expect(links[1].label, 'Videos');
      expect(links[1].kind, LinkKind.youtube);
      expect(links[2].label, isNull);
      expect(links[2].kind, LinkKind.other);
    });

    test('keep their order among themselves, and come after the artist\'s own '
        'whatever its own order says', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final mine = (await edit.addArtistLink(keep, 'https://keeper.example/'))!;
      // The artist that stays has put its link well down the list.
      await (db.update(db.artistLinks)..where((l) => l.id.equals(mine)))
          .write(const ArtistLinksCompanion(sortOrder: Value(5)));
      final second = (await edit.addArtistLink(gone, 'https://gone.example/2'))!;
      final first = (await edit.addArtistLink(gone, 'https://gone.example/1'))!;
      await (db.update(db.artistLinks)..where((l) => l.id.equals(first)))
          .write(const ArtistLinksCompanion(sortOrder: Value(0)));
      await (db.update(db.artistLinks)..where((l) => l.id.equals(second)))
          .write(const ArtistLinksCompanion(sortOrder: Value(1)));

      await edit.mergeArtists(keep, [gone]);

      expect((await linksOf(keep)).map((l) => l.url), [
        'https://keeper.example/',
        'https://gone.example/1',
        'https://gone.example/2',
      ]);
    });

    test('are not added again when the artist has them already', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      await edit.addArtistLink(keep, 'https://x.example/a');
      // The same address, with a slash on the end...
      await edit.addArtistLink(gone, 'https://x.example/a/');
      // ...and with space around it. Written straight to the table, because
      // adding a link through the editor trims it: this is how one would look
      // that came in from a bundle somebody edited by hand.
      await db.into(db.artistLinks).insert(
            ArtistLinksCompanion.insert(
              artistId: gone,
              url: '  https://x.example/a  ',
            ),
          );
      await edit.addArtistLink(gone, 'https://x.example/b');

      await edit.mergeArtists(keep, [gone]);

      expect((await linksOf(keep)).map((l) => l.url),
          ['https://x.example/a', 'https://x.example/b']);
    });

    test('that differ only by case are different links', () async {
      // An address is case-sensitive after the host -- a video id, an artist id --
      // so two that differ by case can be two different pages.
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      await edit.addArtistLink(keep, 'https://video.example/watch?v=AbC');
      await edit.addArtistLink(gone, 'https://video.example/watch?v=abc');

      await edit.mergeArtists(keep, [gone]);

      expect(await linksOf(keep), hasLength(2));
    });

    test('that several artists merged at once share are added once', () async {
      final keep = await artist('Keeper');
      final one = await artist('One');
      final two = await artist('Two');
      await edit.addArtistLink(one, 'https://shared.example/');
      await edit.addArtistLink(two, 'https://shared.example/');

      await edit.mergeArtists(keep, [one, two]);

      expect(await linksOf(keep), hasLength(1));
    });
  });

  group('what the artist knows about itself', () {
    test('a picture, a description and a kind come across where the artist '
        'that stays has none', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final portrait = await image('gone.jpg');
      await setArtist(
        gone,
        ArtistsCompanion(
          imageId: Value(portrait),
          description: const Value('Plays the harp.'),
          kind: const Value(ArtistKind.group),
        ),
      );

      await edit.mergeArtists(keep, [gone]);

      final kept = await artistRow(keep);
      expect(kept.imageId, portrait);
      expect(kept.description, 'Plays the harp.');
      expect(kept.kind, ArtistKind.group);
    });

    test('nothing the artist that stays has is overwritten', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final mine = await image('keeper.jpg');
      final theirs = await image('gone.jpg');
      await setArtist(
        keep,
        ArtistsCompanion(
          imageId: Value(mine),
          description: const Value('Mine.'),
          kind: const Value(ArtistKind.person),
        ),
      );
      await setArtist(
        gone,
        ArtistsCompanion(
          imageId: Value(theirs),
          description: const Value('Theirs.'),
          kind: const Value(ArtistKind.group),
        ),
      );

      await edit.mergeArtists(keep, [gone]);

      final kept = await artistRow(keep);
      expect(kept.imageId, mine);
      expect(kept.description, 'Mine.');
      expect(kept.kind, ArtistKind.person);
    });

    test('a description that is only blank space counts as none', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      await setArtist(keep, const ArtistsCompanion(description: Value('   ')));
      await setArtist(gone, const ArtistsCompanion(description: Value('Real.')));

      await edit.mergeArtists(keep, [gone]);

      expect((await artistRow(keep)).description, 'Real.');
    });

    test('nothing is taken from an artist that has nothing to give', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      await setArtist(keep, const ArtistsCompanion(description: Value('   ')));

      await edit.mergeArtists(keep, [gone]);

      // Left as it was, rather than rewritten to nothing.
      expect((await artistRow(keep)).description, '   ');
    });

    test('a favourite stays a favourite, from either side', () async {
      final fromThem = await artist('Keeper A');
      final goneFavourite = await artist('Gone A');
      await setArtist(goneFavourite, const ArtistsCompanion(isFavorite: Value(true)));

      final fromMe = await artist('Keeper B');
      final goneOrdinary = await artist('Gone B');
      await setArtist(fromMe, const ArtistsCompanion(isFavorite: Value(true)));

      final neither = await artist('Keeper C');
      final goneToo = await artist('Gone C');

      await edit.mergeArtists(fromThem, [goneFavourite]);
      await edit.mergeArtists(fromMe, [goneOrdinary]);
      await edit.mergeArtists(neither, [goneToo]);

      expect((await artistRow(fromThem)).isFavorite, isTrue);
      expect((await artistRow(fromMe)).isFavorite, isTrue);
      expect((await artistRow(neither)).isFavorite, isFalse);
    });

    test('are taken from the first artist that has them when several are '
        'merged at once', () async {
      final keep = await artist('Keeper');
      final one = await artist('One');
      final two = await artist('Two');
      final first = await image('one.jpg');
      final second = await image('two.jpg');
      await setArtist(one, ArtistsCompanion(imageId: Value(first)));
      await setArtist(two, ArtistsCompanion(imageId: Value(second)));

      await edit.mergeArtists(keep, [one, two]);

      // The second one finds the place filled by then, and leaves it.
      expect((await artistRow(keep)).imageId, first);
    });
  });

  group('the places the artist had', () {
    Future<List<({int id, String kind, int? ref})>> tiles() async {
      final rows = await db.customSelect(
        'SELECT id, kind, ref_id FROM home_items ORDER BY id',
        readsFrom: {db.homeItems},
      ).get();
      return [
        for (final row in rows)
          (
            id: row.read<int>('id'),
            kind: row.read<String>('kind'),
            ref: row.read<int?>('ref_id'),
          ),
      ];
    }

    test('on the home page point at the artist that stays', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final other = await artist('Other');
      final section = await home.addSection(title: 'Mine');
      final tile = await home.addItem(
          sectionId: section, kind: HomeItemKind.artist, refId: gone);
      final untouched = await home.addItem(
          sectionId: section, kind: HomeItemKind.artist, refId: other);

      await edit.mergeArtists(keep, [gone]);

      final found = {for (final t in await tiles()) t.id: t.ref};
      expect(found[tile], keep, reason: 'the tile follows the artist');
      expect(found[untouched], other, reason: 'another artist is left alone');
    });

    test('on the home page: only an artist\'s tile moves, not an album\'s with '
        'the same number', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final section = await home.addSection(title: 'Mine');
      // An album whose id happens to be the artist's: a different thing.
      final albumTile = await home.addItem(
          sectionId: section, kind: HomeItemKind.album, refId: gone);

      await edit.mergeArtists(keep, [gone]);

      final found = {for (final t in await tiles()) t.id: t.ref};
      expect(found[albumTile], gone);
    });

    group('two tiles for what is now one artist', () {
      /// The artist tiles, as (id, section, collection they are in, artist).
      Future<List<({int id, int section, int? parent, int? ref})>>
          artistTiles() async {
        final rows = await db.customSelect(
          "SELECT id, section_id, parent_id, ref_id FROM home_items "
          "WHERE kind = 'artist' ORDER BY id",
          readsFrom: {db.homeItems},
        ).get();
        return [
          for (final row in rows)
            (
              id: row.read<int>('id'),
              section: row.read<int>('section_id'),
              parent: row.read<int?>('parent_id'),
              ref: row.read<int?>('ref_id'),
            ),
        ];
      }

      Future<int> tile(int section, int artistId, {int? inCollection}) =>
          home.addItem(
            sectionId: section,
            parentId: inCollection,
            kind: HomeItemKind.artist,
            refId: artistId,
          );

      Future<int> collection(int section, String label) => home.addItem(
            sectionId: section,
            kind: HomeItemKind.collection,
            label: label,
          );

      test('in one section are one tile, and it is the one that stayed',
          () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        await tile(section, gone);
        final stays = await tile(section, keep);

        await edit.mergeArtists(keep, [gone]);

        expect([for (final t in await artistTiles()) (t.id, t.ref)],
            [(stays, keep)]);
      });

      test('whichever comes first on the page', () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        final stays = await tile(section, keep);
        await tile(section, gone);

        await edit.mergeArtists(keep, [gone]);

        expect([for (final t in await artistTiles()) (t.id, t.ref)],
            [(stays, keep)]);
      });

      test('in different sections are two: that is a page somebody arranged',
          () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final first = await home.addSection(title: 'First');
        final second = await home.addSection(title: 'Second');
        await tile(first, gone);
        await tile(second, keep);

        await edit.mergeArtists(keep, [gone]);

        final found = await artistTiles();
        expect(found.map((t) => t.ref), [keep, keep]);
        expect(found.map((t) => t.section), [first, second]);
      });

      test('in one collection are one tile', () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        final faves = await collection(section, 'Faves');
        await tile(section, gone, inCollection: faves);
        final stays = await tile(section, keep, inCollection: faves);

        await edit.mergeArtists(keep, [gone]);

        final found = await artistTiles();
        expect([for (final t in found) (t.id, t.ref, t.parent)],
            [(stays, keep, faves)]);
      });

      test('in two collections of one section are two', () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        final faves = await collection(section, 'Faves');
        final others = await collection(section, 'Others');
        await tile(section, gone, inCollection: faves);
        await tile(section, keep, inCollection: others);

        await edit.mergeArtists(keep, [gone]);

        final found = await artistTiles();
        expect(found.map((t) => (t.ref, t.parent)),
            [(keep, faves), (keep, others)]);
      });

      test('one on the page and one in a collection of it are two', () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        final faves = await collection(section, 'Faves');
        await tile(section, gone);
        await tile(section, keep, inCollection: faves);

        await edit.mergeArtists(keep, [gone]);

        final found = await artistTiles();
        expect(found.map((t) => (t.ref, t.parent)), [(keep, null), (keep, faves)]);
      });

      test('from several artists merged at once are one, where the artist that '
          'stays had none', () async {
        final keep = await artist('Keeper');
        final one = await artist('One');
        final two = await artist('Two');
        final section = await home.addSection(title: 'Mine');
        final first = await tile(section, one);
        await tile(section, two);

        await edit.mergeArtists(keep, [one, two]);

        // The first of them is the one that made the place its own.
        expect([for (final t in await artistTiles()) (t.id, t.ref)],
            [(first, keep)]);
      });

      test('that the artist that stays had on its own are left as they were',
          () async {
        // Two of the same artist in a section, before any merge: arranged, or
        // at least not something a merge has the right to tidy.
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        await tile(section, keep);
        await tile(section, keep);
        final elsewhere = await home.addSection(title: 'Elsewhere');
        await tile(elsewhere, gone);

        await edit.mergeArtists(keep, [gone]);

        expect((await artistTiles()).map((t) => (t.section, t.ref)),
            [(section, keep), (section, keep), (elsewhere, keep)]);
      });

      test('are not mistaken for an album that has the number of one of the '
          'artists', () async {
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        final stays = await tile(section, keep);
        await tile(section, gone);
        // Albums whose numbers happen to be the artists': different things.
        final sameAsKept = await home.addItem(
            sectionId: section, kind: HomeItemKind.album, refId: keep);
        final sameAsGone = await home.addItem(
            sectionId: section, kind: HomeItemKind.album, refId: gone);

        await edit.mergeArtists(keep, [gone]);

        // The artist's duplicate goes; the albums' tiles are not artist tiles,
        // so they neither count as the survivor's nor go with the other's.
        expect([for (final t in await artistTiles()) (t.id, t.ref)],
            [(stays, keep)]);
        final albums = await db.customSelect(
          "SELECT id, ref_id FROM home_items WHERE kind = 'album' ORDER BY id",
          readsFrom: {db.homeItems},
        ).get();
        expect(
          [for (final r in albums) (r.read<int>('id'), r.read<int>('ref_id'))],
          [(sameAsKept, keep), (sameAsGone, gone)],
        );
      });

      test('are not mistaken for an album tile that is all the artist that '
          'stays has', () async {
        // Only an artist's tile makes a place the survivor's own: an album
        // with the survivor's number does not, so the tile that is moving
        // across is not a duplicate of anything.
        final keep = await artist('Keeper');
        final gone = await artist('Gone');
        final section = await home.addSection(title: 'Mine');
        await home.addItem(
            sectionId: section, kind: HomeItemKind.album, refId: keep);
        final moved = await tile(section, gone);

        await edit.mergeArtists(keep, [gone]);

        expect([for (final t in await artistTiles()) (t.id, t.ref)],
            [(moved, keep)]);
      });
    });

    test('on albums are credited to the artist that stays', () async {
      final keep = await artist('Keeper');
      final gone = await artist('Gone');
      final onlyGone = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Only Gone', nameKey: 'only gone'),
          );
      final both = await db.into(db.albums).insert(
            AlbumsCompanion.insert(title: 'Both', nameKey: 'both'),
          );
      await db.into(db.albumCredits).insert(
          AlbumCreditsCompanion.insert(albumId: onlyGone, artistId: gone));
      await db.into(db.albumCredits).insert(
          AlbumCreditsCompanion.insert(albumId: both, artistId: gone));
      await db.into(db.albumCredits).insert(
          AlbumCreditsCompanion.insert(albumId: both, artistId: keep));

      await edit.mergeArtists(keep, [gone]);

      final credits = await db.select(db.albumCredits).get();
      expect(
        {for (final c in credits) (c.albumId, c.artistId)},
        {(onlyGone, keep), (both, keep)},
      );
      // The one both held is one credit, not two.
      expect(credits.where((c) => c.albumId == both), hasLength(1));
    });
  });

  group('characters and the people who play them', () {
    Future<int> character(String name, {int? franchise}) async {
      final id = await artist(name);
      await copyrights.defineCharacter(id);
      if (franchise != null) await copyrights.setCharacterCopyright(id, franchise);
      return id;
    }

    /// Who plays [characterId], in the order they are listed.
    Future<List<int>> actorsOf(int characterId) async => [
          for (final v in await (db.select(db.characterVoices)
                ..where((t) => t.characterId.equals(characterId))
                ..orderBy([
                  (t) => OrderingTerm.asc(t.sortOrder),
                  (t) => OrderingTerm.asc(t.id),
                ]))
              .get())
            v.actorId,
        ];

    Future<String> searchText(SearchEntity entity, int id) async {
      final row = await db.customSelect(
        'SELECT title, aliases, secondary FROM $ftsTokenTable '
        'WHERE entity_type = ?1 AND entity_id = ?2',
        variables: [Variable(entity.key), Variable('$id')],
      ).getSingle();
      return '${row.read<String>('title')} ${row.read<String>('aliases')} '
          '${row.read<String>('secondary')}';
    }

    test('the roles a person played come across, and one the artist that '
        'stays already plays is one role, not two', () async {
      final keep = await artist('Aoi Yuki');
      final gone = await artist('Yuki Aoi');
      final madoka = await character('Madoka Kaname');
      final homura = await character('Homura Akemi');
      final sayaka = await character('Sayaka Miki');
      await copyrights.addVoice(madoka, gone);
      await copyrights.addVoice(homura, gone);
      await copyrights.addVoice(homura, keep);
      await copyrights.addVoice(sayaka, keep);

      await edit.mergeArtists(keep, [gone]);

      expect(await actorsOf(madoka), [keep]);
      expect(await actorsOf(homura), [keep]);
      expect(await actorsOf(sayaka), [keep]);
      expect(
        (await copyrights.watchRoles(keep).first).map((c) => c.name),
        ['Homura Akemi', 'Madoka Kaname', 'Sayaka Miki'],
      );
    });

    test('a role keeps its place among the other voices of its character',
        () async {
      final keep = await artist('Aoi Yuki');
      final gone = await artist('Yuki Aoi');
      final other = await artist('Other Voice');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, other);
      await copyrights.addVoice(madoka, gone);

      await edit.mergeArtists(keep, [gone]);

      expect(await actorsOf(madoka), [other, keep]);
    });

    test('the people who played a character come across, after the ones the '
        'character that stays already has', () async {
      final keep = await character('Madoka Kaname');
      final gone = await character('Kaname Madoka');
      final one = await artist('One');
      final two = await artist('Two');
      final three = await artist('Three');
      final four = await artist('Four');
      await copyrights.addVoice(keep, one);
      await copyrights.addVoice(keep, four);
      await copyrights.addVoice(gone, three);
      await copyrights.addVoice(gone, two);
      await copyrights.addVoice(gone, one);

      await edit.mergeArtists(keep, [gone]);

      // Their own order, after what was there; and one is not listed twice.
      expect(await actorsOf(keep), [one, four, three, two]);
    });

    test('a character that is merged into the person who plays it is not '
        'its own voice', () async {
      final person = await artist('Aoi Yuki');
      final role = await character('Aoi Yuki (character)');
      await copyrights.addVoice(role, person);

      await edit.mergeArtists(person, [role]);

      expect(await db.select(db.characterVoices).get(), isEmpty);
    });

    test('and nor is a person merged into the character they play', () async {
      final role = await character('Madoka Kaname');
      final person = await artist('Madoka Kaname (person)');
      await copyrights.addVoice(role, person);

      await edit.mergeArtists(role, [person]);

      expect(await db.select(db.characterVoices).get(), isEmpty);
    });

    test('the franchise comes across where the artist that stays has none',
        () async {
      final madoka = (await copyrights.create('Madoka'))!;
      final keep = await character('Madoka Kaname');
      final gone = await character('Kaname Madoka', franchise: madoka);

      await edit.mergeArtists(keep, [gone]);

      expect((await artistRow(keep)).copyrightId, madoka);
    });

    test('and is not taken over the one it has', () async {
      final madoka = (await copyrights.create('Madoka'))!;
      final fate = (await copyrights.create('Fate'))!;
      final keep = await character('Madoka Kaname', franchise: madoka);
      final gone = await character('Kaname Madoka', franchise: fate);

      await edit.mergeArtists(keep, [gone]);

      expect((await artistRow(keep)).copyrightId, madoka);
    });

    test('the franchise of what stays lists it once the merge has made it a '
        'character', () async {
      // A former character -- its franchise was kept when it was changed away --
      // takes the kind of the one that goes, so what lists characters has to be
      // told about it as well as about the one that goes.
      final madoka = (await copyrights.create('Madoka'))!;
      final keep = await character('Madoka Kaname', franchise: madoka);
      await copyrights.setArtistKind(keep, ArtistKind.unknown);
      final gone = await character('Kaname Madoka');
      expect(await searchText(SearchEntity.copyright, madoka),
          isNot(contains('Madoka Kaname')));

      await edit.mergeArtists(keep, [gone]);

      expect((await artistRow(keep)).kind, ArtistKind.character);
      expect(await searchText(SearchEntity.copyright, madoka),
          contains('Madoka Kaname'));
    });

    test('a character is still one afterwards, with its franchise and voice, '
        'when what stays was just an artist', () async {
      final madoka = (await copyrights.create('Madoka'))!;
      final keep = await artist('Madoka Kaname');
      final gone = await character('Kaname Madoka', franchise: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(gone, aoi);

      await edit.mergeArtists(keep, [gone]);

      final found = (await copyrights.watchCharacter(keep).first)!;
      expect(found.copyrightName, 'Madoka');
      expect(found.voices.map((v) => v.name), ['Aoi Yuki']);
    });

    test('the search text of the franchise and of the people who play it '
        'names the artist that stays, not the one that went', () async {
      final madoka = (await copyrights.create('Madoka'))!;
      final keep = await character('Madoka Kaname', franchise: madoka);
      final gone = await character('Kaname Madoka', franchise: madoka);
      final aoi = await artist('Aoi Yuki');
      await copyrights.addVoice(gone, aoi);
      expect(await searchText(SearchEntity.copyright, madoka),
          contains('Kaname Madoka'));
      expect(await searchText(SearchEntity.artist, aoi),
          contains('Kaname Madoka'));

      await edit.mergeArtists(keep, [gone]);

      final franchiseText = await searchText(SearchEntity.copyright, madoka);
      expect(franchiseText, contains('Madoka Kaname'));
      // "Kaname Madoka" is an other name of the keeper's now, but it is not a
      // character: what lists characters names the one that is left.
      expect(franchiseText, isNot(contains('Kaname Madoka')));
      final voiceText = await searchText(SearchEntity.artist, aoi);
      expect(voiceText, contains('Madoka Kaname'));
      expect(voiceText, isNot(contains('Kaname Madoka')));
    });
  });

  test('all of it at once, and nothing of the artist that went is left',
      () async {
    final keep = await artist('Keeper');
    final gone = await artist('Gone');
    await tags.attach(TagTarget.artist, gone, await tags.upsertTag('Tagged'));
    await edit.addArtistLink(gone, 'https://gone.example/');
    await edit.addArtistAlias(gone, 'Another Spelling');

    await edit.mergeArtists(keep, [gone]);

    expect(await tagNames(keep), ['Tagged']);
    expect((await linksOf(keep)).map((l) => l.url), ['https://gone.example/']);
    expect(
      (await db.select(db.artistAliases).get()).map((a) => a.alias),
      unorderedEquals(['Gone', 'Another Spelling']),
    );
    expect(await db.select(db.artists).get(), hasLength(1));
    expect(await db.select(db.artistTags).get(), hasLength(1));
    expect(await db.select(db.artistLinks).get(), hasLength(1));
  });
}
