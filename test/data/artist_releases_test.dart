import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/catalog_writer.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';

/// The releases of an artist who plays fictional characters.
///
/// The twin of `artist_tracks_test.dart`. An anime soundtrack credits "Madoka
/// Kaname", and the person who sings her has a page of their own whose
/// "All tracks" lists her songs too. Its Releases row used to list only the
/// albums the person's own credits are on, so a character's single was a song on
/// their page and its album was not. It now lists the characters' albums as well
/// -- and only that way round: a character's page lists the character's albums
/// and does not take on every album of whoever plays it.
///
/// The Releases row, the "N releases" headline over it and the count beside an
/// artist's name in a search all read one view (`v_artist_albums`), and they are
/// checked together here because the point is that they cannot disagree.
void main() {
  late MarmeladeDatabase db;
  late CatalogWriter writer;
  late CopyrightRepository copyrights;
  late LibraryRepository library;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    writer = CatalogWriter(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: SearchIndexer(db));
    library = LibraryRepository(db);
  });

  tearDown(() => db.close());

  Future<int> person(String name) async => (await writer.upsertArtist(name)).id;

  Future<int> character(String name) async {
    final id = await person(name);
    await copyrights.defineCharacter(id);
    return id;
  }

  /// A song, credited to each of [by], on [albumId] when it is on one.
  Future<int> song(String title, {required List<int> by, int? albumId}) async {
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: title,
          nameKey: title.toLowerCase(),
          albumId: Value(albumId),
        ));
    for (final artist in by) {
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: id, artistId: artist),
          );
    }
    return id;
  }

  /// An album, credited as [by] on the album itself -- as an album's artist is,
  /// which is not the same thing as a credit on one of its songs.
  Future<int> album(String title, {int? year, int? by}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            releaseYear: Value(year),
            albumArtistId: Value(by),
          ));

  /// The albums in an artist's Releases row, by id and in the row's own order.
  Future<List<int>> onTheRowOf(int artistId) async => [
        for (final card in await library.watchArtistAlbums(artistId).first)
          card.id,
      ];

  /// The artist's card in the artists list, with the count it prints.
  Future<ArtistCard?> cardOf(int artistId) async => (await library
          .watchArtists(ids: [artistId], withTracksOnly: false)
          .first)
      .firstOrNull;

  group('their Releases row', () {
    test('lists the albums of the characters they play beside their own',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final solo = await album('Solo');
      final ost = await album('Original Soundtrack');
      final other = await album('Somebody Else\'s');
      await song('Kimi no Namae', by: [aoi], albumId: solo);
      await song('Magia', by: [madoka], albumId: ost);
      await song('Elsewhere', by: [await person('Kalafina')], albumId: other);

      final row = await onTheRowOf(aoi);

      expect(row.toSet(), {solo, ost});
      expect(row, isNot(contains(other)));
    });

    test('lists an album once however it arrives', () async {
      // Their own song, a character's song and the album's own artist -- three
      // ways in, one release.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final both = await album('Both', by: aoi);
      await song('Mine', by: [aoi], albumId: both);
      await song('Hers', by: [madoka], albumId: both);

      expect(await onTheRowOf(aoi), [both]);
    });

    test('lists a character\'s album once when it is filed under the character '
        'and has the character\'s songs on it', () async {
      // The usual shape of a character's album, and two of the view's routes
      // arrive at it: it is the character's album, and the songs on it are on
      // the page.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final ost = await album('Madoka Soundtrack', by: madoka);
      await song('Magia', by: [madoka], albumId: ost);
      await song('Credens Justitiam', by: [madoka], albumId: ost);

      expect(await onTheRowOf(aoi), [ost]);
    });

    test('lists the albums of every character they play', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      final sayaka = await character('Sayaka Miki');
      await copyrights.addVoice(madoka, aoi);
      await copyrights.addVoice(sayaka, aoi);
      final first = await album('Madoka\'s');
      final second = await album('Sayaka\'s');
      await song('Magia', by: [madoka], albumId: first);
      await song('Credens Justitiam', by: [sayaka], albumId: second);

      expect((await onTheRowOf(aoi)).toSet(), {first, second});
    });

    test('lists an album credited to a character whose songs are credited to '
        'somebody else', () async {
      // A character's single, filed under the character as the album's artist
      // while its songs name only the people who performed them.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final single = await album('Character Single', by: madoka);
      await song('Performed by others', by: [await person('Kalafina')], albumId: single);

      expect(await onTheRowOf(aoi), [single]);
    });

    test('still lists an album they are the album artist of and nothing on it '
        'is credited to them', () async {
      // The row has always said so; the count beside their name now agrees.
      final aoi = await person('Aoi Yuki');
      final mine = await album('Mine', by: aoi);
      await song('Credited to a guest', by: [await person('Guest')], albumId: mine);

      expect(await onTheRowOf(aoi), [mine]);
    });

    test('leaves out a character\'s song that is on no album', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('A loose single', by: [madoka]);

      expect(await onTheRowOf(aoi), isEmpty);
    });

    test('is in the order a row lists releases: newest first, then by title',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final old = await album('Old', year: 2009);
      final newest = await album('Newest', year: 2014);
      final middle = await album('Middle', year: 2011);
      await song('One', by: [aoi], albumId: old);
      await song('Two', by: [madoka], albumId: newest);
      await song('Three', by: [madoka], albumId: middle);

      // Whoever each album is credited to.
      expect(await onTheRowOf(aoi), [newest, middle, old]);
    });

    test('is not taken from a character: a character\'s row is its own '
        'albums', () async {
      // The other way round is not true. The person's own albums are not the
      // character's, however many of them there are.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final hers = await album('Hers');
      final sung = await album('Sung');
      await song('Own', by: [aoi], albumId: hers);
      await song('Magia', by: [madoka], albumId: sung);
      await album('Credited to her', by: aoi);

      expect(await onTheRowOf(madoka), [sung]);
    });

    test('has the characters\' albums for each of several voices, and not '
        'each other\'s own', () async {
      final aoi = await person('Aoi Yuki');
      final ai = await person('Ai Kayano');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await copyrights.addVoice(madoka, ai);
      final sung = await album('Sung');
      final hers = await album('Hers');
      final theirs = await album('Theirs');
      await song('Magia', by: [madoka], albumId: sung);
      await song('Own', by: [aoi], albumId: hers);
      await song('Other', by: [ai], albumId: theirs);

      expect((await onTheRowOf(aoi)).toSet(), {sung, hers});
      expect((await onTheRowOf(ai)).toSet(), {sung, theirs});
    });

    test('is only the characters\' albums while they are characters',
        () async {
      // Changing the kind away keeps the voice link -- so that changing it back
      // forgets nothing -- but a person is nobody's role.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final byTrack = await album('By a song');
      final byArtist = await album('By its artist', by: madoka);
      await song('Magia', by: [madoka], albumId: byTrack);
      expect((await onTheRowOf(aoi)).toSet(), {byTrack, byArtist});

      await copyrights.setArtistKind(madoka, ArtistKind.person);
      expect(await onTheRowOf(aoi), isEmpty);

      await copyrights.setArtistKind(madoka, ArtistKind.character);
      expect((await onTheRowOf(aoi)).toSet(), {byTrack, byArtist});
    });

    test('goes one step and no further', () async {
      // Whoever plays a character is given the character's albums. A character
      // played by another character does not hand its own characters' on --
      // however the album is the inner one's: by a song on it, or by being the
      // album's artist.
      final aoi = await person('Aoi Yuki');
      final outer = await character('Outer');
      final inner = await character('Inner');
      await copyrights.addVoice(outer, aoi);
      await copyrights.addVoice(inner, outer);
      final outerAlbum = await album('Outer\'s');
      final innerBySong = await album('Inner\'s, by a song');
      final innerByArtist = await album('Inner\'s, by its artist', by: inner);
      await song('Outer\'s', by: [outer], albumId: outerAlbum);
      await song('Inner\'s', by: [inner], albumId: innerBySong);

      expect(await onTheRowOf(aoi), [outerAlbum]);
      expect((await onTheRowOf(outer)).toSet(),
          {outerAlbum, innerBySong, innerByArtist});
    });

    test('has no albums of a character nobody plays', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await song('Magia', by: [madoka], albumId: await album('Soundtrack'));

      expect(await onTheRowOf(aoi), isEmpty);
    });
  });

  group('while the page is open', () {
    /// What the row listed each time it was drawn.
    Future<List<List<int>>> watching(
      int artistId,
      Future<void> Function() change,
    ) async {
      final seen = <List<int>>[];
      final sub = library
          .watchArtistAlbums(artistId)
          .listen((albums) => seen.add([for (final a in albums) a.id]));
      await pumpEventQueue();
      await change();
      await pumpEventQueue();
      await sub.cancel();
      return seen;
    }

    test('a voice made for a character brings its albums into the row',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      final ost = await album('Soundtrack');
      await song('Magia', by: [madoka], albumId: ost);

      final seen = await watching(aoi, () => copyrights.addVoice(madoka, aoi));

      expect(seen.first, isEmpty);
      expect(seen.last, [ost]);
    });

    test('and one taken away takes them out again', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final ost = await album('Soundtrack');
      await song('Magia', by: [madoka], albumId: ost);

      final seen =
          await watching(aoi, () => copyrights.removeVoice(madoka, aoi));

      expect(seen.first, [ost]);
      expect(seen.last, isEmpty);
    });

    test('a character changed back to a person takes its albums out',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final ost = await album('Soundtrack');
      await song('Magia', by: [madoka], albumId: ost);

      final seen = await watching(
        aoi,
        () => copyrights.setArtistKind(madoka, ArtistKind.person),
      );

      expect(seen.first, [ost]);
      expect(seen.last, isEmpty);
    });

    test('an album given to a character the artist plays joins the row',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final single = await album('Character Single');

      final seen = await watching(
        aoi,
        () => (db.update(db.albums)..where((a) => a.id.equals(single)))
            .write(AlbumsCompanion(albumArtistId: Value(madoka))),
      );

      expect(seen.first, isEmpty);
      expect(seen.last, [single]);
    });
  });

  group('the count beside their name', () {
    test('counts the characters\' releases with their own, each once',
        () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final own = await album('Own');
      final sung = await album('Sung');
      final both = await album('Both');
      await song('Own', by: [aoi], albumId: own);
      await song('Sung', by: [madoka], albumId: sung);
      await song('Mine', by: [aoi], albumId: both);
      await song('Hers', by: [madoka], albumId: both);

      // The same number the row lists.
      expect((await cardOf(aoi))!.albumCount, 3);
      expect(await onTheRowOf(aoi), hasLength(3));
    });

    test('counts a character\'s album once when it is filed under the character '
        'and has the character\'s songs on it', () async {
      // Two routes to the same album: a count that added them up would say two.
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final ost = await album('Madoka Soundtrack', by: madoka);
      await song('Magia', by: [madoka], albumId: ost);

      expect((await cardOf(aoi))!.albumCount, 1);
      expect((await cardOf(madoka))!.albumCount, 1);
    });

    test('counts a character\'s own releases only', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Own', by: [aoi], albumId: await album('Own'));
      await song('Sung', by: [madoka], albumId: await album('Sung'));

      expect((await cardOf(madoka))!.albumCount, 1);
    });

    test('counts an album they are the album artist of, as the row lists it',
        () async {
      final aoi = await person('Aoi Yuki');
      await album('Mine', by: aoi);

      expect((await cardOf(aoi))!.albumCount, 1);
      expect(await onTheRowOf(aoi), hasLength(1));
    });

    test('counts nothing for a song on no album', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      await song('Loose', by: [aoi]);
      await song('Looser', by: [madoka]);

      expect((await cardOf(aoi))!.albumCount, 0);
    });

    test('is the length of the row for everybody in a mixed library', () async {
      final aoi = await person('Aoi Yuki');
      final ai = await person('Ai Kayano');
      final nobody = await person('Nobody Special');
      final madoka = await character('Madoka Kaname');
      final homura = await character('Homura Akemi');
      await copyrights.addVoice(madoka, aoi);
      await copyrights.addVoice(madoka, ai);
      await copyrights.addVoice(homura, ai);
      final a = await album('A', by: aoi);
      final b = await album('B', by: homura);
      final c = await album('C');
      final d = await album('D');
      await song('1', by: [aoi, madoka], albumId: a);
      await song('2', by: [madoka], albumId: c);
      await song('3', by: [homura, ai], albumId: d);
      await song('4', by: [nobody], albumId: b);
      await song('5', by: [nobody]);

      for (final id in [aoi, ai, nobody, madoka, homura]) {
        expect(
          (await cardOf(id))!.albumCount,
          (await onTheRowOf(id)).length,
          reason: 'artist $id: the count and the row are one fact',
        );
      }
    });

    test('follows a voice as it is made', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await song('Sung', by: [madoka], albumId: await album('Soundtrack'));

      final seen = <int>[];
      final sub = library.watchArtists(ids: [aoi], withTracksOnly: false).listen(
            (cards) => seen.add(cards.single.albumCount),
          );
      await pumpEventQueue();
      await copyrights.addVoice(madoka, aoi);
      await pumpEventQueue();
      await sub.cancel();

      expect(seen.first, 0);
      expect(seen.last, 1);
    });

    test('follows an album being given to a character they play', () async {
      final aoi = await person('Aoi Yuki');
      final madoka = await character('Madoka Kaname');
      await copyrights.addVoice(madoka, aoi);
      final single = await album('Character Single');

      final seen = <int>[];
      final sub = library.watchArtists(ids: [aoi], withTracksOnly: false).listen(
            (cards) => seen.add(cards.single.albumCount),
          );
      await pumpEventQueue();
      await (db.update(db.albums)..where((a) => a.id.equals(single)))
          .write(AlbumsCompanion(albumArtistId: Value(madoka)));
      await pumpEventQueue();
      await sub.cancel();

      expect(seen.first, 0);
      expect(seen.last, 1);
    });
  });
}
