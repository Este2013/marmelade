import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/home_repository.dart';
import 'package:marmelade/data/repositories/lyrics_repository.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/data/transfer/library_exporter.dart';
import 'package:marmelade/data/transfer/library_importer.dart';
import 'package:marmelade/data/transfer/library_sync.dart';
import 'package:marmelade/data/transfer/transfer_bundle.dart';
import 'package:marmelade/data/transfer/transfer_report.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:path/path.dart' as p;

/// Moving hand-entered data between two computers.
///
/// The scenario every test here is a variation of: the same music sits on two
/// machines, work was done on one of them, and none of it should have to be
/// done twice. What makes that hard is that *both* sides drift -- so most of
/// these care less about "did the field copy across" than about "did
/// importing quietly lose something that only existed here".
void main() {
  late _Machine work;
  late _Machine home;

  setUpAll(() {
    // Two libraries open at once is the entire subject of this file, and
    // they are separate in-memory databases rather than the same file, so
    // drift's race warning does not apply.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    work = await _Machine.open('Work PC');
    home = await _Machine.open('Home PC');
  });

  tearDown(() async {
    await work.db.close();
    await home.db.close();
  });

  group('exporting', () {
    test('carries the credits, with the spelling the release used', () async {
      // The reason the app exists: "Name1 x Name2" is two artists. That
      // split, and how each was spelled, is the most expensive thing to lose.
      final koiflower = await work.artist('Koiflower');
      final bangler = await work.artist('Bangler');
      final id = await work.track('Feel Right');
      await work.credit(id, koiflower, creditedAs: 'こいふらわー');
      await work.credit(id, bangler, role: CreditRole.featured);

      final exported = await work.export();
      final byArtist = {
        for (final c in exported.tracks.single.credits) c.artistId: c,
      };
      expect(byArtist[koiflower]!.creditedAs, 'こいふらわー');
      expect(byArtist[koiflower]!.role, 'mainArtist');
      expect(byArtist[bangler]!.role, 'featured');
    });

    test('carries a file fingerprint for every file of a track', () async {
      final id = await work.track('Ghost');
      await work.file(id, name: 'ghost.flac', quickKey: 'qk-a');
      await work.file(id, name: 'ghost.mp3', quickKey: 'qk-b');

      final files = (await work.export()).tracks.single.files;
      expect(files.map((f) => f.quickKey), ['qk-a', 'qk-b']);
      expect(files.first.sizeBytes, 5000000);
    });

    test('relative paths are forward-slashed, whatever wrote them', () async {
      // The string is compared against a path built on the other machine,
      // which may not be Windows.
      final id = await work.track('Ghost');
      await work.file(id, relativePath: r'Camellia\Album\01 Ghost.flac');

      expect(
        (await work.export()).tracks.single.files.single.relativePath,
        'Camellia/Album/01 Ghost.flac',
      );
    });

    test('carries ratings, favourites and counters', () async {
      await work.track('Loved', rating: 90, isFavorite: true, playCount: 12);

      final t = (await work.export()).tracks.single;
      expect(t.rating, 90);
      expect(t.isFavorite, isTrue);
      expect(t.playCount, 12);
    });

    test('hidden artists are hidden on the other side too', () async {
      final id = await work.artist('A guest');
      await work.artist('Camellia');
      await work.db.customStatement('UPDATE artists SET is_hidden = 1 WHERE id = ?', [id]);

      final bundle = TransferBundle.fromJson(
        jsonDecode(jsonEncode((await work.export()).toJson())) as Map<String, Object?>,
      );
      // Known there already, and not known there.
      await home.artist('A guest');
      await home.import(bundle);
      final there = await home.db.select(home.db.artists).get();
      expect({for (final a in there) a.name: a.isHidden}, {'A guest': true, 'Camellia': false});
    });

    test('carries the never-split decision on an artist', () async {
      // A question the app asked and a person answered. Losing it means
      // being asked again on the other machine.
      await work.artist('AC/DC', neverSplit: true, isVerified: true);

      final a = (await work.export()).artists.single;
      expect(a.neverSplit, isTrue);
      expect(a.isVerified, isTrue);
    });

    test('carries tags, their categories and what they are on', () async {
      // A fresh database already ships genre/language/mood categories, so
      // this adds one of its own -- and the seeded ones travel too, since an
      // import has to recognise them rather than duplicate them.
      final categoryId = await work.tagCategory('Occasion', 'occasion');
      final tagId = await work.tag('Hype', categoryId: categoryId);
      final trackId = await work.track('Ghost');
      await work.tagTrack(trackId, tagId);

      final bundle = await work.export();
      expect(
        bundle.tagCategories.map((c) => c.slug),
        containsAll(<String>['genre', 'mood', 'occasion']),
      );
      expect(bundle.tags.single.name, 'Hype');
      expect(bundle.tags.single.categoryId, categoryId);
      expect(bundle.tracks.single.tagIds, [tagId]);
    });

    test('carries a smart playlist as its query, not its results', () async {
      // The query is portable by construction: it names artists and tags,
      // which exist on both machines, rather than row ids that do not.
      await work.playlist(
        'Hardcore',
        kind: PlaylistKind.smart,
        query: 'tag=hardcore year:>=2015',
      );

      final playlist = (await work.export()).playlists.single;
      expect(playlist.kind, 'smart');
      expect(playlist.query, 'tag=hardcore year:>=2015');
    });

    test('an empty library exports an empty bundle rather than failing',
        () async {
      final bundle = await work.export();
      expect(bundle.isEmpty, isTrue);
      expect(bundle.origin.machineName, 'Work PC');
    });
  });

  group('the bundle format', () {
    test('survives a round trip through JSON', () async {
      final artistId = await work.artist('Camellia', neverSplit: true);
      final albumId = await work.album('Album', year: 2021, artistId: artistId);
      final trackId = await work.track(
        'Ghost',
        albumId: albumId,
        rating: 80,
        isFavorite: true,
        trackNo: 3,
      );
      await work.credit(trackId, artistId, creditedAs: 'かめりあ');
      await work.file(trackId);
      await work.tagTrack(trackId, await work.tag('Hardcore'));

      final after = TransferBundle.decode((await work.export()).encode());

      expect(after.schema, transferSchemaVersion);
      expect(after.artists.single.neverSplit, isTrue);
      expect(after.albums.single.releaseYear, 2021);
      expect(after.albums.single.albumArtistId, artistId);

      final t = after.tracks.single;
      expect(t.rating, 80);
      expect(t.isFavorite, isTrue);
      expect(t.trackNo, 3);
      expect(t.credits.single.creditedAs, 'かめりあ');
      expect(t.files.single.quickKey, 'qk-1');
    });

    test('refuses a file that is not a bundle', () {
      expect(
        () => TransferBundle.decode('{"kind": "something-else"}'),
        throwsA(isA<TransferFormatException>()),
      );
      expect(
        () => TransferBundle.decode('not json at all'),
        throwsA(isA<TransferFormatException>()),
      );
    });

    test('refuses a bundle from a newer version, and says why', () {
      // Better than importing half of it and leaving the user to work out
      // which half.
      expect(
        () => TransferBundle.decode('{"kind": "marmelade-library", "schema": 99}'),
        throwsA(
          isA<TransferFormatException>().having(
            (e) => e.message,
            'message',
            contains('newer version'),
          ),
        ),
      );
    });

    test('an unknown field is ignored rather than fatal', () {
      // Forward compatibility inside a schema version: a bundle written by a
      // build that knows one more field must still import.
      final bundle = TransferBundle.decode(
        '{"kind": "marmelade-library", "schema": 1, '
        '"exportedAt": "2026-09-03T00:00:00.000Z", '
        '"somethingNew": {"a": 1}, '
        '"tracks": [{"id": 1, "title": "Ghost", "nameKey": "ghost", '
        '"unknownField": true}]}',
      );
      expect(bundle.tracks.single.title, 'Ghost');
    });
  });

  group('importing onto the same music', () {
    /// The setup the whole feature exists for: both machines hold the same
    /// file, and only one of them has had the work done on it.
    Future<int> sameTrackOnBoth({String quickKey = 'qk-1'}) async {
      final homeTrack = await home.track('Feel Right');
      await home.file(homeTrack, quickKey: quickKey);
      final workTrack = await work.track('Feel Right');
      await work.file(workTrack, quickKey: quickKey);
      return workTrack;
    }

    test('a split credit arrives with its spelling', () async {
      final workTrack = await sameTrackOnBoth();
      final koiflower = await work.artist('Koiflower');
      final bangler = await work.artist('Bangler');
      await work.credit(workTrack, koiflower, creditedAs: 'こいふらわー');
      await work.credit(workTrack, bangler, role: CreditRole.featured);

      final report = await home.importFrom(work);

      expect(report.tracksMatched, 1);
      expect(report.missingTracks, isEmpty);
      expect(
        await home.creditsOf('Feel Right'),
        {
          'Koiflower|mainArtist|こいふらわー',
          'Bangler|featured|',
        },
      );
    });

    test('tags, ratings and favourites arrive', () async {
      final workTrack = await sameTrackOnBoth();
      await work.rate(workTrack, 90, favorite: true);
      await work.tagTrack(workTrack, await work.tag('Hardcore'));

      await home.importFrom(work);

      final row = await home.trackRow('Feel Right');
      expect(row.readNullable<int>('rating'), 90);
      expect(row.read<int>('is_favorite'), 1);
      expect(await home.tagsOf('Feel Right'), {'Hardcore'});
    });

    test('a tag only this machine has is left alone', () async {
      // The property that makes this a merge and not a restore: a bundle
      // cannot tell "deleted over there" from "added here since the export",
      // so it never removes anything.
      final workTrack = await sameTrackOnBoth();
      await work.tagTrack(workTrack, await work.tag('Hardcore'));

      final homeTrack = await home.trackIdOf('Feel Right');
      await home.tagTrack(homeTrack, await home.tag('Mine'));

      await home.importFrom(work);

      expect(await home.tagsOf('Feel Right'), {'Mine', 'Hardcore'});
    });

    test('an empty rating is filled, a different one is kept and counted',
        () async {
      final workTrack = await sameTrackOnBoth();
      await work.rate(workTrack, 90);

      final homeTrack = await home.trackIdOf('Feel Right');
      await home.rate(homeTrack, 40);

      final report = await home.importFrom(work);

      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        40,
        reason: 'this machine had a rating already, so it wins by default',
      );
      expect(report.conflictsKept, greaterThan(0));
    });

    test('prefer-theirs takes the incoming rating instead', () async {
      final workTrack = await sameTrackOnBoth();
      await work.rate(workTrack, 90);
      final homeTrack = await home.trackIdOf('Feel Right');
      await home.rate(homeTrack, 40);

      await home.importFrom(
        work,
        options: const TransferImportOptions(
          conflicts: TransferConflictPolicy.preferTheirs,
        ),
      );

      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        90,
      );
    });

    test('a favourite here is not un-favourited by a bundle that lacks it',
        () async {
      // `false` is what a row looks like when nobody was ever asked, so it
      // must not overwrite a yes.
      final workTrack = await sameTrackOnBoth();
      await work.rate(workTrack, null, favorite: false);
      final homeTrack = await home.trackIdOf('Feel Right');
      await home.rate(homeTrack, null, favorite: true);

      await home.importFrom(work);

      expect((await home.trackRow('Feel Right')).read<int>('is_favorite'), 1);
    });

    test('play counts take the larger side rather than adding up', () async {
      // Adding would double-count every play from before the two libraries
      // diverged.
      final workTrack = await sameTrackOnBoth();
      await work.setPlayCount(workTrack, 30);
      final homeTrack = await home.trackIdOf('Feel Right');
      await home.setPlayCount(homeTrack, 12);

      await home.importFrom(work);
      expect((await home.trackRow('Feel Right')).read<int>('play_count'), 30);

      // And the other way round: a bigger local count is not reduced.
      await home.setPlayCount(homeTrack, 99);
      await home.importFrom(work);
      expect((await home.trackRow('Feel Right')).read<int>('play_count'), 99);
    });

    test('importing the same bundle twice changes nothing the second time',
        () async {
      // The property that makes it safe to press the button again, and the
      // one a sync folder depends on completely.
      final workTrack = await sameTrackOnBoth();
      final artistId = await work.artist('Camellia', neverSplit: true);
      await work.credit(workTrack, artistId, creditedAs: 'かめりあ');
      await work.rate(workTrack, 90, favorite: true);
      await work.tagTrack(workTrack, await work.tag('Hardcore'));
      await work.playlist('Mix', tracks: [workTrack]);

      final bundle = await work.export();
      final first = await home.import(bundle);
      expect(first.changeCount, greaterThan(0));

      final second = await home.import(bundle);
      expect(second.changedNothing, isTrue, reason: second.summarize());
      expect(second.summarize(), contains('already up to date'));
    });

    test('a renamed or moved file still matches on its fingerprint', () async {
      // The quick key covers the audio payload, so moving a file, renaming it
      // or retagging it does not change what it is.
      final homeTrack = await home.track('Feel Right');
      await home.file(
        homeTrack,
        quickKey: 'qk-same',
        name: 'renamed here.flac',
        relativePath: 'Somewhere/Else/renamed here.flac',
      );
      final workTrack = await work.track('Feel Right');
      await work.file(
        workTrack,
        quickKey: 'qk-same',
        name: '01 Feel Right.flac',
        relativePath: 'Camellia/Album/01 Feel Right.flac',
      );
      await work.rate(workTrack, 70);

      final report = await home.importFrom(work);

      expect(report.tracksMatched, 1);
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        70,
      );
    });

    test('a retagged file still matches, though its size changed', () async {
      // Editing tags rewrites the tag block, so the file grows or shrinks
      // while the audio is untouched. The quick key covers the payload only
      // -- and already folds the payload's length in -- so the same key with
      // a different file size means "same song, different tags", which is
      // exactly when ratings and playlists must still find their track.
      final homeTrack = await home.track('Feel Right');
      await home.file(homeTrack, quickKey: 'qk-x', sizeBytes: 5001000, name: 'a.flac');
      final workTrack = await work.track('Feel Right');
      await work.file(workTrack, quickKey: 'qk-x', sizeBytes: 5002400, name: 'b.flac');
      await work.rate(workTrack, 70);

      final report = await home.importFrom(work);

      expect(report.tracksMatched, 1);
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        70,
      );
    });

    test('a different encode matches only when asked to match by tags',
        () async {
      // No shared fingerprint: a re-download, or a FLAC here and an MP3
      // there. Off by default, because a title and album are a guess.
      final albumHome = await home.album('Album');
      final homeTrack = await home.track('Feel Right', albumId: albumHome, trackNo: 1);
      await home.file(homeTrack, quickKey: 'qk-home', name: 'home.mp3');

      final albumWork = await work.album('Album');
      final workTrack = await work.track('Feel Right', albumId: albumWork, trackNo: 1);
      await work.file(workTrack, quickKey: 'qk-work', name: 'work.flac');
      await work.rate(workTrack, 60);

      final strict = await home.importFrom(work);
      expect(strict.tracksMatched, 0);
      expect(strict.missingTracks, hasLength(1));
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        isNull,
      );

      final loose = await home.importFrom(
        work,
        options: const TransferImportOptions(
          matching: TransferMatchMode.alsoByTags,
        ),
      );
      expect(loose.tracksMatched, 1);
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        60,
      );
    });

    test('a track this machine does not have is reported, not invented',
        () async {
      // A track row with no file behind it would show up in every list and
      // play nothing. The fix is to copy the audio across, which is what the
      // report says.
      final workTrack = await work.track('Brand New Song');
      await work.file(workTrack, quickKey: 'qk-new');
      final artistId = await work.artist('Camellia');
      await work.credit(workTrack, artistId);

      final report = await home.importFrom(work);

      expect(report.tracksMatched, 0);
      expect(report.missingTracks, hasLength(1));
      expect(report.missingTracks.single.title, 'Brand New Song');
      expect(report.missingTracks.single.artist, 'Camellia');
      expect(await home.trackCount(), 0);
      expect(report.summarize(), contains('not on this computer yet'));
    });

    test('the credited-as spelling fills into a credit that lacks it',
        () async {
      // The local scan found the artist but not how this release spelled the
      // name; the bundle knows both.
      final workTrack = await sameTrackOnBoth();
      final workArtist = await work.artist('Camellia');
      await work.credit(workTrack, workArtist, creditedAs: 'かめりあ');

      final homeTrack = await home.trackIdOf('Feel Right');
      final homeArtist = await home.artist('Camellia');
      await home.credit(homeTrack, homeArtist, source: DataSource.fileMetadata);

      await home.importFrom(work);

      expect(
        await home.creditsOf('Feel Right'),
        {'Camellia|mainArtist|かめりあ'},
      );
    });

    test('who a song is about arrives after what this machine already says',
        () async {
      final workTrack = await sameTrackOnBoth();
      final workLune = await work.artist('Lune');
      final workSciel = await work.artist('Sciel');
      for (final (order, who) in [(0, workSciel), (1, workLune)]) {
        await work.db.into(work.db.trackSubjects).insert(TrackSubjectsCompanion.insert(
              trackId: workTrack, artistId: who, sortOrder: Value(order)));
      }
      final homeTrack = await home.trackIdOf('Feel Right');
      final homeLune = await home.artist('Lune');
      await home.db.into(home.db.trackSubjects).insert(
          TrackSubjectsCompanion.insert(trackId: homeTrack, artistId: homeLune));

      final report = await home.importFrom(work);

      final rows = await home.db.customSelect(
        'SELECT a.name AS name FROM track_subjects ts '
        'JOIN artists a ON a.id = ts.artist_id WHERE ts.track_id = ?1 '
        'ORDER BY ts.sort_order, ts.id',
        variables: [Variable(homeTrack)],
      ).get();
      expect([for (final r in rows) r.read<String>('name')], ['Lune', 'Sciel']);
      expect(report.subjectsAdded, 1);
      expect(report.summarize(), contains('theme'));
      expect((await home.importFrom(work)).subjectsAdded, 0);
    });
  });

  group('lyrics', () {
    /// A track both machines have, with lyrics in several languages on the
    /// first. Returns the work machine's id and the home machine's.
    Future<({int work, int home})> trackWithLyrics() async {
      final homeTrack = await home.track('Idol');
      await home.file(homeTrack, quickKey: 'qk-idol');
      final workTrack = await work.track('Idol');
      await work.file(workTrack, quickKey: 'qk-idol');

      final lyrics = LyricsRepository(work.db);
      await lyrics.save(workTrack, content: '星の歌');
      for (final language in ['en', 'fr', 'ja']) {
        await lyrics.save(workTrack, language: language, content: language);
      }
      return (work: workTrack, home: homeTrack);
    }

    Future<List<String?>> order(_Machine machine, int trackId) async => [
          for (final e
              in (await LyricsRepository(machine.db).watch(trackId).first).all)
            e.language,
        ];

    test('the order translations were put in arrives with them', () async {
      final ids = await trackWithLyrics();
      await LyricsRepository(work.db)
          .setTranslationOrder(ids.work, ['ja', 'en', 'fr']);

      await home.importFrom(work);

      expect(await order(home, ids.home), [null, 'ja', 'en', 'fr']);
    });

    test('and survives being written out and read back', () async {
      final ids = await trackWithLyrics();
      await LyricsRepository(work.db)
          .setTranslationOrder(ids.work, ['ja', 'en', 'fr']);

      final bundle = TransferBundle.fromJson(
        jsonDecode(jsonEncode((await work.export()).toJson()))
            as Map<String, Object?>,
      );
      await home.import(bundle);

      expect(await order(home, ids.home), [null, 'ja', 'en', 'fr']);
    });

    test('translations nobody arranged carry no position at all', () async {
      // Null stays null, so the other machine falls back to language order
      // the way every translation did before there was a choice.
      await trackWithLyrics();

      final lyrics = (await work.export()).tracks.single.lyrics;
      expect(lyrics, hasLength(4));
      expect(lyrics.every((l) => l.position == null), isTrue);
      expect(
        lyrics.every((l) => !l.toJson().containsKey('position')),
        isTrue,
        reason: 'not written as an explicit null either',
      );
    });

    test('a bundle from before translations could be arranged leaves an '
        'arrangement made here alone', () async {
      // The older bundle says nothing about order. Reading that as "no
      // order" would undo what was done on this machine the first time it
      // took anything from the other one.
      final ids = await trackWithLyrics();
      await LyricsRepository(home.db).save(ids.home, language: 'en', content: 'x');
      await LyricsRepository(home.db).save(ids.home, language: 'fr', content: 'x');
      await LyricsRepository(home.db).setTranslationOrder(ids.home, ['fr', 'en']);

      await home.importFrom(
        work,
        options: const TransferImportOptions(
          conflicts: TransferConflictPolicy.preferTheirs,
        ),
      );

      expect(
        (await LyricsRepository(home.db).watch(ids.home).first)
            .forLanguage('en')!
            .raw,
        'en',
        reason: 'their words won, as asked',
      );
      expect(await order(home, ids.home), [null, 'fr', 'en', 'ja']);
    });
  });

  group('importing artists, albums and tags', () {
    test('an artist that is new here is created with its decisions', () async {
      await work.artist('AC/DC', neverSplit: true, isVerified: true);

      final report = await home.importFrom(work);

      final artist = await home.artistRow('AC/DC');
      expect(artist, isNotNull);
      expect(artist!.read<int>('never_split'), 1);
      expect(artist.read<int>('is_verified'), 1);
      expect(report.artistsCreated, 1);
    });

    test('a never-split decision from either machine is kept', () async {
      await work.artist('AC/DC', neverSplit: true);
      await home.artist('AC/DC');

      await home.importFrom(work);

      expect((await home.artistRow('AC/DC'))!.read<int>('never_split'), 1);
      expect(await home.artistCount('AC/DC'), 1, reason: 'not duplicated');
    });

    test('two artists sharing a name are not guessed between', () async {
      // Exactly the case disambiguation exists for. Attaching one machine's
      // credits to the wrong person would be worse than creating a row.
      await home.artist('Wave', disambiguation: 'the producer');
      await home.artist('Wave', disambiguation: 'the band');
      await work.artist('Wave');

      await home.importFrom(work);

      expect(await home.artistCount('Wave'), 3);
    });

    test('a seeded tag category is matched by slug, not duplicated', () async {
      final tagId = await work.tag('Hype', categoryId: await work.categoryOf('mood'));
      final trackId = await work.track('Ghost');
      await work.file(trackId, quickKey: 'qk-1');
      await work.tagTrack(trackId, tagId);

      final homeTrack = await home.track('Ghost');
      await home.file(homeTrack, quickKey: 'qk-1');

      await home.importFrom(work);

      expect(await home.categoryCount('mood'), 1);
      expect(await home.tagsOf('Ghost'), {'Hype'});
      expect(
        await home.categoryNameOfTag('Hype'),
        'Mood',
        reason: 'the tag lands under the same category it had',
      );
    });

    test('an album is matched on name, artist and year rather than duplicated',
        () async {
      final workArtist = await work.artist('Camellia');
      final workAlbum = await work.album('Album', year: 2021, artistId: workArtist);
      await work.setAlbumFavourite(workAlbum);

      final homeArtist = await home.artist('Camellia');
      await home.album('Album', year: 2021, artistId: homeArtist);

      final report = await home.importFrom(work);

      expect(report.albumsCreated, 0);
      expect(await home.albumCount('Album'), 1);
      expect((await home.albumRow('Album'))!.read<int>('is_favorite'), 1);
    });
  });

  group('importing playlists', () {
    test('a playlist arrives with its tracks in order', () async {
      final first = await work.track('First');
      await work.file(first, quickKey: 'qk-1');
      final second = await work.track('Second');
      await work.file(second, quickKey: 'qk-2');
      await work.playlist('Mix', tracks: [second, first]);

      final homeFirst = await home.track('First');
      await home.file(homeFirst, quickKey: 'qk-1');
      final homeSecond = await home.track('Second');
      await home.file(homeSecond, quickKey: 'qk-2');

      final report = await home.importFrom(work);

      expect(report.playlistsCreated, 1);
      expect(await home.playlistTitles('Mix'), ['Second', 'First']);
    });

    test('entries this machine already has are not added twice', () async {
      final workTrack = await work.track('Ghost');
      await work.file(workTrack, quickKey: 'qk-1');
      await work.playlist('Mix', tracks: [workTrack]);

      final homeTrack = await home.track('Ghost');
      await home.file(homeTrack, quickKey: 'qk-1');
      await home.playlist('Mix', tracks: [homeTrack]);

      final report = await home.importFrom(work);

      expect(report.playlistItemsAdded, 0);
      expect(await home.playlistTitles('Mix'), ['Ghost']);
    });

    test('a playlist keeps entries the bundle does not know about', () async {
      final workTrack = await work.track('Theirs');
      await work.file(workTrack, quickKey: 'qk-t');
      await work.playlist('Mix', tracks: [workTrack]);

      final mine = await home.track('Mine');
      await home.file(mine, quickKey: 'qk-m');
      final theirs = await home.track('Theirs');
      await home.file(theirs, quickKey: 'qk-t');
      await home.playlist('Mix', tracks: [mine]);

      await home.importFrom(work);

      expect(await home.playlistTitles('Mix'), ['Mine', 'Theirs']);
    });

    test('a smart playlist arrives as its query', () async {
      await work.playlist(
        'Hardcore',
        kind: PlaylistKind.smart,
        query: 'tag=hardcore',
      );

      await home.importFrom(work);

      expect(await home.playlistQuery('Hardcore'), 'tag=hardcore');
    });

    test('a query this machine already has is not overwritten', () async {
      // A playlist is something a person built; changing what it means
      // without being asked is worse than not syncing it.
      await work.playlist('Hardcore', kind: PlaylistKind.smart, query: 'tag=hardcore');
      await home.playlist('Hardcore', kind: PlaylistKind.smart, query: 'is:Favourite');

      final report = await home.importFrom(work);

      expect(await home.playlistQuery('Hardcore'), 'is:Favourite');
      expect(report.conflictsKept, greaterThan(0));
    });

    test('nesting is rebuilt on the other side', () async {
      final parent = await work.playlist('Parent');
      await work.playlist('Child', parentId: parent);

      await home.importFrom(work);

      expect(await home.playlistParentName('Child'), 'Parent');
    });

    test('playlists can be left out of an import', () async {
      await work.playlist('Mix', kind: PlaylistKind.smart, query: 'tag=x');

      final report = await home.importFrom(
        work,
        options: const TransferImportOptions(importPlaylists: false),
      );

      expect(report.playlistsCreated, 0);
      expect(await home.playlistQuery('Mix'), isNull);
    });
  });

  group('importing learned rules', () {
    test('a split rule arrives with its artists remapped', () async {
      // The highest-value thing in a bundle: a question the app asked and a
      // person answered. Its stored form holds local row ids, so it only
      // survives the trip if those are translated.
      final koiflower = await work.artist('Koiflower');
      final bangler = await work.artist('Bangler');
      await work.splitRule('Koiflower x Bangler', [koiflower, bangler]);

      // Home already knows one of the two, with a different row id.
      await home.artist('Filler');
      await home.artist('Bangler');

      final report = await home.importFrom(work);

      expect(report.splitRulesAdded, 1);
      final resolved = await home.splitRuleArtists('Koiflower x Bangler');
      expect(resolved, ['Koiflower', 'Bangler']);
    });

    test('a rule whose artists cannot be resolved is skipped, not half-applied',
        () async {
      final koiflower = await work.artist('Koiflower');
      await work.splitRule('Broken', [koiflower]);

      // Strip the artist out of the bundle, leaving the rule dangling.
      final bundle = await work.export();
      final crippled = TransferBundle(
        origin: bundle.origin,
        exportedAt: bundle.exportedAt,
        splitRules: bundle.splitRules,
      );

      final report = await home.import(crippled);
      expect(report.splitRulesAdded, 0);
    });

    test('a user-added separator token travels', () async {
      await work.separator(' vs ');

      final report = await home.importFrom(work);

      expect(report.separatorsAdded, greaterThan(0));
      expect(await home.hasSeparator(' vs '), isTrue);
    });
  });

  group('sharing through a folder', () {
    late Directory shared;

    setUp(() async {
      shared = await Directory.systemTemp.createTemp('marmelade-sync');
    });

    tearDown(() async {
      if (await shared.exists()) await shared.delete(recursive: true);
    });

    test('each machine writes only its own subfolder', () async {
      // The property the whole design rests on: two computers never write
      // the same file, so a cloud client syncing whenever it likes cannot
      // produce a conflict.
      await work.track('Ghost').then(work.file);
      await work.sync(shared);
      await home.sync(shared);

      final machines = Directory(p.join(shared.path, 'machines'));
      final folders = await machines
          .list()
          .where((e) => e is Directory)
          .map((e) => p.basename(e.path))
          .toList();

      expect(folders, hasLength(2));
      expect(
        await File(p.join(machines.path, folders.first, 'library.json'))
            .exists(),
        isTrue,
      );
    });

    test('work done on one machine reaches the other', () async {
      final workTrack = await work.track('Feel Right');
      await work.file(workTrack, quickKey: 'qk-1');
      final camellia = await work.artist('Camellia');
      await work.credit(workTrack, camellia, creditedAs: 'かめりあ');
      await work.rate(workTrack, 95, favorite: true);
      await work.tagTrack(workTrack, await work.tag('Hardcore'));

      final homeTrack = await home.track('Feel Right');
      await home.file(homeTrack, quickKey: 'qk-1');

      await work.sync(shared);
      final outcome = await home.sync(shared);

      expect(outcome.imported, hasLength(1));
      expect(outcome.imported.single.origin, 'Work PC');
      expect(await home.tagsOf('Feel Right'), {'Hardcore'});
      expect(await home.creditsOf('Feel Right'), {'Camellia|mainArtist|かめりあ'});
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        95,
      );
    });

    test('a second sync skips a machine that has not changed', () async {
      await work.track('Ghost').then(work.file);
      await work.sync(shared);

      final first = await home.sync(shared);
      expect(first.imported, hasLength(1));

      final second = await home.sync(shared);
      expect(second.imported, isEmpty);
      expect(second.upToDate.map((p) => p.origin.machineName), ['Work PC']);
      expect(second.summarize(), contains('already up to date'));
    });

    test('and picks it up again once that machine re-exports', () async {
      final workTrack = await work.track('Ghost');
      await work.file(workTrack, quickKey: 'qk-1');
      await work.sync(shared);

      final homeTrack = await home.track('Ghost');
      await home.file(homeTrack, quickKey: 'qk-1');
      await home.sync(shared);

      // Something happens at work, and it publishes again.
      await work.rate(workTrack, 70);
      await work.sync(shared);

      final outcome = await home.sync(shared);
      expect(outcome.imported, hasLength(1));
      expect(
        (await home.trackRow('Ghost')).readNullable<int>('rating'),
        70,
      );
    });

    test('both machines converge, whoever syncs first', () async {
      // Divergence on both sides at once, which is the normal state after a
      // week of using two computers.
      final workTrack = await work.track('Shared');
      await work.file(workTrack, quickKey: 'qk-1');
      await work.tagTrack(workTrack, await work.tag('FromWork'));

      final homeTrack = await home.track('Shared');
      await home.file(homeTrack, quickKey: 'qk-1');
      await home.tagTrack(homeTrack, await home.tag('FromHome'));

      await work.sync(shared);
      await home.sync(shared);
      // Work reads what home published, and home reads work's second write.
      await work.sync(shared);
      await home.sync(shared);

      expect(await work.tagsOf('Shared'), {'FromWork', 'FromHome'});
      expect(await home.tagsOf('Shared'), {'FromWork', 'FromHome'});
    });

    test('a machine lists its peers without importing them', () async {
      await work.track('Ghost').then(work.file);
      await work.sync(shared);

      final peers = await home.peers(shared);
      expect(peers.map((p) => p.origin.machineName), ['Work PC']);
      expect(peers.single.isSelf, isFalse);
      expect(peers.single.counts['tracks'], 1);
      expect(await home.trackCount(), 0, reason: 'listing imports nothing');
    });

    test('rubbish in the shared folder is skipped, not fatal', () async {
      // A half-synced file, or a folder someone dropped something else into.
      final rogue = Directory(p.join(shared.path, 'machines', 'nonsense'));
      await rogue.create(recursive: true);
      await File(p.join(rogue.path, 'library.json')).writeAsString('{oops');

      await work.track('Ghost').then(work.file);
      await work.sync(shared);

      final outcome = await home.sync(shared);
      expect(outcome.imported, hasLength(1));
      expect(outcome.imported.single.origin, 'Work PC');
    });

    test('this computer keeps its identity across syncs', () async {
      final first = await work.identity();
      final second = await work.identity();
      expect(second.machineId, first.machineId);
      expect(second.machineId, isNotEmpty);
      expect(second.machineName, 'Work PC');
    });

    test('audio only travels when it is asked for', () async {
      // The user's own caution: a bundle often goes somewhere metered, so
      // the audio is opt-in and the metadata is not.
      final trackId = await work.track('Ghost');
      await work.file(trackId, quickKey: 'qk-1');

      await work.sync(shared);
      final own = Directory(p.join(
        shared.path,
        'machines',
        (await work.identity()).machineId,
      ));
      expect(
        await Directory(p.join(own.path, 'audio')).exists(),
        isFalse,
        reason: 'audio is off by default',
      );
      expect(await File(p.join(own.path, 'library.json')).exists(), isTrue);

      await work.sync(
        shared,
        export: const TransferExportOptions(includeAudio: true),
      );
      expect(await Directory(p.join(own.path, 'audio')).exists(), isTrue);
    });
  });

  group('artwork', () {
    late Directory scratch;

    /// A one-pixel PNG, so `ImageProbe` recognises real bytes rather than
    /// this having to fake the store.
    final onePixelPng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAF'
      'AAH/q842iQAAAABJRU5ErkJggg==',
    );

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('marmelade-art');
    });

    tearDown(() async {
      if (await scratch.exists()) await scratch.delete(recursive: true);
    });

    test('a picture chosen by hand travels with the bundle', () async {
      // Artwork is the one thing that cannot be carried as a reference: the
      // store is content-addressed, so the digest is the identity and the
      // bytes have to arrive for the row to mean anything.
      final workStore =
          await ArtStore.open(Directory(p.join(scratch.path, 'work-art')));
      final homeStore =
          await ArtStore.open(Directory(p.join(scratch.path, 'home-art')));
      final bundleDir = Directory(p.join(scratch.path, 'bundle'));

      final stored = await workStore.putBytes(onePixelPng);
      final imageId = await work.image(stored!);
      final albumId = await work.album('Album');
      await work.setAlbumImage(albumId, imageId);
      await home.album('Album');

      await LibraryExporter(db: work.db, artStore: workStore).exportTo(
        bundleDir,
        origin: work.origin,
      );

      // The bytes are in the bundle, named by their digest.
      final copied = Directory(p.join(bundleDir.path, 'artwork'));
      expect(await copied.exists(), isTrue);
      expect(await copied.list().length, 1);

      final bundle = TransferBundle.decode(
        await File(p.join(bundleDir.path, 'library.json')).readAsString(),
      );
      final report = await LibraryImporter(db: home.db, artStore: homeStore)
          .import(bundle, bundleDirectory: bundleDir);

      expect(report.imagesAdded, 1);
      final homeImage = await home.albumImageDigest('Album');
      expect(homeImage, stored.sha256);
      // And the file is really in this machine's store, not just referenced.
      expect(await homeStore.exists(stored.storedPath), isTrue);
    });

    test('an image already here is recognised rather than stored twice',
        () async {
      final workStore =
          await ArtStore.open(Directory(p.join(scratch.path, 'work-art')));
      final homeStore =
          await ArtStore.open(Directory(p.join(scratch.path, 'home-art')));
      final bundleDir = Directory(p.join(scratch.path, 'bundle'));

      final stored = await workStore.putBytes(onePixelPng);
      final imageId = await work.image(stored!);
      final albumId = await work.album('Album');
      await work.setAlbumImage(albumId, imageId);

      // Home has the same picture already -- the digest is the same, because
      // the digest is the bytes.
      final hereToo = await homeStore.putBytes(onePixelPng);
      await home.image(hereToo!);
      await home.album('Album');

      await LibraryExporter(db: work.db, artStore: workStore)
          .exportTo(bundleDir, origin: work.origin);
      final report = await LibraryImporter(db: home.db, artStore: homeStore)
          .import(
        TransferBundle.decode(
          await File(p.join(bundleDir.path, 'library.json')).readAsString(),
        ),
        bundleDirectory: bundleDir,
      );

      expect(report.imagesAdded, 0, reason: 'the row was already here');
      expect(await home.imageCount(), 1);
      expect(await home.albumImageDigest('Album'), stored.sha256);
    });

    test('a bundle with no artwork folder still imports its metadata',
        () async {
      // Metadata-only is the common case: it is what a sync folder on a
      // metered connection should carry.
      final workStore =
          await ArtStore.open(Directory(p.join(scratch.path, 'work-art')));
      final bundleDir = Directory(p.join(scratch.path, 'bundle'));

      final stored = await workStore.putBytes(onePixelPng);
      final imageId = await work.image(stored!);
      final albumId = await work.album('Album', year: 2021);
      await work.setAlbumImage(albumId, imageId);
      await work.setAlbumFavourite(albumId);

      await LibraryExporter(db: work.db, artStore: workStore).exportTo(
        bundleDir,
        origin: work.origin,
        options: const TransferExportOptions(includeArtwork: false),
      );
      expect(
        await Directory(p.join(bundleDir.path, 'artwork')).exists(),
        isFalse,
      );

      await home.album('Album', year: 2021);
      final report = await LibraryImporter(db: home.db).import(
        TransferBundle.decode(
          await File(p.join(bundleDir.path, 'library.json')).readAsString(),
        ),
        bundleDirectory: bundleDir,
      );

      // The album's own data arrived; the picture did not, and nothing
      // points at a file this machine does not have.
      expect((await home.albumRow('Album'))!.read<int>('is_favorite'), 1);
      expect(report.imagesAdded, 0);
      expect(await home.albumImageDigest('Album'), isNull);
    });
  });

  group('previewing', () {
    test('reports what would change without writing anything', () async {
      // The same code path as a real import, rolled back -- so the preview
      // cannot drift away from what pressing the button does.
      final workTrack = await work.track('Feel Right');
      await work.file(workTrack, quickKey: 'qk-1');
      await work.rate(workTrack, 90, favorite: true);
      await work.tagTrack(workTrack, await work.tag('Hardcore'));
      await work.artist('AC/DC', neverSplit: true);

      final homeTrack = await home.track('Feel Right');
      await home.file(homeTrack, quickKey: 'qk-1');

      final preview = await home.import(await work.export(), preview: true);

      expect(preview.preview, isTrue);
      expect(preview.tracksMatched, 1);
      expect(preview.tracksUpdated, 1);
      expect(preview.artistsCreated, 1);
      expect(preview.tagLinksAdded, 1);

      // Nothing landed.
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        isNull,
      );
      expect(await home.tagsOf('Feel Right'), isEmpty);
      expect(await home.artistRow('AC/DC'), isNull);
    });

    test('a preview followed by the real import lands the same changes',
        () async {
      final workTrack = await work.track('Feel Right');
      await work.file(workTrack, quickKey: 'qk-1');
      await work.rate(workTrack, 90);
      final homeTrack = await home.track('Feel Right');
      await home.file(homeTrack, quickKey: 'qk-1');

      final bundle = await work.export();
      final preview = await home.import(bundle, preview: true);
      final applied = await home.import(bundle);

      expect(applied.changeCount, preview.changeCount);
      expect(
        (await home.trackRow('Feel Right')).readNullable<int>('rating'),
        90,
      );
    });
  });

  /// Importing into a library that has nothing in it yet.
  ///
  /// The case every first import on a new machine is, and the one that was
  /// broken: with nothing to match against, every entry is created, so the
  /// run starts meeting rows it made itself moments earlier. That path threw
  /// "Null check operator used on a null value" and took the whole import
  /// down before a single row landed.
  group('importing into an empty library', () {
    test('two artists sharing a name stay two, and nothing throws', () async {
      // A library really can hold both: SQLite counts NULL disambiguations as
      // distinct, so duplicates by name are legal and do occur.
      final work = await _Machine.open('Work PC');
      addTearDown(work.db.close);
      await work.artist('Yojiro Noda');
      await work.artist('Yojiro Noda');

      final laptop = await _Machine.open('Laptop');
      addTearDown(laptop.db.close);

      await laptop.importFrom(work);

      expect(await laptop.artistCount('Yojiro Noda'), 2);
    });

    test('two albums of the same name from different years stay two',
        () async {
      // The quieter half of the same bug: these are different records, and
      // folding them together loses one of them silently -- no error, just a
      // library with an album missing.
      final work = await _Machine.open('Work PC');
      addTearDown(work.db.close);
      await work.album('Euphoria', year: 2013);
      await work.album('Euphoria', year: 2021);

      final laptop = await _Machine.open('Laptop');
      addTearDown(laptop.db.close);

      await laptop.importFrom(work);

      expect(await laptop.albumCount('Euphoria'), 2);
    });

    test('a whole library arrives, previewed and then for real', () async {
      final work = await _Machine.open('Work PC');
      addTearDown(work.db.close);
      final artistId = await work.artist('Laur');
      final albumId = await work.album('Sound Chimera', year: 2020, artistId: artistId);
      await work.track('Viyella Tears', albumId: albumId);

      final laptop = await _Machine.open('Laptop');
      addTearDown(laptop.db.close);

      final preview = await laptop.import(await work.export(), preview: true);
      expect(preview.artistsCreated, 1);
      expect(await laptop.artistCount('Laur'), 0, reason: 'a preview writes nothing');

      final applied = await laptop.importFrom(work);
      expect(applied.artistsCreated, 1);
      expect(await laptop.artistCount('Laur'), 1);
      expect(await laptop.albumCount('Sound Chimera'), 1);
    });

    test('importing the same bundle twice changes nothing the second time',
        () async {
      // Matching now looks only at rows that existed before the run, so the
      // guard against duplicates on a re-import is the snapshot itself.
      final work = await _Machine.open('Work PC');
      addTearDown(work.db.close);
      await work.artist('Xomu');
      await work.album('Nightfall', year: 2019);

      final laptop = await _Machine.open('Laptop');
      addTearDown(laptop.db.close);

      await laptop.importFrom(work);
      await laptop.importFrom(work);

      expect(await laptop.artistCount('Xomu'), 1);
      expect(await laptop.albumCount('Nightfall'), 1);
    });
  });

  test('the home layout survives being written to a bundle folder', () async {
    // exportTo re-encodes the bundle after the artwork pass; anything it
    // forgets to carry over is missing from the file while the in-memory
    // bundle looks fine.
    final dir = await Directory.systemTemp.createTemp('marmelade-home-export');
    addTearDown(() => dir.delete(recursive: true));

    await HomeRepository(work.db).addSection(
      title: 'Favourites',
      layout: HomeLayout.list,
    );
    final exporter = LibraryExporter(db: work.db);
    Future<TransferBundle> written(TransferExportOptions options) async {
      await exporter.exportTo(dir, origin: work.origin, options: options);
      return TransferBundle.decode(
        await File(p.join(dir.path, 'library.json')).readAsString(),
      );
    }

    final withHome = await written(const TransferExportOptions());
    expect(withHome.home.map((s) => s.title), contains('Favourites'));

    final without =
        await written(const TransferExportOptions(includeHome: false));
    expect(without.home, isEmpty);
  });

  group('the home page', () {
    /// Empties a machine's home page.
    ///
    /// A fresh database seeds "Recently played", so a destination is never
    /// blank to begin with -- which is exactly why most of these tests say
    /// what they expect *by name* rather than counting sections.
    Future<void> clearHome(_Machine machine) =>
        machine.db.delete(machine.db.homeSections).go();

    /// A section on [machine] holding one collection, one album tile and one
    /// search -- one of each thing that has to survive the trip.
    Future<({int sectionId, int albumId})> arrange(_Machine machine) async {
      await machine.db.delete(machine.db.homeSections).go();
      final home = HomeRepository(machine.db);
      final sectionId = await home.addSection(title: 'Pinned');
      await home.setSectionIcon(sectionId, 0xe3af);
      await home.setSectionCollapsed(sectionId, true);

      final albumId = await machine.album('Antenna');
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );
      final collectionId = await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Soundtracks',
      );
      await home.addItem(
        sectionId: sectionId,
        parentId: collectionId,
        kind: HomeItemKind.album,
        refId: albumId,
      );
      await home.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Loud',
        query: 'tag:hardcore',
        queryType: HomeQueryType.artist,
        querySort: HomeQuerySort.name,
        queryInverted: true,
      );
      return (sectionId: sectionId, albumId: albumId);
    }

    test('travels, with its sections, tree and settings', () async {
      // The whole point: a machine that already has every album still opens
      // on a blank page unless the arrangement comes too.
      await arrange(work);
      await clearHome(home);
      await home.album('Antenna');

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      final section = page.single;
      expect(section.title, 'Pinned');
      expect(section.collapsed, isTrue);
      expect(section.icon, 0xe3af);

      expect(
        [for (final one in section.items) one.kind],
        [HomeItemKind.album, HomeItemKind.collection, HomeItemKind.query],
      );
      // The nesting survived, and its child points at *this* machine's album.
      final collection = section.items[1];
      expect(collection.title, 'Soundtracks');
      expect(collection.children.single.title, 'Antenna');
      // And so does everything that makes a search what it is.
      final search = section.items[2];
      expect(search.label, 'Loud');
      expect(search.query, 'tag:hardcore');
      expect(search.queryType, HomeQueryType.artist);
      expect(search.querySort, HomeQuerySort.name);
      expect(search.queryInverted, isTrue);
    });

    test('a Z-to-A search from an older copy of the app arrives Z to A',
        () async {
      // That machine has no reversal flag and says `nameDescending` instead.
      // Read as an ordinary sort it matches nothing and falls to "as found",
      // which would silently reorder a page on the way in.
      await arrange(work);
      await clearHome(home);
      await home.album('Antenna');

      final json = (await work.export()).toJson();
      final sections = (json['home']! as List).cast<Map<String, Object?>>();
      for (final section in sections) {
        for (final item in (section['items']! as List).cast<Map<String, Object?>>()) {
          if (item['kind'] != 'query') continue;
          item['querySort'] = 'nameDescending';
          item.remove('queryInverted');
        }
      }

      await home.import(TransferBundle.fromJson(json));

      final page = await HomeRepository(home.db).watchHome().first;
      final search = page.single.items.firstWhere(
        (one) => one.kind == HomeItemKind.query,
      );
      expect(search.querySort, HomeQuerySort.name);
      expect(search.queryInverted, isTrue);
    });

    test('a search carries how it gathers its answers and what it leaves out',
        () async {
      await work.db.delete(work.db.homeSections).go();
      final repository = HomeRepository(work.db);
      final sectionId = await repository.addSection(title: 'Songs');
      await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Grouped',
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryGroup: HomeQueryGroup.album,
        queryExcludeDuplicates: true,
      );
      await clearHome(home);

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      final search = page.single.items.single;
      expect(search.queryGroup, HomeQueryGroup.album);
      expect(search.queryExcludeDuplicates, isTrue);
    });

    test('a bundle from before either existed arrives ungrouped, leaving '
        'nothing out', () async {
      // An older copy of the app writes neither key. Absent has to read as
      // "off" -- the only thing those searches ever did -- and not as an error
      // or as whatever the other machine's last search had set.
      await work.db.delete(work.db.homeSections).go();
      final repository = HomeRepository(work.db);
      final sectionId = await repository.addSection(title: 'Songs');
      await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryGroup: HomeQueryGroup.album,
        queryExcludeDuplicates: true,
      );
      await clearHome(home);

      final json = (await work.export()).toJson();
      for (final section in (json['home']! as List).cast<Map<String, Object?>>()) {
        for (final item in (section['items']! as List).cast<Map<String, Object?>>()) {
          item.remove('queryGroup');
          item.remove('queryExcludeDuplicates');
        }
      }
      await home.import(TransferBundle.fromJson(json));

      final page = await HomeRepository(home.db).watchHome().first;
      final search = page.single.items.single;
      expect(search.queryGroup, HomeQueryGroup.none);
      expect(search.queryExcludeDuplicates, isFalse);
    });

    test('a search in a collection arrives as the tile or the block it was',
        () async {
      await work.db.delete(work.db.homeSections).go();
      final repository = HomeRepository(work.db);
      final sectionId = await repository.addSection(title: 'Songs');
      final box = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Box',
      );
      for (final (label, asTile) in [('Block', false), ('Tile', true)]) {
        await repository.addItem(
          sectionId: sectionId,
          parentId: box,
          kind: HomeItemKind.query,
          label: label,
          query: 'tag:hardcore',
          queryAsTile: asTile,
        );
      }
      await clearHome(home);

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      final inside = {
        for (final one in page.single.items.single.children)
          one.label: one.queryAsTile,
      };
      expect(inside, {'Block': false, 'Tile': true});
    });

    test('a bundle from before searches could be tiles still brings the ones '
        'on the page in as tiles', () async {
      // An older copy of the app writes no such key. Inside a collection that
      // reads as "a block", which is all there was; at the top of a section it
      // has to read as a tile, or the search would arrive as something the
      // page has no way to show.
      await work.db.delete(work.db.homeSections).go();
      final repository = HomeRepository(work.db);
      final sectionId = await repository.addSection(title: 'Songs');
      await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.query,
        label: 'Top',
        query: 'tag:hardcore',
      );
      final box = await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Box',
      );
      await repository.addItem(
        sectionId: sectionId,
        parentId: box,
        kind: HomeItemKind.query,
        label: 'Inside',
        query: 'tag:hardcore',
      );
      await clearHome(home);

      final json = (await work.export()).toJson();
      for (final section in (json['home']! as List).cast<Map<String, Object?>>()) {
        for (final item in (section['items']! as List).cast<Map<String, Object?>>()) {
          item.remove('queryAsTile');
        }
      }
      await home.import(TransferBundle.fromJson(json));

      final page = await HomeRepository(home.db).watchHome().first;
      final top = page.single.items.firstWhere((one) => one.label == 'Top');
      final box2 = page.single.items.firstWhere((one) => one.label == 'Box');
      expect(top.queryAsTile, isTrue);
      expect(box2.children.single.queryAsTile, isFalse);
    });

    test('a section filled from favourites arrives still filled from them, '
        'at the same length', () async {
      await work.db.delete(work.db.homeSections).go();
      final repository = HomeRepository(work.db);
      final sectionId = await repository.addSection(title: 'Loved');
      await repository.setSectionSource(
        sectionId,
        HomeSectionSource.favouriteAlbums,
      );
      await repository.setSectionLimit(sectionId, 50);
      await clearHome(home);

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      expect(page.single.title, 'Loved');
      expect(page.single.source, HomeSectionSource.favouriteAlbums);
      expect(page.single.itemLimit, 50);
    });

    test('a tile points at the importing machine’s own row, not the id '
        'it had over there', () async {
      // The id an album has on one machine means nothing on the other, which
      // is the single thing most likely to go wrong here.
      await arrange(work);
      await clearHome(home);
      // Give the destination a different id for the same album by making
      // some other rows first.
      for (var i = 0; i < 5; i++) {
        await home.album('Filler $i');
      }
      final localId = await home.album('Antenna');

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      expect(page.single.items.first.refId, localId);
    });

    test('a tile whose target did not come across is dropped, not dangling',
        () async {
      // The usual way this happens: the bundle carries the album a tile
      // points at, so that resolves -- but playlists are opt-out, and a
      // playlist tile whose playlist was skipped points at nothing.
      await arrange(work);
      await clearHome(home);
      final playlistId = await work.db.into(work.db.playlists).insert(
            PlaylistsCompanion.insert(name: 'Mine', nameKey: 'mine'),
          );
      final section = (await HomeRepository(work.db).watchHome().first).single;
      await HomeRepository(work.db).addItem(
        sectionId: section.id,
        kind: HomeItemKind.playlist,
        refId: playlistId,
      );

      await home.import(
        await work.export(),
        options: const TransferImportOptions(importPlaylists: false),
      );

      final page = await HomeRepository(home.db).watchHome().first;
      expect(
        [for (final one in page.single.items) one.kind],
        isNot(contains(HomeItemKind.playlist)),
        reason: 'a tile that opens nothing is worse than no tile',
      );
      // Everything whose target did travel is still there.
      expect(
        [for (final one in page.single.items) one.kind],
        containsAll([
          HomeItemKind.album,
          HomeItemKind.collection,
          HomeItemKind.query,
        ]),
      );
    });

    /// A franchise on [machine], by name.
    Future<int> franchise(_Machine machine, String name) =>
        machine.db.into(machine.db.copyrights).insert(
              CopyrightsCompanion.insert(
                name: name,
                nameKey: name.toLowerCase(),
              ),
            );

    /// A section called 'Pinned' on [machine] holding one tile for [copyrightId].
    Future<void> pinFranchise(_Machine machine, int copyrightId) async {
      await machine.db.delete(machine.db.homeSections).go();
      final repository = HomeRepository(machine.db);
      final sectionId = await repository.addSection(title: 'Pinned');
      await repository.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.copyright,
        refId: copyrightId,
      );
    }

    test('a franchise tile points at the importing machine’s own franchise',
        () async {
      // Pinned over there under one id, and known here under another: the tile
      // has to follow the franchise, which is matched by its name.
      await pinFranchise(work, await franchise(work, 'Madoka'));
      await clearHome(home);
      for (var i = 0; i < 4; i++) {
        await franchise(home, 'Filler $i');
      }
      final localId = await franchise(home, 'Madoka');

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      final tile = page.single.items.single;
      expect(tile.kind, HomeItemKind.copyright);
      expect(tile.refId, localId);
      expect(tile.title, 'Madoka');
    });

    test('a franchise this machine did not have comes in with its tile',
        () async {
      await pinFranchise(work, await franchise(work, 'Madoka'));
      await clearHome(home);

      await home.import(await work.export());

      final page = await HomeRepository(home.db).watchHome().first;
      expect(page.single.items.single.title, 'Madoka');
    });

    test('a franchise tile the bundle cannot account for is dropped, not '
        'dangling', () async {
      // Nothing in the file says what franchise number 999 is, so there is
      // nothing for the tile to open.
      await pinFranchise(work, await franchise(work, 'Madoka'));
      await clearHome(home);

      final json = (await work.export()).toJson();
      for (final section in (json['home']! as List).cast<Map<String, Object?>>()) {
        for (final item in (section['items']! as List).cast<Map<String, Object?>>()) {
          item['refId'] = 999;
        }
      }
      await home.import(TransferBundle.fromJson(json));

      final page = await HomeRepository(home.db).watchHome().first;
      expect(page.single.items, isEmpty);
    });

    test('left out when the exporter was told to leave it out', () async {
      await arrange(work);

      final bundle = await LibraryExporter(db: work.db)
          .buildBundle(origin: work.origin, includeHome: false);

      expect(bundle.home, isEmpty);
    });

    test('not imported when the importer was told not to', () async {
      await arrange(work);
      await clearHome(home);
      await home.album('Antenna');

      await home.import(
        await work.export(),
        options: const TransferImportOptions(importHome: false),
      );

      final page = await HomeRepository(home.db).watchHome().first;
      expect(page, isEmpty);
    });

    test('a section this machine already has is left alone', () async {
      // Keeping mine is the default everywhere in this importer, and an
      // arrangement is somebody's work -- the bundle cannot know whose is
      // newer.
      await arrange(work);
      await clearHome(home);
      await home.album('Antenna');
      final mine = HomeRepository(home.db);
      final sectionId = await mine.addSection(title: 'Pinned');
      await mine.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mine alone',
      );

      final report = await home.import(await work.export());

      final page = await mine.watchHome().first;
      expect(page.single.items.single.title, 'Mine alone');
      expect(report.homeSectionsSkipped, 1);
    });

    test('prefer theirs rebuilds a section of the same name', () async {
      // "I did the real work over there", which is exactly what that policy
      // is for.
      await arrange(work);
      await clearHome(home);
      await home.album('Antenna');
      final mine = HomeRepository(home.db);
      final sectionId = await mine.addSection(title: 'Pinned');
      await mine.addItem(
        sectionId: sectionId,
        kind: HomeItemKind.collection,
        label: 'Mine alone',
      );

      await home.import(
        await work.export(),
        options: const TransferImportOptions(
          conflicts: TransferConflictPolicy.preferTheirs,
        ),
      );

      final page = await mine.watchHome().first;
      expect(page, hasLength(1), reason: 'rebuilt, not duplicated');
      expect(
        [for (final one in page.single.items) one.title],
        ['Antenna', 'Soundtracks', 'Loud'],
      );
    });

    test('a section the bundle never mentions is never removed', () async {
      // Deletions do not propagate here any more than anywhere else.
      await arrange(work);
      await home.album('Antenna');
      final mine = HomeRepository(home.db);
      await mine.addSection(title: 'Only here');

      await home.import(await work.export());

      final page = await mine.watchHome().first;
      expect(
        [for (final one in page) one.title],
        containsAll(['Only here', 'Pinned']),
      );
    });

    test('a collection’s own picture is listed for the artwork pass',
        () async {
      // Those images are often referenced nowhere else in the library, so
      // the exporter has to ask for them by name or they never travel.
      await arrange(work);
      final imageId = await work.db.into(work.db.images).insert(
            ImagesCompanion.insert(
              sha256: 'abc123',
              storedPath: 'ab/abc123.jpg',
              mimeType: 'image/jpeg',
              byteSize: 10,
              kind: ImageKind.userProvided,
            ),
          );
      final page = await HomeRepository(work.db).watchHome().first;
      final collection = page.single.items
          .firstWhere((one) => one.kind == HomeItemKind.collection);
      await HomeRepository(work.db).setItemImage(collection.id, imageId);

      final bundle = await work.export();

      expect(
        [for (final one in bundle.images) one.sha256],
        contains('abc123'),
      );
    });
  });

  group('franchises and characters', () {
    Future<int> copyright(
      _Machine m,
      String name, {
      String? description,
      List<String> aliases = const [],
    }) async {
      final id = await m.db.into(m.db.copyrights).insert(
            CopyrightsCompanion.insert(
              name: name,
              nameKey: name.toLowerCase(),
              description: Value(description),
            ),
          );
      for (final alias in aliases) {
        await m.db.into(m.db.copyrightAliases).insert(
              CopyrightAliasesCompanion.insert(
                copyrightId: id,
                alias: alias,
                aliasKey: alias.toLowerCase(),
              ),
            );
      }
      return id;
    }

    Future<int> character(
      _Machine m,
      String name, {
      int? inCopyright,
      List<int> voices = const [],
    }) async {
      final id = await m.db.into(m.db.artists).insert(ArtistsCompanion.insert(
            name: name,
            nameKey: name.toLowerCase(),
            kind: const Value(ArtistKind.character),
            copyrightId: Value(inCopyright),
          ));
      var order = 0;
      for (final voice in voices) {
        await m.db.into(m.db.characterVoices).insert(
              CharacterVoicesCompanion.insert(
                characterId: id,
                actorId: voice,
                sortOrder: Value(order++),
              ),
            );
      }
      return id;
    }

    /// Franchise name -> its other titles, in the order they were added.
    Future<Map<String, List<String>>> franchisesOn(_Machine m) async {
      final found = <String, List<String>>{};
      for (final row in await (m.db.select(m.db.copyrights)
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get()) {
        found[row.name] = [
          for (final alias in await (m.db.select(m.db.copyrightAliases)
                ..where((a) => a.copyrightId.equals(row.id))
                ..orderBy([(a) => OrderingTerm.asc(a.id)]))
              .get())
            alias.alias,
        ];
      }
      return found;
    }

    /// The name of the franchise a row points at, or null.
    Future<String?> franchiseOfArtist(_Machine m, String name) async {
      final row = await (m.db.select(m.db.artists)
            ..where((a) => a.name.equals(name)))
          .getSingle();
      if (row.copyrightId == null) return null;
      return (await (m.db.select(m.db.copyrights)
                ..where((c) => c.id.equals(row.copyrightId!)))
              .getSingle())
          .name;
    }

    Future<String?> franchiseOfAlbum(_Machine m, String title) async {
      final row = await (m.db.select(m.db.albums)
            ..where((a) => a.title.equals(title)))
          .getSingle();
      if (row.copyrightId == null) return null;
      return (await (m.db.select(m.db.copyrights)
                ..where((c) => c.id.equals(row.copyrightId!)))
              .getSingle())
          .name;
    }

    Future<String?> franchiseOfTrack(_Machine m, String title) async {
      final row = await (m.db.select(m.db.tracks)
            ..where((t) => t.title.equals(title)))
          .getSingle();
      if (row.copyrightId == null) return null;
      return (await (m.db.select(m.db.copyrights)
                ..where((c) => c.id.equals(row.copyrightId!)))
              .getSingle())
          .name;
    }

    /// Who plays [character] on [m], in the order they are listed.
    Future<List<String>> voicesOf(_Machine m, String character) async {
      final rows = await m.db.customSelect(
        'SELECT v.name AS name FROM character_voices cv '
        'JOIN artists c ON c.id = cv.character_id '
        'JOIN artists v ON v.id = cv.actor_id '
        'WHERE c.name = ?1 ORDER BY cv.sort_order, cv.id',
        variables: [Variable(character)],
      ).get();
      return [for (final row in rows) row.read<String>('name')];
    }

    Future<ArtistKind> kindOf(_Machine m, String name) async => (await (m.db
                .select(m.db.artists)
              ..where((a) => a.name.equals(name)))
            .getSingle())
        .kind;

    /// The same music on both machines, with the franchise filed on one of them:
    /// a soundtrack by an actor, a character credited on it, and a song of its
    /// own, all matched by their files.
    Future<void> arrange() async {
      final madoka = await copyright(
        work,
        'Puella Magi Madoka Magica',
        description: 'An anime.',
        aliases: ['Mahou Shoujo Madoka Magica', 'まどか☆マギカ'],
      );
      final aoi = await work.artist('Aoi Yuki');
      final other = await work.artist('Another Voice');
      final kaname = await character(
        work,
        'Madoka Kaname',
        inCopyright: madoka,
        voices: [other, aoi],
      );

      final soundtrack = await work.album('Soundtrack');
      await work.db.update(work.db.albums).write(
            AlbumsCompanion(copyrightId: Value(madoka)),
          );
      final theme = await work.track('Credens justitiam', albumId: soundtrack);
      await work.file(theme, quickKey: 'qk-theme');
      await work.credit(theme, kaname);
      final own = await work.track('Own Filing');
      await work.file(own, quickKey: 'qk-own');
      await (work.db.update(work.db.tracks)..where((t) => t.id.equals(own)))
          .write(TracksCompanion(copyrightId: Value(madoka)));

      // The same music, with nothing filed, on the other machine.
      await home.artist('Aoi Yuki');
      final homeSoundtrack = await home.album('Soundtrack');
      await home.file(
        await home.track('Credens justitiam', albumId: homeSoundtrack),
        quickKey: 'qk-theme',
      );
      await home.file(await home.track('Own Filing'), quickKey: 'qk-own');
    }

    group('exporting', () {
      test('carries a franchise with its other titles and notes', () async {
        await arrange();

        final bundle = await work.export();

        final franchise = bundle.copyrights.single;
        expect(franchise.name, 'Puella Magi Madoka Magica');
        expect(franchise.nameKey, 'puella magi madoka magica');
        expect(franchise.description, 'An anime.');
        expect(franchise.aliases.map((a) => a.alias),
            ['Mahou Shoujo Madoka Magica', 'まどか☆マギカ']);
        expect(bundle.counts['copyrights'], 1);
      });

      test('carries what is in it, from the side that is in it', () async {
        await arrange();

        final bundle = await work.export();
        final franchise = bundle.copyrights.single.id;

        final kaname =
            bundle.artists.singleWhere((a) => a.name == 'Madoka Kaname');
        expect(kaname.kind, 'character');
        expect(kaname.copyrightId, franchise);
        expect(bundle.albums.single.copyrightId, franchise);
        expect(
          bundle.tracks.singleWhere((t) => t.title == 'Own Filing').copyrightId,
          franchise,
        );
        // Not filed: the song that follows its album says nothing itself.
        expect(
          bundle.tracks
              .singleWhere((t) => t.title == 'Credens justitiam')
              .copyrightId,
          isNull,
        );
      });

      test('carries who plays a character, in the order they are listed',
          () async {
        await arrange();

        final bundle = await work.export();

        final names = {for (final a in bundle.artists) a.id: a.name};
        final kaname =
            bundle.artists.singleWhere((a) => a.name == 'Madoka Kaname');
        expect([for (final id in kaname.voices) names[id]],
            ['Another Voice', 'Aoi Yuki']);
        // Said on the character's side only.
        expect(
          bundle.artists.where((a) => a.name != 'Madoka Kaname').every(
                (a) => a.voices.isEmpty,
              ),
          isTrue,
        );
      });

      test('says nothing of franchises when there are none', () async {
        await work.artist('Camellia');

        final bundle = await work.export();

        expect(bundle.copyrights, isEmpty);
        final json = bundle.toJson();
        expect((json['artists']! as List).single, isNot(contains('voices')));
        expect((json['artists']! as List).single,
            isNot(contains('copyrightId')));
      });

      test('carries a franchise\'s picture with the others', () async {
        final franchise = await copyright(work, 'Madoka');
        final imageId = await work.db.into(work.db.images).insert(
              ImagesCompanion.insert(
                sha256: 'cafe01',
                storedPath: 'ca/cafe01.jpg',
                mimeType: 'image/jpeg',
                byteSize: 10,
                kind: ImageKind.userProvided,
              ),
            );
        await (work.db.update(work.db.copyrights)
              ..where((c) => c.id.equals(franchise)))
            .write(CopyrightsCompanion(imageId: Value(imageId)));

        final bundle = await work.export();

        expect(bundle.copyrights.single.imageId, imageId);
        expect([for (final i in bundle.images) i.sha256], ['cafe01']);
      });
    });

    group('the bundle format', () {
      test('survives a round trip through JSON', () async {
        await arrange();
        final bundle = await work.export();

        final back = TransferBundle.decode(bundle.encode());

        expect(back.copyrights.single.name, 'Puella Magi Madoka Magica');
        expect(back.copyrights.single.aliases.map((a) => a.alias),
            ['Mahou Shoujo Madoka Magica', 'まどか☆マギカ']);
        final kaname =
            back.artists.singleWhere((a) => a.name == 'Madoka Kaname');
        expect(kaname.copyrightId, back.copyrights.single.id);
        expect(kaname.voices, hasLength(2));
        expect(back.albums.single.copyrightId, back.copyrights.single.id);
      });

      test('a bundle from before there were franchises reads as having none',
          () {
        final older = TransferBundle.decode(jsonEncode({
          'kind': 'marmelade-library',
          'schema': 1,
          'origin': {'machineId': 'old', 'machineName': 'Old PC'},
          'exportedAt': '2026-01-01T00:00:00Z',
          'artists': [
            {'id': 1, 'name': 'Camellia', 'nameKey': 'camellia'},
          ],
        }));

        expect(older.copyrights, isEmpty);
        expect(older.artists.single.copyrightId, isNull);
        expect(older.artists.single.voices, isEmpty);
      });
    });

    group('importing into an empty library', () {
      test('brings the franchise, its other titles and its notes', () async {
        await arrange();

        final report = await home.importFrom(work);

        expect(await franchisesOn(home), {
          'Puella Magi Madoka Magica': [
            'Mahou Shoujo Madoka Magica',
            'まどか☆マギカ',
          ],
        });
        expect(
          (await home.db.select(home.db.copyrights).getSingle()).description,
          'An anime.',
        );
        expect(report.copyrightsCreated, 1);
      });

      test('puts a character back in its franchise, still a character, with '
          'who plays it in the order they were listed', () async {
        await arrange();

        final report = await home.importFrom(work);

        expect(await kindOf(home, 'Madoka Kaname'), ArtistKind.character);
        expect(await franchiseOfArtist(home, 'Madoka Kaname'),
            'Puella Magi Madoka Magica');
        expect(await voicesOf(home, 'Madoka Kaname'),
            ['Another Voice', 'Aoi Yuki']);
        expect(report.voicesAdded, 2);
      });

      test('files the albums and songs that were filed, and only those',
          () async {
        await arrange();

        await home.importFrom(work);

        expect(await franchiseOfAlbum(home, 'Soundtrack'),
            'Puella Magi Madoka Magica');
        expect(await franchiseOfTrack(home, 'Own Filing'),
            'Puella Magi Madoka Magica');
        expect(await franchiseOfTrack(home, 'Credens justitiam'), isNull);
      });

      test('creates an album that is not here, already in its franchise',
          () async {
        final madoka = await copyright(work, 'Madoka');
        final lonely = await work.album('Lonely Album');
        await (work.db.update(work.db.albums)
              ..where((a) => a.id.equals(lonely)))
            .write(AlbumsCompanion(copyrightId: Value(madoka)));

        await home.importFrom(work);

        expect(await franchiseOfAlbum(home, 'Lonely Album'), 'Madoka');
      });

      test('uses the artist already here as the voice, not a second one',
          () async {
        await arrange();

        await home.importFrom(work);

        final aoi = await (home.db.select(home.db.artists)
              ..where((a) => a.name.equals('Aoi Yuki')))
            .get();
        expect(aoi, hasLength(1));
      });
    });

    group('importing onto what is here', () {
      test('is one franchise, not two, when both machines have it', () async {
        await arrange();
        await copyright(home, 'Puella Magi Madoka Magica',
            aliases: ['Madoka']);

        final report = await home.importFrom(work);

        expect(await franchisesOn(home), {
          'Puella Magi Madoka Magica': [
            'Madoka',
            'Mahou Shoujo Madoka Magica',
            'まどか☆マギカ',
          ],
        });
        expect(report.copyrightsCreated, 0);
      });

      test('fills a blank note, and leaves one that is written', () async {
        await arrange();
        final here = await copyright(home, 'Puella Magi Madoka Magica');

        final first = await home.importFrom(work);
        expect(
          (await (home.db.select(home.db.copyrights)
                    ..where((c) => c.id.equals(here)))
                  .getSingle())
              .description,
          'An anime.',
        );
        expect(first.copyrightsUpdated, 1);

        await (home.db.update(home.db.copyrights)
              ..where((c) => c.id.equals(here)))
            .write(const CopyrightsCompanion(description: Value('My notes.')));
        final second = await home.importFrom(work);

        expect(
          (await (home.db.select(home.db.copyrights)
                    ..where((c) => c.id.equals(here)))
                  .getSingle())
              .description,
          'My notes.',
        );
        expect(second.conflictsKept, greaterThan(0),
            reason: 'a disagreement is counted, not silent');
      });

      test('takes the bundle\'s notes when asked to prefer them', () async {
        await arrange();
        final here = await copyright(home, 'Puella Magi Madoka Magica',
            description: 'My notes.');

        await home.import(
          await work.export(),
          options: const TransferImportOptions(
            conflicts: TransferConflictPolicy.preferTheirs,
          ),
        );

        expect(
          (await (home.db.select(home.db.copyrights)
                    ..where((c) => c.id.equals(here)))
                  .getSingle())
              .description,
          'An anime.',
        );
      });

      test('knows a franchise by a name it kept, when it was renamed here',
          () async {
        // The same franchise: it was called "Madoka" on the work machine and has
        // been renamed on this one, which kept the old name as another title.
        final workOne = await copyright(work, 'Madoka');
        await character(work, 'Madoka Kaname', inCopyright: workOne);
        await copyright(home, 'Puella Magi Madoka Magica', aliases: ['Madoka']);

        final report = await home.importFrom(work);

        expect((await franchisesOn(home)).keys, ['Puella Magi Madoka Magica']);
        expect(report.copyrightsCreated, 0);
        expect(await franchiseOfArtist(home, 'Madoka Kaname'),
            'Puella Magi Madoka Magica');
      });

      test('does not take a title that is the franchise\'s own name as another '
          'title of it', () async {
        await copyright(work, 'Madoka', aliases: ['MADOKA!', 'Mahou']);
        await copyright(home, 'Madoka');

        await home.importFrom(work);

        // "MADOKA!" is the name, as far as every lookup is concerned.
        expect(await franchisesOn(home), {'Madoka': ['Mahou']});
      });

      test('adds a voice and never takes one away, after the ones already '
          'listed', () async {
        final workFranchise = await copyright(work, 'Madoka');
        final workAoi = await work.artist('Aoi Yuki');
        await character(work, 'Madoka Kaname',
            inCopyright: workFranchise, voices: [workAoi]);

        final homeFranchise = await copyright(home, 'Madoka');
        final homeSomeone = await home.artist('Somebody Else');
        final homeSecond = await home.artist('Second Voice');
        await character(home, 'Madoka Kaname',
            inCopyright: homeFranchise, voices: [homeSomeone, homeSecond]);

        final report = await home.importFrom(work);

        expect(await voicesOf(home, 'Madoka Kaname'),
            ['Somebody Else', 'Second Voice', 'Aoi Yuki']);
        expect(report.voicesAdded, 1);
      });

      test('counts a voice, and a franchise on an artist, as a change, so what '
          'is built from them is rebuilt', () async {
        // The search index is rebuilt after an import only when something
        // changed, and a franchise's text is built from these.
        final workFranchise = await copyright(work, 'Madoka');
        final workAoi = await work.artist('Aoi Yuki');
        await character(work, 'Madoka Kaname',
            inCopyright: workFranchise, voices: [workAoi]);
        final homeFranchise = await copyright(home, 'Madoka');
        await home.artist('Aoi Yuki');
        await character(home, 'Madoka Kaname');
        final homeFate = await copyright(home, 'Fate');
        expect(homeFate, isNot(homeFranchise));

        final report = await home.importFrom(work);

        expect(report.voicesAdded, 1);
        expect(report.artistsUpdated, 1, reason: 'the franchise was filled in');
        expect(report.changedNothing, isFalse);
      });

      test('a voice alone is a change', () async {
        final workFranchise = await copyright(work, 'Madoka');
        final workAoi = await work.artist('Aoi Yuki');
        await character(work, 'Madoka Kaname',
            inCopyright: workFranchise, voices: [workAoi]);
        final homeFranchise = await copyright(home, 'Madoka');
        await home.artist('Aoi Yuki');
        await character(home, 'Madoka Kaname', inCopyright: homeFranchise);

        final report = await home.importFrom(work);

        expect(report.voicesAdded, 1);
        expect(report.copyrightsCreated, 0);
        expect(report.artistsUpdated, 0);
        expect(report.changedNothing, isFalse,
            reason: 'it is the only thing that changed');
      });

      test('keeps the franchise a character is already in, and says so',
          () async {
        final workFranchise = await copyright(work, 'Madoka');
        await character(work, 'Madoka Kaname', inCopyright: workFranchise);
        final homeFate = await copyright(home, 'Fate');
        await character(home, 'Madoka Kaname', inCopyright: homeFate);

        final report = await home.importFrom(work);

        expect(await franchiseOfArtist(home, 'Madoka Kaname'), 'Fate');
        expect(report.conflictsKept, greaterThan(0));
        // Both franchises are here now: the bundle's is brought across too.
        expect((await franchisesOn(home)).keys, containsAll(['Fate', 'Madoka']));
      });

      test('files a character that was in no franchise here', () async {
        final workFranchise = await copyright(work, 'Madoka');
        await character(work, 'Madoka Kaname', inCopyright: workFranchise);
        await character(home, 'Madoka Kaname');

        await home.importFrom(work);

        expect(await franchiseOfArtist(home, 'Madoka Kaname'), 'Madoka');
      });

      test('says a person is a character only where this machine had not '
          'decided', () async {
        final workFranchise = await copyright(work, 'Madoka');
        await character(work, 'Madoka Kaname', inCopyright: workFranchise);
        // Here it was left undecided -- the kind a scan gives -- and there it
        // was a character.
        await home.artist('Madoka Kaname');

        await home.importFrom(work);

        expect(await kindOf(home, 'Madoka Kaname'), ArtistKind.character);
      });

      test('importing it again changes nothing', () async {
        await arrange();
        await home.importFrom(work);

        final again = await home.importFrom(work);

        expect(again.copyrightsCreated, 0);
        expect(again.copyrightsUpdated, 0);
        expect(again.voicesAdded, 0);
        expect(again.aliasesAdded, 0);
        expect(again.changedNothing, isTrue);
        expect(await voicesOf(home, 'Madoka Kaname'),
            ['Another Voice', 'Aoi Yuki']);
        expect((await franchisesOn(home)).length, 1);
      });
    });

    group('previewing', () {
      test('says what it would bring, and brings nothing', () async {
        await arrange();

        final report = await home.import(await work.export(), preview: true);

        expect(report.copyrightsCreated, 1);
        expect(report.voicesAdded, 2);
        expect(await franchisesOn(home), isEmpty);
        expect(await voicesOf(home, 'Madoka Kaname'), isEmpty);
      });

      test('names what it found in the summary', () async {
        await arrange();

        final report = await home.import(await work.export(), preview: true);

        expect(report.summarize(), contains('1 copyrights added'));
        expect(report.summarize(), contains('2 voices added'));
      });
    });

    group('a bundle that points at what it did not carry', () {
      test('leaves a reference to a franchise it lacks as nothing',
          () async {
        final bundle = TransferBundle(
          origin: const TransferOrigin(machineId: 'x', machineName: 'X'),
          exportedAt: DateTime.utc(2026),
          artists: const [
            TransferArtist(
              id: 1,
              name: 'Madoka Kaname',
              nameKey: 'madoka kaname',
              kind: 'character',
              copyrightId: 99,
              voices: [98, 1],
            ),
          ],
        );

        final report = await home.import(bundle);

        expect(await franchiseOfArtist(home, 'Madoka Kaname'), isNull);
        // Nobody to play them, and nobody is their own voice.
        expect(await voicesOf(home, 'Madoka Kaname'), isEmpty);
        expect(report.voicesAdded, 0);
      });

      test('ignores a franchise with nothing in its name to be found by',
          () async {
        final bundle = TransferBundle(
          origin: const TransferOrigin(machineId: 'x', machineName: 'X'),
          exportedAt: DateTime.utc(2026),
          copyrights: const [
            TransferCopyright(id: 1, name: '???', nameKey: ''),
          ],
        );

        final report = await home.import(bundle);

        expect(await franchisesOn(home), isEmpty);
        expect(report.copyrightsCreated, 0);
      });
    });

    group('parts', () {
      Future<int> part(
        _Machine m,
        String name, {
        String franchise = 'Puella Magi Madoka Magica',
        int? parent,
        String kind = 'part',
        int order = 0,
        String? releaseDate,
        String? notes,
      }) async {
        final copyright = await (m.db.select(m.db.copyrights)
              ..where((c) => c.name.equals(franchise)))
            .getSingle();
        return m.db.into(m.db.copyrightParts).insert(
              CopyrightPartsCompanion.insert(
                copyrightId: copyright.id,
                parentId: Value(parent),
                name: name,
                kind: Value(kind),
                sortOrder: Value(order),
                releaseDate: Value(releaseDate),
                notes: Value(notes),
              ),
            );
      }

      Future<void> place(
        _Machine m,
        int part,
        String title, {
        String? role,
        int order = 0,
      }) async {
        final track = await (m.db.select(m.db.tracks)
              ..where((t) => t.title.equals(title)))
            .getSingle();
        await m.db.into(m.db.copyrightPartTracks).insert(
              CopyrightPartTracksCompanion.insert(
                partId: part,
                trackId: track.id,
                role: Value(role),
                sortOrder: Value(order),
              ),
            );
      }

      /// Every part on [m] as "Parent / Name (kind)", in tree order, with its
      /// songs and their roles.
      Future<Map<String, List<String>>> tree(_Machine m) async {
        final rows = await m.db.customSelect(
          'SELECT p.id, p.name, p.kind, p.parent_id, p.sort_order, '
          'q.name AS parent FROM copyright_parts p '
          'LEFT JOIN copyright_parts q ON q.id = p.parent_id '
          'ORDER BY p.parent_id IS NOT NULL, p.parent_id, p.sort_order, p.id',
        ).get();
        return {
          for (final row in rows)
            '${row.readNullable<String>('parent') ?? '-'} / '
                '${row.read<String>('name')} (${row.read<String>('kind')})': [
              for (final member in await m.db.customSelect(
                'SELECT t.title, m.role FROM copyright_part_tracks m '
                'JOIN tracks t ON t.id = m.track_id WHERE m.part_id = ?1 '
                'ORDER BY m.sort_order, m.id',
                variables: [Variable(row.read<int>('id'))],
              ).get())
                '${member.read<String>('title')}'
                    '${member.readNullable<String>('role') == null ? '' : ' as ${member.read<String>('role')}'}',
            ],
        };
      }

      /// The anime, its first season with an opening, and a film inside it.
      Future<void> laidOut() async {
        await arrange();
        final season = await part(
          work,
          'Season 1',
          kind: 'season',
          releaseDate: '2011',
          notes: 'Twelve episodes.',
        );
        await place(work, season, 'Credens justitiam', role: 'score');
        await place(work, season, 'Own Filing', role: 'opening', order: 1);
        final film = await part(
          work,
          'Rebellion',
          kind: 'movie',
          parent: season,
        );
        await place(work, film, 'Own Filing', role: 'insert');
      }

      test('travel inside their franchise, as a tree with songs and roles, and '
          'survive being written out and read back', () async {
        await laidOut();

        final bundle = TransferBundle.decode((await work.export()).encode());

        final parts = bundle.copyrights.single.parts;
        expect([for (final p in parts) (p.name, p.kind)], [
          ('Season 1', 'season'),
          ('Rebellion', 'movie'),
        ]);
        expect(parts.last.parentId, parts.first.id);
        expect((parts.first.releaseDate, parts.first.notes),
            ('2011', 'Twelve episodes.'));
        final titles = {for (final t in bundle.tracks) t.id: t.title};
        expect(
          [for (final m in parts.first.tracks) (titles[m.trackId], m.role)],
          [('Credens justitiam', 'score'), ('Own Filing', 'opening')],
        );
      });

      test('carry their place on the Path, and never move one set here', () async {
        await arrange();
        Future<void> path(_Machine m, {required double seasonAt}) async {
          final season = await part(m, 'Season 1', kind: 'season');
          final film = await part(m, 'Rebellion', kind: 'movie', order: 1);
          await place(m, season, 'Credens justitiam');
          await place(m, film, 'Own Filing');
          await (m.db.update(m.db.copyrightParts)..where((p) => p.id.equals(season)))
              .write(CopyrightPartsCompanion(height: Value(seasonAt)));
          await (m.db.update(m.db.copyrightParts)..where((p) => p.id.equals(film)))
              .write(CopyrightPartsCompanion(height: const Value(-1.5), branchOf: Value(season)));
        }

        await path(work, seasonAt: -1);
        final bundle = TransferBundle.decode((await work.export()).encode());
        final sent = bundle.copyrights.single.parts;
        expect([for (final p in sent) (p.name, p.height)], [('Season 1', -1.0), ('Rebellion', -1.5)]);
        expect(sent.last.branchOf, sent.first.id);

        await home.importFrom(work);
        Future<Map<String, (double?, String?)>> placed(_Machine m) async => {
              for (final row in await m.db.customSelect(
                'SELECT p.name, p.height, b.name AS origin FROM copyright_parts p '
                'LEFT JOIN copyright_parts b ON b.id = p.branch_of',
              ).get())
                row.read<String>('name'): (row.readNullable<double>('height'), row.readNullable<String>('origin')),
            };
        expect(await placed(home), {'Season 1': (-1.0, null), 'Rebellion': (-1.5, 'Season 1')});

        // A height chosen here since stays.
        await (home.db.update(home.db.copyrightParts)..where((p) => p.name.equals('Season 1')))
            .write(const CopyrightPartsCompanion(height: Value(3)));
        await home.importFrom(work);
        expect((await placed(home))['Season 1'], (3.0, null));
      });

      test('carry how places are drawn on the map and the ways between them, '
          'keeping a shape drawn here', () async {
        await arrange();
        final season = await part(work, 'Season 1', kind: 'season');
        final film = await part(work, 'Rebellion', kind: 'movie', order: 1);
        await (work.db.update(work.db.copyrightParts)..where((p) => p.id.equals(season)))
            .write(const CopyrightPartsCompanion(mapShape: Value('{"node":[0,0],"size":30}')));
        await (work.db.update(work.db.copyrightParts)..where((p) => p.id.equals(film)))
            .write(const CopyrightPartsCompanion(mapShape: Value('{"node":[100,0]}')));
        await work.db.into(work.db.partLinks).insert(PartLinksCompanion.insert(
            fromPartId: season, toPartId: film, label: const Value('Then'), oneWay: const Value(true)));

        final json = (await work.export()).toJson();
        final sent = ((json['copyrights']! as List).single as Map)['parts'] as List;
        expect((sent.first as Map)['mapShape'], {'node': [0.0, 0.0], 'size': 30.0},
            reason: 'an object in the bundle, so it reads');
        expect((sent.first as Map)['links'], [
          {'to': film, 'label': 'Then', 'oneWay': true},
        ]);

        final report = await home.importFrom(work);
        Future<Map<String, String?>> shapes() async => {
              for (final p in await home.db.select(home.db.copyrightParts).get()) p.name: p.mapShape,
            };
        expect(await shapes(), {
          'Season 1': '{"node":[0.0,0.0],"size":30.0}',
          'Rebellion': '{"node":[100.0,0.0]}',
        });
        final link = await home.db.select(home.db.partLinks).getSingle();
        expect((link.label, link.oneWay, link.style), ('Then', true, 'solid'));
        expect(report.partLinksAdded, 1);

        // Home moves the film since; the next import leaves it there.
        await (home.db.update(home.db.copyrightParts)..where((p) => p.name.equals('Rebellion')))
            .write(const CopyrightPartsCompanion(mapShape: Value('{"node":[5,5]}')));
        final again = await home.importFrom(work);
        expect((await shapes())['Rebellion'], '{"node":[5,5]}');
        expect((again.partLinksAdded, again.partsUpdated), (0, 0));
      });

      test("carry a place's picture with the others", () async {
        await arrange();
        final keep = await part(work, 'Season 1', kind: 'season');
        final imageId = await work.db.into(work.db.images).insert(
              ImagesCompanion.insert(
                sha256: 'cafe02',
                storedPath: 'ca/cafe02.jpg',
                mimeType: 'image/jpeg',
                byteSize: 10,
                kind: ImageKind.userProvided,
              ),
            );
        await (work.db.update(work.db.copyrightParts)..where((p) => p.id.equals(keep)))
            .write(CopyrightPartsCompanion(imageId: Value(imageId)));

        final bundle = TransferBundle.decode((await work.export()).encode());

        expect(bundle.copyrights.single.parts.single.imageId, imageId);
        expect([for (final i in bundle.images) i.sha256], contains('cafe02'));
      });

      test('a franchise without parts says nothing of them', () async {
        await arrange();

        final json = (await work.export()).toJson();

        expect((json['copyrights']! as List).single, isNot(contains('parts')));
      });

      test('arrive whole on a machine that has none, and a second import '
          'changes nothing', () async {
        await laidOut();

        final report = await home.importFrom(work);

        expect(await tree(home), {
          '- / Season 1 (season)': [
            'Credens justitiam as score',
            'Own Filing as opening',
          ],
          'Season 1 / Rebellion (movie)': ['Own Filing as insert'],
        });
        expect((report.partsCreated, report.partPlacesAdded), (2, 3));

        final again = await home.importFrom(work);
        expect(
          (again.partsCreated, again.partsUpdated, again.partPlacesAdded),
          (0, 0, 0),
        );
      });

      test('meet the ones here by name under the same parent, keeping what is '
          'here and adding what is not', () async {
        await laidOut();
        await home.importFrom(work);
        // Home's own work since: a part of its own, a role nobody gave.
        final homeSeason = (await (home.db.select(home.db.copyrightParts)
                  ..where((p) => p.name.equals('Season 1')))
                .getSingle())
            .id;
        await part(home, 'Season 2', kind: 'season', order: 1);
        await home.db.update(home.db.copyrightPartTracks).write(
              const CopyrightPartTracksCompanion(role: Value(null)),
            );
        // Work's: a part that is new, and the season's notes changed.
        final workSeason = (await (work.db.select(work.db.copyrightParts)
                  ..where((p) => p.name.equals('Season 1')))
                .getSingle())
            .id;
        await part(work, 'Walpurgis', kind: 'movie');
        await (work.db.update(work.db.copyrightParts)
              ..where((p) => p.id.equals(workSeason)))
            .write(const CopyrightPartsCompanion(notes: Value('Changed.')));

        final report = await home.importFrom(work);

        expect(await tree(home), {
          '- / Season 1 (season)': [
            'Credens justitiam as score',
            'Own Filing as opening',
          ],
          '- / Season 2 (season)': [],
          '- / Walpurgis (movie)': [],
          'Season 1 / Rebellion (movie)': ['Own Filing as insert'],
        }, reason: 'the new part after the ones here, the blank roles filled');
        expect(
          (await (home.db.select(home.db.copyrightParts)
                    ..where((p) => p.id.equals(homeSeason)))
                  .getSingle())
              .notes,
          'Twelve episodes.',
          reason: 'notes this machine has are kept',
        );
        expect(report.conflictsKept, greaterThan(0));
        expect(report.partsCreated, 1);
        expect(report.partsUpdated, 3, reason: 'three roles filled');
      });

      test('a song this machine does not have leaves its place behind, not '
          'the part', () async {
        await laidOut();
        final extra = await work.track('Not Here');
        await work.file(extra, quickKey: 'qk-elsewhere');
        final bonus = await part(work, 'Bonus');
        await place(work, bonus, 'Not Here');

        await home.importFrom(work);

        expect((await tree(home))['- / Bonus (part)'], isEmpty);
      });

      test('a preview counts them and writes none', () async {
        await laidOut();

        final report = await home.import(await work.export(), preview: true);

        expect((report.partsCreated, report.partPlacesAdded), (2, 3));
        expect(await home.db.select(home.db.copyrightParts).get(), isEmpty);
      });
    });

    group('versions', () {
      Future<int> songId(_Machine m, String title) async =>
          (await (m.db.select(m.db.tracks)..where((t) => t.title.equals(title)))
                  .getSingle())
              .id;

      /// A group on [m] of [members], each "Title" or "Title=Variant".
      Future<int> grouped(
        _Machine m,
        String name,
        List<String> members, {
        String kind = 'versions',
        String? notes,
      }) async {
        final id = await m.db.into(m.db.versionGroups).insert(
              VersionGroupsCompanion.insert(
                name: name,
                kind: Value(kind),
                notes: Value(notes),
              ),
            );
        var order = 0;
        for (final member in members) {
          final [title, ...variant] = member.split('=');
          await m.db.into(m.db.versionGroupTracks).insert(
                VersionGroupTracksCompanion.insert(
                  groupId: id,
                  trackId: await songId(m, title),
                  variant: Value(variant.isEmpty ? null : variant.single),
                  sortOrder: Value(order++),
                ),
              );
        }
        return id;
      }

      /// Every group on [m] as "Name (kind)", with its songs in order.
      Future<Map<String, List<String>>> groups(_Machine m) async => {
            for (final g in await m.db.customSelect(
              'SELECT id, name, kind FROM version_groups ORDER BY id',
            ).get())
              '${g.read<String>('name')} (${g.read<String>('kind')})': [
                for (final row in await m.db.customSelect(
                  'SELECT t.title, m.variant FROM version_group_tracks m '
                  'JOIN tracks t ON t.id = m.track_id WHERE m.group_id = ?1 '
                  'ORDER BY m.sort_order, m.id',
                  variables: [Variable(g.read<int>('id'))],
                ).get())
                  '${row.read<String>('title')}'
                      '${row.readNullable<String>('variant') == null ? '' : '=${row.read<String>('variant')}'}',
              ],
          };

      /// Both machines hold the song, its instrumental and its music box.
      Future<void> withVersions() async {
        await arrange();
        for (final (title, key) in [
          ('Own Filing (Instrumental)', 'qk-inst'),
          ('Own Filing (Music Box)', 'qk-box'),
        ]) {
          await work.file(await work.track(title), quickKey: key);
          await home.file(await home.track(title), quickKey: key);
        }
        await grouped(
          work,
          'Own Filing',
          [
            'Own Filing',
            'Own Filing (Instrumental)=Instrumental',
            'Own Filing (Music Box)=Music Box',
          ],
          notes: 'The opening.',
        );
      }

      test('travel with their songs and which version each is, and survive '
          'being written out and read back', () async {
        await withVersions();

        final bundle = TransferBundle.decode((await work.export()).encode());

        final group = bundle.versions.single;
        expect((group.name, group.kind, group.notes),
            ('Own Filing', 'versions', 'The opening.'));
        final titles = {for (final t in bundle.tracks) t.id: t.title};
        expect(
          [for (final m in group.tracks) '${titles[m.trackId]}=${m.variant}'],
          [
            'Own Filing=null',
            'Own Filing (Instrumental)=Instrumental',
            'Own Filing (Music Box)=Music Box',
          ],
        );
      });

      test('arrive whole on a machine that has none, and a second import '
          'changes nothing', () async {
        await withVersions();

        final report = await home.importFrom(work);

        expect(await groups(home), {
          'Own Filing (versions)': [
            'Own Filing',
            'Own Filing (Instrumental)=Instrumental',
            'Own Filing (Music Box)=Music Box',
          ],
        });
        expect((report.versionGroupsCreated, report.versionPlacesAdded), (1, 3));

        final again = await home.importFrom(work);
        expect(
          (
            again.versionGroupsCreated,
            again.versionGroupsUpdated,
            again.versionPlacesAdded,
          ),
          (0, 0, 0),
        );
      });

      test('join the group here that already holds their songs, keeping what '
          'this machine says each one is', () async {
        await withVersions();
        await grouped(home, 'Own Filing, as here', [
          'Own Filing',
          'Own Filing (Instrumental)=Karaoke',
        ]);

        final report = await home.importFrom(work);

        expect(await groups(home), {
          'Own Filing, as here (versions)': [
            'Own Filing',
            'Own Filing (Instrumental)=Karaoke',
            'Own Filing (Music Box)=Music Box',
          ],
        });
        expect(report.versionGroupsCreated, 0);
        expect(report.versionGroupsUpdated, 1, reason: 'its blank notes filled');
        expect(report.versionPlacesAdded, 1);
      });

      test('a song grouped with another one here stays there, and the rest '
          'make their own group', () async {
        await withVersions();
        await grouped(home, 'A box of its own', [
          'Credens justitiam',
          'Own Filing (Music Box)=Music Box',
        ]);

        await home.importFrom(work);

        expect(await groups(home), {
          'A box of its own (versions)': [
            'Credens justitiam',
            'Own Filing (Music Box)=Music Box',
          ],
          'Own Filing (versions)': [
            'Own Filing',
            'Own Filing (Instrumental)=Instrumental',
          ],
        });
      });

      test('looser groups meet the ones here by name', () async {
        await withVersions();
        await grouped(work, 'Motifs', ['Own Filing', 'Credens justitiam'],
            kind: 'thread');
        await grouped(home, 'motifs', ['Credens justitiam'], kind: 'thread');

        await home.importFrom(work);

        expect((await groups(home))['motifs (thread)'],
            ['Credens justitiam', 'Own Filing']);
      });

      test('a single shared song does not pull the rest into a group here',
          () async {
        await withVersions();
        await (work.db.delete(work.db.versionGroups)).go();
        await grouped(work, 'Two', [
          'Own Filing',
          'Own Filing (Music Box)=Music Box',
        ]);
        await grouped(home, 'Elsewhere', [
          'Credens justitiam',
          'Own Filing (Music Box)=Music Box',
        ]);

        final report = await home.importFrom(work);

        expect(await groups(home), {
          'Elsewhere (versions)': [
            'Credens justitiam',
            'Own Filing (Music Box)=Music Box',
          ],
        }, reason: 'half is not enough, and one song alone is no group');
        expect(report.versionPlacesAdded, 0);
      });

      test('a group with only one of its songs here is left behind', () async {
        await arrange();
        final extra = await work.track('Own Filing (Elsewhere)');
        await work.file(extra, quickKey: 'qk-elsewhere');
        await grouped(work, 'Own Filing', [
          'Own Filing',
          'Own Filing (Elsewhere)=Live',
        ]);

        final report = await home.importFrom(work);

        expect(await groups(home), isEmpty);
        expect(report.versionGroupsCreated, 0);
      });

      test('their looks travel too, never over one chosen here', () async {
        await withVersions();
        for (final (m, label, icon) in [
          (work, 'Music Box', 'music_box'),
          (work, 'Instrumental', 'mic_off'),
          (home, 'instrumental', 'piano'),
        ]) {
          await m.db.into(m.db.versionLooks).insert(VersionLooksCompanion.insert(
                labelKey: label.toLowerCase(),
                label: label,
                icon: Value(icon),
              ));
        }

        final report = await home.importFrom(work);

        expect(
          {for (final l in await home.db.select(home.db.versionLooks).get()) l.labelKey: l.icon},
          {'music box': 'music_box', 'instrumental': 'piano'},
        );
        expect(report.versionLooksAdded, 1);
        expect((await home.importFrom(work)).versionLooksAdded, 0);
      });

      test('a preview counts them and writes none', () async {
        await withVersions();

        final report = await home.import(await work.export(), preview: true);

        expect((report.versionGroupsCreated, report.versionPlacesAdded), (1, 3));
        expect(await home.db.select(home.db.versionGroups).get(), isEmpty);
      });
    });
  });
}

/// One computer's library, with the fixtures and read-backs a transfer test
/// needs. Two of these is the whole point.
class _Machine {
  _Machine(this.db, this.name);

  final MarmeladeDatabase db;
  final String name;
  int? _folderId;
  var _fileCounter = 0;

  static Future<_Machine> open(String name) async {
    final db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    return _Machine(db, name);
  }

  TransferOrigin get origin => TransferOrigin(
        machineId: name.toLowerCase().replaceAll(' ', '-'),
        machineName: name,
      );

  Future<TransferBundle> export() =>
      LibraryExporter(db: db).buildBundle(origin: origin);

  Future<TransferReport> import(
    TransferBundle bundle, {
    TransferImportOptions options = const TransferImportOptions(),
    bool preview = false,
  }) =>
      LibraryImporter(db: db).import(bundle, options: options, preview: preview);

  Future<TransferReport> importFrom(
    _Machine other, {
    TransferImportOptions options = const TransferImportOptions(),
  }) async =>
      import(await other.export(), options: options);

  // ------------------------------------------------------ the shared folder

  LibrarySync get _sync => LibrarySync(
        exporter: LibraryExporter(db: db),
        importer: LibraryImporter(db: db),
        settings: SettingsRepository(db),
      );

  /// Resolves this machine's identity, forcing the name so a test can read
  /// it back rather than depending on the hostname of whatever runs it.
  Future<TransferOrigin> identity() async {
    final settings = SettingsRepository(db);
    if ((await settings.get(SettingKeys.machineName, '')).isEmpty) {
      await settings.set(SettingKeys.machineName, name);
    }
    return _sync.identity();
  }

  Future<SyncOutcome> sync(
    Directory folder, {
    TransferExportOptions export = const TransferExportOptions(),
  }) async =>
      _sync.syncNow(
        folder: folder,
        origin: await identity(),
        export: export,
      );

  Future<List<SyncPeer>> peers(Directory folder) async =>
      _sync.peers(folder, origin: await identity());

  // ----------------------------------------------------------------- writing

  Future<int> artist(
    String name, {
    bool neverSplit = false,
    bool isVerified = false,
    String? disambiguation,
  }) =>
      db.into(db.artists).insert(ArtistsCompanion.insert(
            name: name,
            nameKey: name.toLowerCase(),
            neverSplit: Value(neverSplit),
            isVerified: Value(isVerified),
            disambiguation: Value(disambiguation),
          ));

  Future<int> album(String title, {int? year, int? artistId}) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            releaseYear: Value(year),
            albumArtistId: Value(artistId),
          ));

  Future<int> track(
    String title, {
    int? albumId,
    int? rating,
    bool isFavorite = false,
    int playCount = 0,
    int? trackNo,
  }) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumId: Value(albumId),
            rating: Value(rating),
            isFavorite: Value(isFavorite),
            playCount: Value(playCount),
            trackNo: Value(trackNo),
          ));

  /// A file for a track, with the payload fingerprint that makes it findable
  /// on another machine.
  Future<int> file(
    int trackId, {
    String? name,
    String? quickKey = 'qk-1',
    int sizeBytes = 5000000,
    int? durationMs = 210000,
    String? relativePath,
  }) async {
    final folderId = _folderId ??= await db.into(db.libraryFolders).insert(
          LibraryFoldersCompanion.insert(path: r'C:\Music'),
        );
    final fileName = name ?? 'song${_fileCounter++}.flac';
    return db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
          folderId: folderId,
          relativePath: relativePath ?? 'Artist/Album/$fileName',
          fileName: fileName,
          extension: 'flac',
          sizeBytes: sizeBytes,
          modifiedAt: DateTime.utc(2026),
          quickKey: Value(quickKey),
          durationMs: Value(durationMs),
          trackId: Value(trackId),
          status: const Value(FileStatus.present),
        ));
  }

  Future<void> credit(
    int trackId,
    int artistId, {
    String? creditedAs,
    CreditRole role = CreditRole.mainArtist,
    DataSource source = DataSource.user,
  }) =>
      db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
            trackId: trackId,
            artistId: artistId,
            role: Value(role),
            creditedAs: Value(creditedAs),
            source: Value(source),
          ));

  Future<int> tagCategory(String name, String slug) =>
      db.into(db.tagCategories).insert(
            TagCategoriesCompanion.insert(name: name, slug: slug),
          );

  Future<int?> categoryOf(String slug) async {
    final row = await db
        .customSelect(
          'SELECT id FROM tag_categories WHERE slug = ?1',
          variables: [Variable(slug)],
        )
        .getSingleOrNull();
    return row?.read<int>('id');
  }

  Future<int> tag(String name, {int? categoryId}) =>
      db.into(db.tags).insert(TagsCompanion.insert(
            name: name,
            nameKey: name.toLowerCase(),
            categoryId: Value(categoryId),
          ));

  Future<void> tagTrack(int trackId, int tagId) => db.into(db.trackTags).insert(
        TrackTagsCompanion.insert(trackId: trackId, tagId: tagId),
      );

  Future<void> rate(int trackId, int? rating, {bool favorite = false}) =>
      (db.update(db.tracks)..where((t) => t.id.equals(trackId))).write(
        TracksCompanion(rating: Value(rating), isFavorite: Value(favorite)),
      );

  Future<void> setPlayCount(int trackId, int count) =>
      (db.update(db.tracks)..where((t) => t.id.equals(trackId)))
          .write(TracksCompanion(playCount: Value(count)));

  Future<void> setAlbumFavourite(int albumId) =>
      (db.update(db.albums)..where((t) => t.id.equals(albumId)))
          .write(const AlbumsCompanion(isFavorite: Value(true)));

  Future<int> playlist(
    String name, {
    PlaylistKind kind = PlaylistKind.manual,
    String? query,
    int? parentId,
    List<int> tracks = const [],
  }) async {
    final id = await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          name: name,
          nameKey: name.toLowerCase(),
          kind: Value(kind),
          query: Value(query),
          parentId: Value(parentId),
        ));
    for (final (index, trackId) in tracks.indexed) {
      await db.into(db.playlistItems).insert(PlaylistItemsCompanion.insert(
            playlistId: id,
            trackId: Value(trackId),
            position: index,
          ));
    }
    return id;
  }

  Future<void> splitRule(String raw, List<int> artistIds) =>
      db.into(db.creditSplitRules).insert(CreditSplitRulesCompanion.insert(
            rawCredit: raw,
            rawCreditKey: raw.toLowerCase(),
            resolution: '['
                '${artistIds.map((id) => '{"artistId": $id, "role": "mainArtist"}').join(',')}'
                ']',
            isUserConfirmed: const Value(true),
          ));

  Future<void> separator(String token) =>
      db.into(db.separatorTokens).insert(SeparatorTokensCompanion.insert(
            token: token,
            requiresSpaces: const Value(true),
          ));

  Future<int> image(StoredImage stored) =>
      db.into(db.images).insert(ImagesCompanion.insert(
            sha256: stored.sha256,
            kind: ImageKind.userProvided,
            mimeType: stored.mimeType,
            byteSize: stored.byteSize,
            storedPath: stored.storedPath,
            width: Value(stored.width),
            height: Value(stored.height),
          ));

  Future<void> setAlbumImage(int albumId, int imageId) =>
      (db.update(db.albums)..where((t) => t.id.equals(albumId)))
          .write(AlbumsCompanion(imageId: Value(imageId)));

  // ----------------------------------------------------------------- reading

  Future<QueryRow> trackRow(String title) => db
      .customSelect(
        'SELECT * FROM tracks WHERE title = ?1',
        variables: [Variable(title)],
      )
      .getSingle();

  Future<int> trackIdOf(String title) async =>
      (await trackRow(title)).read<int>('id');

  Future<int> trackCount() async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM tracks').getSingle())
          .read<int>('n');

  Future<Set<String>> tagsOf(String title) async {
    final rows = await db
        .customSelect(
          'SELECT g.name AS name FROM track_tags tt '
          'JOIN tags g ON g.id = tt.tag_id '
          'JOIN tracks t ON t.id = tt.track_id WHERE t.title = ?1',
          variables: [Variable(title)],
        )
        .get();
    return {for (final row in rows) row.read<String>('name')};
  }

  /// Credits as `name|role|creditedAs`, which is everything a credit means.
  Future<Set<String>> creditsOf(String title) async {
    final rows = await db
        .customSelect(
          'SELECT a.name AS name, tc.role AS role, '
          'COALESCE(tc.credited_as, \'\') AS credited_as FROM track_credits tc '
          'JOIN artists a ON a.id = tc.artist_id '
          'JOIN tracks t ON t.id = tc.track_id WHERE t.title = ?1',
          variables: [Variable(title)],
        )
        .get();
    return {
      for (final row in rows)
        '${row.read<String>('name')}|${row.read<String>('role')}|'
            '${row.read<String>('credited_as')}',
    };
  }

  Future<QueryRow?> artistRow(String name) => db
      .customSelect(
        'SELECT * FROM artists WHERE name = ?1 LIMIT 1',
        variables: [Variable(name)],
      )
      .getSingleOrNull();

  Future<int> artistCount(String name) async => (await db
          .customSelect(
            'SELECT COUNT(*) AS n FROM artists WHERE name = ?1',
            variables: [Variable(name)],
          )
          .getSingle())
      .read<int>('n');

  Future<QueryRow?> albumRow(String title) => db
      .customSelect(
        'SELECT * FROM albums WHERE title = ?1 LIMIT 1',
        variables: [Variable(title)],
      )
      .getSingleOrNull();

  Future<int> albumCount(String title) async => (await db
          .customSelect(
            'SELECT COUNT(*) AS n FROM albums WHERE title = ?1',
            variables: [Variable(title)],
          )
          .getSingle())
      .read<int>('n');

  Future<int> categoryCount(String slug) async => (await db
          .customSelect(
            'SELECT COUNT(*) AS n FROM tag_categories WHERE slug = ?1',
            variables: [Variable(slug)],
          )
          .getSingle())
      .read<int>('n');

  Future<String?> categoryNameOfTag(String tagName) async {
    final row = await db
        .customSelect(
          'SELECT c.name AS name FROM tags g '
          'JOIN tag_categories c ON c.id = g.category_id WHERE g.name = ?1',
          variables: [Variable(tagName)],
        )
        .getSingleOrNull();
    return row?.read<String>('name');
  }

  Future<List<String>> playlistTitles(String playlist) async {
    final rows = await db
        .customSelect(
          'SELECT t.title AS title FROM playlist_items i '
          'JOIN tracks t ON t.id = i.track_id '
          'JOIN playlists p ON p.id = i.playlist_id '
          'WHERE p.name = ?1 AND i.is_exclusion = 0 ORDER BY i.position, i.id',
          variables: [Variable(playlist)],
        )
        .get();
    return [for (final row in rows) row.read<String>('title')];
  }

  Future<String?> playlistQuery(String name) async {
    final row = await db
        .customSelect(
          'SELECT query FROM playlists WHERE name = ?1',
          variables: [Variable(name)],
        )
        .getSingleOrNull();
    return row?.readNullable<String>('query');
  }

  Future<String?> playlistParentName(String name) async {
    final row = await db
        .customSelect(
          'SELECT parent.name AS name FROM playlists child '
          'JOIN playlists parent ON parent.id = child.parent_id '
          'WHERE child.name = ?1',
          variables: [Variable(name)],
        )
        .getSingleOrNull();
    return row?.read<String>('name');
  }

  /// The artists a stored split rule resolves to, in order -- which is what
  /// proves the local ids inside its JSON were translated.
  Future<List<String>> splitRuleArtists(String raw) async {
    final row = await db
        .customSelect(
          'SELECT resolution FROM credit_split_rules WHERE raw_credit = ?1',
          variables: [Variable(raw)],
        )
        .getSingleOrNull();
    if (row == null) return const [];
    final ids = RegExp(r'"artistId":\s*(\d+)')
        .allMatches(row.read<String>('resolution'))
        .map((m) => int.parse(m.group(1)!))
        .toList();
    final names = <String>[];
    for (final id in ids) {
      final artist = await db
          .customSelect(
            'SELECT name FROM artists WHERE id = ?1',
            variables: [Variable(id)],
          )
          .getSingleOrNull();
      if (artist != null) names.add(artist.read<String>('name'));
    }
    return names;
  }

  /// The digest of the picture an album points at, which is the only
  /// machine-independent thing about an image row.
  Future<String?> albumImageDigest(String title) async {
    final row = await db
        .customSelect(
          'SELECT i.sha256 AS sha256 FROM albums a '
          'JOIN images i ON i.id = a.image_id WHERE a.title = ?1',
          variables: [Variable(title)],
        )
        .getSingleOrNull();
    return row?.read<String>('sha256');
  }

  Future<int> imageCount() async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM images').getSingle())
          .read<int>('n');

  Future<bool> hasSeparator(String token) async {
    final row = await db
        .customSelect(
          'SELECT 1 FROM separator_tokens WHERE token = ?1',
          variables: [Variable(token)],
        )
        .getSingleOrNull();
    return row != null;
  }
}
