import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/playlist_repository.dart';
import 'package:marmelade/data/repositories/search_repository.dart';
import 'package:marmelade/data/repositories/smart_playlist_resolver.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';

/// Smart playlists, against a real schema.
///
/// A smart playlist stores no tracks: it is a query plus the library, evaluated
/// now. So the thing worth testing is that the evaluation agrees with the rest
/// of the app -- the same credit splitting, the same cascaded tags -- and that
/// a query nobody can parse does not take a page down with it.
void main() {
  late MarmeladeDatabase db;
  late PlaylistRepository playlists;
  late SmartPlaylistResolver resolver;
  late CopyrightRepository copyrights;
  int? cachedFolderId;
  var fileCounter = 0;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    cachedFolderId = null;
    fileCounter = 0;
    await db.customSelect('SELECT 1').get();
    final indexer = SearchIndexer(db);
    copyrights = CopyrightRepository(db: db, searchIndexer: indexer);
    final search = SearchRepository(
      db: db,
      library: LibraryRepository(db),
      tags: TagRepository(db: db, searchIndexer: indexer),
      playlists: PlaylistRepository(db: db, searchIndexer: indexer),
      copyrights: copyrights,
    );
    resolver = SmartPlaylistResolver(
      db: db,
      searchTracks: (query, {int limit = 20000}) =>
          search.trackIdsMatching(query, limit: limit),
    );
    playlists = PlaylistRepository(
      db: db,
      searchIndexer: indexer,
      smart: resolver,
    );
  });

  tearDown(() => db.close());

  Future<int> artist(String name, {String? alias}) async {
    final id = await db.into(db.artists).insert(ArtistsCompanion.insert(
          name: name,
          nameKey: name.toLowerCase(),
        ));
    if (alias != null) {
      await db.into(db.artistAliases).insert(ArtistAliasesCompanion.insert(
            artistId: id,
            alias: alias,
            aliasKey: alias.toLowerCase(),
          ));
    }
    return id;
  }

  Future<int> album(
    String title, {
    int? year,
    AlbumKind kind = AlbumKind.album,
    bool isVariousArtists = false,
  }) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            releaseYear: Value(year),
            kind: Value(kind),
            isVariousArtists: Value(isVariousArtists),
          ));

  Future<int> track(
    String title, {
    List<int> credits = const [],
    int? albumId,
    int? year,
    int? rating,
    int playCount = 0,
    DateTime? addedAt,
    DateTime? lastPlayedAt,
    bool isFavorite = false,
    bool isVerified = false,
  }) async {
    final id = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: title,
          nameKey: title.toLowerCase(),
          albumId: Value(albumId),
          releaseYear: Value(year),
          rating: Value(rating),
          playCount: Value(playCount),
          lastPlayedAt: Value(lastPlayedAt),
          addedAt: addedAt == null ? const Value.absent() : Value(addedAt),
          isFavorite: Value(isFavorite),
          isVerified: Value(isVerified),
        ));
    for (final artistId in credits) {
      await db.into(db.trackCredits).insert(
            TrackCreditsCompanion.insert(trackId: id, artistId: artistId),
          );
    }
    return id;
  }

  /// A media file for a track, so `is:Lossless`/`is:Missing` have something
  /// to look at -- neither is a column on the track itself.
  Future<void> file(
    int trackId, {
    bool lossless = false,
    FileStatus status = FileStatus.present,
  }) async {
    final folderId = cachedFolderId ??= await db.into(db.libraryFolders).insert(
          LibraryFoldersCompanion.insert(path: '/music'),
        );
    final n = fileCounter++;
    await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
          folderId: folderId,
          relativePath: 'track-$trackId-$n.flac',
          fileName: 'track-$trackId-$n.flac',
          extension: 'flac',
          sizeBytes: 1000,
          modifiedAt: DateTime.utc(2024),
          lossless: Value(lossless),
          status: Value(status),
          trackId: Value(trackId),
        ));
  }

  Future<int> tagged(int trackId, String name, {int? albumId}) async {
    final tagId = await db.into(db.tags).insert(
          TagsCompanion.insert(name: name, nameKey: name.toLowerCase()),
        );
    if (albumId != null) {
      await db.into(db.albumTags).insert(
            AlbumTagsCompanion.insert(albumId: albumId, tagId: tagId),
          );
    } else {
      await db.into(db.trackTags).insert(
            TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
          );
    }
    return tagId;
  }

  /// A franchise, with another title it goes by when [alias] is given.
  Future<int> franchise(String name, {String? alias}) async {
    final id = (await copyrights.create(name))!;
    if (alias != null) await copyrights.addAlias(id, alias);
    return id;
  }

  /// A fictional character, in [inFranchise] when one is given.
  Future<int> character(
    String name, {
    int? inFranchise,
    String? alias,
  }) async {
    final id = await artist(name, alias: alias);
    await copyrights.defineCharacter(id);
    if (inFranchise != null) {
      await copyrights.setCharacterCopyright(id, inFranchise);
    }
    return id;
  }

  group('franchises and characters', () {
    test('copyright: finds a song by every way it can belong to one',
        () async {
      final madoka = await franchise('Puella Magi Madoka Magica');
      final soundtrack = await album('Soundtrack');
      await copyrights.setAlbumCopyright(soundtrack, madoka);
      final kaname = await character('Madoka Kaname', inFranchise: madoka);

      final onAlbum = await track('On The Album', albumId: soundtrack);
      final ownWord = await track('Own Word');
      await copyrights.setTrackCopyright(ownWord, madoka);
      final bySinger = await track('By The Character', credits: [kaname]);
      await track('Elsewhere');

      expect(
        (await resolver.resolve('copyright:madoka')).toSet(),
        {onAlbum, ownWord, bySinger},
      );
    });

    test('a song is in each franchise it belongs to, once', () async {
      final madoka = await franchise('Madoka');
      final fate = await franchise('Fate');
      final soundtrack = await album('Soundtrack');
      await copyrights.setAlbumCopyright(soundtrack, madoka);
      final kiara = await character('Kiara', inFranchise: fate);
      final crossover = await track('Crossover',
          albumId: soundtrack, credits: [kiara]);

      expect(await resolver.resolve('copyright:madoka'), [crossover]);
      expect(await resolver.resolve('copyright:fate'), [crossover]);
      expect(await resolver.resolve('copyright:madoka copyright:fate'),
          [crossover]);
    });

    test('copyright: matches the name as contains, exact or a pattern, and '
        'another title', () async {
      final madoka =
          await franchise('Puella Magi Madoka Magica', alias: 'Mahou Shoujo');
      final song = await track('Song');
      await copyrights.setTrackCopyright(song, madoka);
      await franchise('Fate/stay night');

      expect(await resolver.resolve('copyright:magi'), [song]);
      expect(await resolver.resolve('copyright="Puella Magi Madoka Magica"'),
          [song]);
      expect(await resolver.resolve('copyright="Puella Magi"'), isEmpty);
      expect(await resolver.resolve(r'copyright:r"^Puella\s+Magi"'), [song]);
      expect(await resolver.resolve('copyright:shoujo'), [song]);
      expect(await resolver.resolve('copyright=mahou'), isEmpty);
    });

    test('-copyright: leaves out what belongs to it', () async {
      final madoka = await franchise('Madoka');
      final inIt = await track('In It');
      await copyrights.setTrackCopyright(inIt, madoka);
      final outside = await track('Outside');

      expect(await resolver.resolve('-copyright:madoka'), [outside]);
      expect(await resolver.resolve('not:copyright:madoka'), [outside]);
    });

    test('a franchise left on an artist that is no longer a character brings '
        'nothing to its songs', () async {
      final madoka = await franchise('Madoka');
      final kaname = await character('Madoka Kaname', inFranchise: madoka);
      final song = await track('Song', credits: [kaname]);
      expect(await resolver.resolve('copyright:madoka'), [song]);

      await copyrights.setArtistKind(kaname, ArtistKind.person);

      expect(await resolver.resolve('copyright:madoka'), isEmpty);
    });

    test('character: finds a song a character is credited on, in any role, by '
        'name or another name', () async {
      final kaname = await character('Madoka Kaname', alias: 'Kaname Madoka');
      final homura = await character('Homura Akemi');
      await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: await track('Solo'),
            artistId: kaname,
          ));
      final guest = await track('Duet', credits: [homura]);
      await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: guest,
            artistId: kaname,
            role: const Value(CreditRole.featured),
          ));
      await track('Neither');

      expect((await resolver.resolve('character:kaname')).length, 2);
      expect(await resolver.resolve('character="Kaname Madoka"'),
          hasLength(2));
      expect(await resolver.resolve('character=homura'), isEmpty);
      expect(await resolver.resolve('character="Homura Akemi"'), [guest]);
    });

    test('character: is not an artist: that happens to share a name',
        () async {
      // A real person with a character's name is not the character.
      final person = await artist('Madoka');
      final song = await track('By The Person', credits: [person]);

      expect(await resolver.resolve('character:madoka'), isEmpty);
      expect(await resolver.resolve('artist:madoka'), [song]);
    });

    test('voiced: finds the songs of the characters somebody plays, and not '
        'their own', () async {
      final aoi = await artist('Aoi Yuki', alias: 'Yuki Aoi');
      final kaname = await character('Madoka Kaname');
      final homura = await character('Homura Akemi');
      await copyrights.addVoice(kaname, aoi);
      final asKaname = await track('As Kaname', credits: [kaname]);
      await track('As Homura', credits: [homura]);
      final herOwn = await track('Her Own', credits: [aoi]);

      expect(await resolver.resolve('voiced:aoi'), [asKaname]);
      expect(await resolver.resolve('voiced:"Yuki Aoi"'), [asKaname]);
      expect(await resolver.resolve('voiced=aoi'), isEmpty);
      // Her own songs are what artist: is for, and the two together are all of
      // hers.
      expect(await resolver.resolve('artist:aoi'), [herOwn]);
      expect(
        (await resolver.resolve('artist:aoi OR voiced:aoi')).toSet(),
        {herOwn, asKaname},
      );
    });

    test('voiced: counts each character they play, and nobody else',
        () async {
      final aoi = await artist('Aoi Yuki');
      final other = await artist('Someone Else');
      final kaname = await character('Madoka Kaname');
      final haruka = await character('Haruka Amami');
      await copyrights.addVoice(kaname, aoi);
      await copyrights.addVoice(haruka, aoi);
      await copyrights.addVoice(haruka, other);
      final a = await track('A', credits: [kaname]);
      final b = await track('B', credits: [haruka]);

      expect((await resolver.resolve('voiced:aoi')).toSet(), {a, b});
      expect(await resolver.resolve('voiced:"someone else"'), [b]);
    });

    test('voiced: does not follow a link kept on an artist that is no longer a '
        'character', () async {
      final aoi = await artist('Aoi Yuki');
      final kaname = await character('Madoka Kaname');
      await copyrights.addVoice(kaname, aoi);
      await track('As Kaname', credits: [kaname]);
      expect(await resolver.resolve('voiced:aoi'), hasLength(1));

      await copyrights.setArtistKind(kaname, ArtistKind.person);

      expect(await resolver.resolve('voiced:aoi'), isEmpty);
    });

    test('all three work together, and in a smart playlist', () async {
      final madoka = await franchise('Madoka');
      final aoi = await artist('Aoi Yuki');
      final kaname = await character('Madoka Kaname', inFranchise: madoka);
      await copyrights.addVoice(kaname, aoi);
      final song = await track('Magia', credits: [kaname]);
      await track('Unrelated');

      expect(
        await resolver.resolve('copyright:madoka character:kaname voiced:aoi'),
        [song],
      );

      final id = await playlists.create(
        'Her roles',
        kind: PlaylistKind.smart,
      );
      await playlists.saveQuery(id!, query: 'voiced:"Aoi Yuki"');
      expect(await playlists.resolveContents(id), [song]);
    });
  });

  group('resolving a query', () {
    test('an artist clause finds every credit, not just the first', () async {
      // The same promise as search: "Koiflower x Bangler" is two artists, and
      // a playlist of one of them has to contain the collaboration.
      final koiflower = await artist('Koiflower');
      final bangler = await artist('Bangler');
      final both = await track('Feel Right', credits: [koiflower, bangler]);
      final solo = await track('Alone', credits: [koiflower]);
      await track('Unrelated');

      expect(
        await resolver.resolve('artist:bangler'),
        [both],
      );
      expect(
        (await resolver.resolve('artist:koiflower')).toSet(),
        {both, solo},
      );
    });

    test('an artist clause matches an alias', () async {
      final id = await artist('PinocchioP', alias: 'ピノキオピー');
      final trackId = await track('Song', credits: [id]);

      expect(await resolver.resolve('artist:ピノキオ'), [trackId]);
    });

    test('a tag clause follows the cascade from the album', () async {
      // The tag is on the album, not the track. Anywhere else in the app that
      // counts, so it counts here.
      final albumId = await album('AD:HOUSE Winter 4');
      final onAlbum = await track('Feel Right', albumId: albumId);
      final loose = await track('Elsewhere');
      await tagged(onAlbum, 'Soundtrack', albumId: albumId);

      expect(await resolver.resolve('tag:soundtrack'), [onAlbum]);
      expect(
        await resolver.resolve('-tag:soundtrack'),
        contains(loose),
      );
    });

    test('clauses combine with and', () async {
      final camellia = await artist('Camellia');
      final wanted = await track('Ghost', credits: [camellia], year: 2021);
      await track('Old one', credits: [camellia], year: 2009);
      await tagged(wanted, 'Hardcore');

      expect(
        await resolver.resolve('artist:camellia year:>=2015 tag:hardcore'),
        [wanted],
      );
    });

    test('a year falls back to the album when the track has none', () async {
      final albumId = await album('Antenna', year: 2023);
      final id = await track('Tokyo Mannequin', albumId: albumId);

      expect(await resolver.resolve('year:2023'), [id]);
    });

    test('an age clause reads less-than as within', () async {
      final now = DateTime.utc(2026, 8, 27);
      final fresh = await track(
        'New',
        addedAt: now.subtract(const Duration(days: 3)),
      );
      final old = await track(
        'Old',
        addedAt: now.subtract(const Duration(days: 200)),
      );

      expect(await resolver.resolve('added:<30d', now: now), [fresh]);
      expect(await resolver.resolve('added:>30d', now: now), [old]);
    });

    test('never played matches no age clause', () async {
      // Not "played infinitely long ago": the column is null, and a playlist
      // of things played over a year ago should not fill up with things never
      // played at all.
      final now = DateTime.utc(2026, 8, 27);
      await track('Untouched');

      expect(await resolver.resolve('played:>1y', now: now), isEmpty);
    });

    test('words go through the index, so a mention counts', () async {
      final camellia = await artist('Camellia');
      final id = await track('Ghost', credits: [camellia]);
      await SearchIndexer(db).rebuildAll();

      expect(await resolver.resolve('camellia'), [id]);
    });

    test('an empty or unparseable query yields nothing, not everything',
        () async {
      await track('Something');

      expect(await resolver.resolve(''), isEmpty);
      expect(await resolver.resolve('   '), isEmpty);
    });

    test('a limit and a sort are honoured', () async {
      final camellia = await artist('Camellia');
      await track('B side', credits: [camellia], playCount: 1);
      final hit = await track('Hit', credits: [camellia], playCount: 99);

      expect(
        await resolver.resolve(
          'artist:camellia',
          limit: 1,
          sort: 'plays:desc',
        ),
        [hit],
      );
    });
  });

  group('matching modes', () {
    test('contains is the default and matches a substring', () async {
      final id = await album('Comic and Cosmic');
      final wanted = await track('Song', albumId: id);
      final other = await album('Unrelated');
      await track('Other', albumId: other);

      expect(await resolver.resolve('album:Cosmic'), [wanted]);
    });

    test('exact requires the whole value, not a substring', () async {
      final id = await album('Cosmic');
      final wanted = await track('Song', albumId: id);
      final longer = await album('Comic and Cosmic');
      await track('Other', albumId: longer);

      expect(await resolver.resolve('album=Cosmic'), [wanted]);
    });

    test('regex matches against the raw pattern', () async {
      final v1 = await album('Vol. 1');
      final v2 = await album('Vol. 12');
      final other = await album('Compilation');
      final t1 = await track('A', albumId: v1);
      final t2 = await track('B', albumId: v2);
      await track('C', albumId: other);

      expect(
        (await resolver.resolve(r'album:r"^Vol\.\s*\d+$"')).toSet(),
        {t1, t2},
      );
    });

    test('a percent sign in a contains value is not a wildcard', () async {
      final id = await album('100% Chiptune');
      final wanted = await track('Song', albumId: id);
      final other = await album('Anything Chiptune');
      await track('Other', albumId: other);

      expect(await resolver.resolve('album:100%'), [wanted]);
    });
  });

  group('is: flags', () {
    test('favourite', () async {
      final yes = await track('Loved', isFavorite: true);
      await track('Not loved');
      expect(await resolver.resolve('is:Favourite'), [yes]);
    });

    test('verified', () async {
      final yes = await track('Checked', isVerified: true);
      await track('Unchecked');
      expect(await resolver.resolve('is:Verified'), [yes]);
    });

    test('various-artists reaches through the album', () async {
      final va = await album('Compilation', isVariousArtists: true);
      final yes = await track('Song', albumId: va);
      final normal = await album('Solo Album');
      await track('Other', albumId: normal);
      expect(await resolver.resolve('is:VariousArtists'), [yes]);
    });

    test('album kind, e.g. live', () async {
      final live = await album('A Concert', kind: AlbumKind.live);
      final yes = await track('Song', albumId: live);
      final lp = await album('An LP');
      await track('Other', albumId: lp);
      expect(await resolver.resolve('is:Live'), [yes]);
    });

    test('single is a song with no album, or alone on its album', () async {
      final loose = await track('Loose');
      final alone = await track('Alone', albumId: await album('One Song'));
      final lp = await album('An LP');
      final first = await track('First', albumId: lp);
      final second = await track('Second', albumId: lp);

      for (final query in ['is:Single', 'is:single']) {
        expect((await resolver.resolve(query)).toSet(), {loose, alone});
      }
      expect(
        (await resolver.resolve('not:is:Single')).toSet(),
        {first, second},
      );
    });

    test('lossless looks at any of a track\'s files', () async {
      final yes = await track('Flac track');
      await file(yes, lossless: true);
      final no = await track('Mp3 track');
      await file(no, lossless: false);
      expect(await resolver.resolve('is:Lossless'), [yes]);
    });

    test('missing is true when no file is present', () async {
      final present = await track('Here');
      await file(present, status: FileStatus.present);
      final gone = await track('Gone');
      await file(gone, status: FileStatus.missing);
      final untouched = await track('Never scanned');

      expect(
        (await resolver.resolve('is:Missing')).toSet(),
        {gone, untouched},
      );
    });
  });

  group('negation', () {
    test('not: works the same as a leading dash', () async {
      final camellia = await artist('Camellia');
      final wanted = await track('Ghost', credits: [camellia]);
      final excluded = await track('Skit', credits: [camellia]);
      await tagged(excluded, 'Skit');

      expect(
        await resolver.resolve('artist:camellia not:tag=skit'),
        [wanted],
      );
    });

    test('not: negates a flag', () async {
      final yes = await track('Plain');
      await track('Loved', isFavorite: true);

      expect(await resolver.resolve('not:is:Favourite'), [yes]);
    });
  });

  group('OR', () {
    test('unions the results of each group', () async {
      final a = await artist('Camellia');
      final b = await artist('Nanahira');
      final byA = await track('Ghost', credits: [a]);
      final byB = await track('Song', credits: [b]);
      await track('Neither');

      expect(
        (await resolver.resolve('artist:camellia OR artist:nanahira')).toSet(),
        {byA, byB},
      );
    });

    test('each side keeps its own AND\'d clauses', () async {
      final a = await artist('Camellia');
      final live = await track('Live cut', credits: [a]);
      await tagged(live, 'Live');
      final studio = await track('Studio cut', credits: [a]);

      final b = await artist('Nanahira');
      final remix = await track('Remix', credits: [b]);
      await tagged(remix, 'Remix');
      final plain = await track('Plain', credits: [b]);

      expect(
        (await resolver.resolve(
                'artist:camellia tag=Live OR artist:nanahira tag=Remix'))
            .toSet(),
        {live, remix},
      );
      expect(studio, isNot(anyOf(live, remix)));
      expect(plain, isNot(anyOf(live, remix)));
    });
  });

  group('as a playlist', () {
    Future<int> smart(String query, {String? sort, int? limit}) async {
      final id = await playlists.create('Smart', kind: PlaylistKind.smart);
      await playlists.saveQuery(id!, query: query, sort: sort, limit: limit);
      return id;
    }

    test('its contents come from the query', () async {
      final camellia = await artist('Camellia');
      final wanted = await track('Ghost', credits: [camellia]);
      await track('Unrelated');

      final id = await smart('artist:camellia');
      expect(await playlists.resolveContents(id), [wanted]);
    });

    test('editing the query changes the contents', () async {
      final a = await artist('Camellia');
      final b = await artist('Nanahira');
      final byA = await track('Ghost', credits: [a]);
      final byB = await track('Song', credits: [b]);

      final id = await smart('artist:camellia');
      expect(await playlists.resolveContents(id), [byA]);

      await playlists.saveQuery(id, query: 'artist:nanahira');
      expect(await playlists.resolveContents(id), [byB]);
    });

    test('one track can be excluded without touching the query', () async {
      // The reason exclusions exist: an otherwise perfect query with one song
      // you never want to hear.
      final camellia = await artist('Camellia');
      final keep = await track('Ghost', credits: [camellia]);
      final drop = await track('Skit', credits: [camellia]);

      final id = await smart('artist:camellia');
      await playlists.exclude(id, drop);
      expect(await playlists.resolveContents(id), [keep]);

      await playlists.unexclude(id, drop);
      expect((await playlists.resolveContents(id)).toSet(), {keep, drop});
    });

    test('a hybrid playlist is the query plus what was added by hand',
        () async {
      final camellia = await artist('Camellia');
      final matched = await track('Ghost', credits: [camellia]);
      final byHand = await track('Something else');

      final id = await playlists.create('Both', kind: PlaylistKind.hybrid);
      await playlists.saveQuery(id!, query: 'artist:camellia');
      await playlists.addTracks(id, [byHand]);

      // Query results first, so adding a track by hand does not reshuffle
      // everything the query found.
      expect(await playlists.resolveContents(id), [matched, byHand]);
    });

    test('a manual playlist is unaffected by any of this', () async {
      final id = await playlists.create('Manual');
      final trackId = await track('Song');
      await playlists.addTracks(id!, [trackId]);

      expect(await playlists.resolveContents(id), [trackId]);
    });

    test('saving a query over a manual playlist makes it smart', () async {
      final id = await playlists.create('Was manual');
      await playlists.saveQuery(id!, query: 'artist:camellia');

      final row = await db
          .customSelect(
            'SELECT kind FROM playlists WHERE id = ?1',
            variables: [Variable(id)],
          )
          .getSingle();
      expect(row.read<String>('kind'), 'smart');
    });

    Future<String> kindOf(int id) async {
      final row = await db
          .customSelect(
            'SELECT kind FROM playlists WHERE id = ?1',
            variables: [Variable(id)],
          )
          .getSingle();
      return row.read<String>('kind');
    }

    test('converting to smart keeps its tracks until a query is given',
        () async {
      final id = await playlists.create('Was manual');
      final trackId = await track('Song');
      await playlists.addTracks(id!, [trackId]);

      await playlists.convertToSmart(id);
      expect(await kindOf(id), 'smart');
      // No query yet, so it still shows its own rows -- nothing vanished the
      // moment it converted.
      expect(await playlists.resolveContents(id), [trackId]);

      await playlists.saveQuery(id, query: 'artist:nobody');
      expect(await playlists.resolveContents(id), isEmpty);
    });

    test('converting to smart does nothing to an already-smart playlist',
        () async {
      final id = await smart('artist:camellia');
      await playlists.convertToSmart(id);
      expect(await kindOf(id), 'smart');
    });

    test('freezing a smart playlist keeps what it currently matches',
        () async {
      final camellia = await artist('Camellia');
      final kept = await track('Ghost', credits: [camellia]);

      final id = await smart('artist:camellia');
      expect(await playlists.resolveContents(id), [kept]);

      await playlists.freeze(id);
      expect(await kindOf(id), 'manual');

      // A track added to the library afterwards, that the old query would
      // have matched, does not appear: the playlist stopped following it.
      await track('Later', credits: [camellia]);
      expect(await playlists.resolveContents(id), [kept]);
    });

    test('freezing keeps a hybrid playlist\'s manual additions too', () async {
      final camellia = await artist('Camellia');
      final matched = await track('Ghost', credits: [camellia]);
      final byHand = await track('Something else');

      final id = await playlists.create('Both', kind: PlaylistKind.hybrid);
      await playlists.saveQuery(id!, query: 'artist:camellia');
      await playlists.addTracks(id, [byHand]);

      await playlists.freeze(id);
      expect(await kindOf(id), 'manual');
      expect((await playlists.resolveContents(id)).toSet(), {matched, byHand});
    });

    test('freezing does nothing to an already-manual playlist', () async {
      final id = await playlists.create('Manual');
      final trackId = await track('Song');
      await playlists.addTracks(id!, [trackId]);

      await playlists.freeze(id);
      expect(await kindOf(id), 'manual');
      expect(await playlists.resolveContents(id), [trackId]);
    });
  });
}
