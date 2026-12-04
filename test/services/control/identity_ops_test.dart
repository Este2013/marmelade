import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// Renames, kinds, credits and filing: done by an app, undone exactly.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService service;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(ArtStore(Directory.systemTemp)),
      playbackEngineProvider.overrideWithValue(SilentEngine()),
    ]);
    service = ChangeService(
      container: container,
      registry: OperationRegistry.standard(),
      policy: (_) => TierPolicy.apply,
    );
  });

  tearDown(() async {
    await service.dispose();
    container.dispose();
    await db.close();
  });

  EditRepository edits() => container.read(editRepositoryProvider);

  Future<ChangeDto> apply(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  Future<int> artist(String name, {ArtistKind kind = ArtistKind.person}) => db.into(db.artists).insert(
      ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase(), kind: Value(kind)));

  Future<int> track(String title, {int? albumId}) => db.into(db.tracks).insert(
      TracksCompanion.insert(title: title, nameKey: title.toLowerCase(), albumId: Value(albumId)));

  Future<int> album(String title) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(title: title, nameKey: title.toLowerCase()));

  Future<Set<(String, AliasKind, String?)>> aliases(int artistId) async => {
        for (final a in (await edits().watchArtist(artistId).first)!.aliases) (a.alias, a.kind, a.locale),
      };

  group('renames', () {
    test('undoing a rename puts every other name back exactly', () async {
      final id = await artist('Camellia');
      await edits().addArtistAlias(id, 'かめりあ', kind: AliasKind.nativeScript, locale: 'ja');
      await edits().addArtistAlias(id, 'Kamellia');
      final before = await aliases(id);

      // The new name is one of the other names: the repository drops that
      // alias and keeps "Camellia" as a former name.
      final change = await apply([{'op': 'artist.update', 'artist': 'artist:$id', 'name': 'Kamellia'}]);
      expect((await edits().watchArtist(id).first)!.name, 'Kamellia');
      expect((await aliases(id)).map((a) => a.$1), containsAll(['Camellia', 'かめりあ']));
      expect(change.ops.single.description, 'Artist "Camellia": rename it "Kamellia"');

      await service.undo(change.id);
      expect((await edits().watchArtist(id).first)!.name, 'Camellia');
      expect(await aliases(id), before, reason: 'no former name left behind, the dropped alias back');
    });

    test('a name added since stops the undo, which then changes nothing', () async {
      final id = await artist('Camellia');
      final change = await apply([{'op': 'artist.update', 'artist': 'artist:$id', 'name': 'Kamellia'}]);
      await edits().addArtistAlias(id, 'Something new');

      await expectLater(service.undo(change.id), throwsA(isA<DriftError>()));
      expect((await edits().watchArtist(id).first)!.name, 'Kamellia', reason: 'all or nothing');
    });

    test('one field changes, the others stay; null clears', () async {
      final id = await artist('Camellia');
      await edits().saveArtist(id, name: 'Camellia', sortName: 'Camellia', description: 'Notes', disambiguation: 'old');
      final change = await apply([
        {'op': 'artist.update', 'artist': 'artist:$id', 'disambiguation': null, 'kind': 'group'},
      ]);
      var a = (await edits().watchArtist(id).first)!;
      expect((a.disambiguation, a.kind, a.sortName, a.description), (null, ArtistKind.group, 'Camellia', 'Notes'));
      expect(change.ops.single.description, 'Artist "Camellia": clear its disambiguation; set its kind to "group"');
      await service.undo(change.id);
      a = (await edits().watchArtist(id).first)!;
      expect((a.disambiguation, a.kind), ('old', ArtistKind.person));
    });

    test('albums and tracks too', () async {
      final record = await album('Record');
      final song = await track('Song', albumId: record);
      final change = await apply([
        {'op': 'album.update', 'album': 'album:$record', 'title': 'The Record', 'year': 2019},
        {'op': 'track.update', 'track': 'track:$song', 'title': 'The Song', 'trackNo': 3},
      ]);
      expect((await edits().watchAlbum(record).first)!.releaseYear, 2019);
      expect((await edits().watchTrack(song).first)!.trackNo, 3);
      await service.undo(change.id);
      final a = (await edits().watchAlbum(record).first)!;
      expect((a.title, a.releaseYear), ('Record', null));
      expect(a.aliases, isEmpty, reason: 'no former title left behind');
      final t = (await edits().watchTrack(song).first)!;
      expect((t.title, t.trackNo), ('Song', null));
    });

    test('a rename warns when the library syncs with other computers', () async {
      final id = await artist('Camellia');
      await SettingsRepository(db).set(SettingKeys.syncFolder, r'D:\sync');
      final preview = await service.submit(
        ChangeRequest(ops: [{'op': 'artist.update', 'artist': 'artist:$id', 'name': 'Kamellia'}], preview: true),
        client: 'Claude',
      );
      expect(preview.ops.single.description, contains('other computers that sync this library'));
    });
  });

  group('credits', () {
    test('credits replaced, a new artist made, and both undone', () async {
      final camellia = await artist('Camellia');
      final song = await track('Song');
      await edits().setTrackCredits(song, [(artistId: camellia, role: CreditRole.mainArtist, creditedAs: 'かめりあ')]);

      final change = await apply([
        {
          'op': 'track.setCredits',
          'track': 'track:$song',
          'credits': [
            {'artist': 'artist:$camellia', 'creditedAs': 'かめりあ'},
            {'newArtist': 'Nanahira', 'role': 'featured'},
          ],
        },
      ]);
      final credits = (await edits().watchTrack(song).first)!.credits;
      expect(credits.map((c) => (c.name, c.role)), [('Camellia', CreditRole.mainArtist), ('Nanahira', CreditRole.featured)]);
      final nanahira = credits.last.artistId;

      await service.undo(change.id);
      final back = (await edits().watchTrack(song).first)!.credits.single;
      expect((back.artistId, back.creditedAs), (camellia, 'かめりあ'), reason: 'the file spelling too');
      expect(await edits().watchArtist(nanahira).first, isNull, reason: 'the artist it made is gone');
    });

    test('"newArtist" refuses a name that already has an artist', () async {
      await artist('Nanahira');
      final song = await track('Song');
      await expectLater(
        apply([
          {'op': 'track.setCredits', 'track': 'track:$song', 'credits': [{'newArtist': 'nanahira'}]},
        ]),
        throwsA(isA<ChangeProblems>().having((e) => e.problems.single.message, 'message', contains('already an artist called'))),
      );
    });

    test('who a song is about is set, leaves the credits alone, and undoes',
        () async {
      final singer = await artist('Singer');
      final lune = await artist('Lune', kind: ArtistKind.character);
      final sciel = await artist('Sciel', kind: ArtistKind.character);
      final song = await track('Song');
      await edits().setTrackCredits(song, [(artistId: singer, role: CreditRole.mainArtist, creditedAs: null)]);
      await edits().setTrackSubjects(song, [sciel]);

      final change = await apply([
        {'op': 'track.setSubjects', 'track': 'track:$song', 'subjects': ['artist:$lune', 'artist:$sciel']},
      ]);
      final after = (await edits().watchTrack(song).first)!;
      expect(after.subjects.map((a) => a.id), [lune, sciel]);
      expect(after.credits.map((c) => c.artistId), [singer]);

      await service.undo(change.id);
      expect((await edits().watchTrack(song).first)!.subjects.map((a) => a.id), [sciel]);
    });

    test('moving a track to another album, and back', () async {
      final a = await album('A');
      final b = await album('B');
      final song = await track('Song', albumId: a);
      final change = await apply([{'op': 'track.setAlbum', 'track': 'track:$song', 'album': 'album:$b'}]);
      expect((await edits().watchTrack(song).first)!.albumId, b);
      await service.undo(change.id);
      expect((await edits().watchTrack(song).first)!.albumId, a);
    });
  });

  group('artists, groups, characters', () {
    test('an artist made by an app is taken back, unless it is used since', () async {
      final change = await apply([{'op': 'artist.create', 'name': 'Someone', 'kind': 'person'}]);
      final made = change.ops.single.created!;
      await service.undo(change.id);
      expect(await edits().watchArtist(made.id).first, isNull);

      final again = await apply([{'op': 'artist.create', 'name': 'Someone'}]);
      final song = await track('Song');
      await edits().setTrackCredits(song, [(artistId: again.ops.single.created!.id, role: CreditRole.mainArtist, creditedAs: null)]);
      await expectLater(service.undo(again.id), throwsA(isA<DriftError>()));
    });

    test('a second artist of the same name needs a disambiguation', () async {
      await artist('Kotoha');
      await expectLater(apply([{'op': 'artist.create', 'name': 'Kotoha'}]), throwsA(isA<ChangeProblems>()));
      final change = await apply([{'op': 'artist.create', 'name': 'Kotoha', 'disambiguation': 'illustrator'}]);
      expect((await edits().watchArtist(change.ops.single.created!.id).first)!.disambiguation, 'illustrator');
    });

    test('adding a member makes an unknown artist a group; undo makes it unknown again', () async {
      final band = await artist('Band', kind: ArtistKind.unknown);
      final singer = await artist('Singer');
      final change = await apply([{'op': 'artist.addMember', 'group': 'artist:$band', 'member': 'artist:$singer', 'role': 'vocals'}]);
      var group = (await edits().watchArtist(band).first)!;
      expect((group.kind, group.members.single.role), (ArtistKind.group, 'vocals'));
      await service.undo(change.id);
      group = (await edits().watchArtist(band).first)!;
      expect(group.kind, ArtistKind.unknown);
      expect(group.members, isEmpty);
    });

    test('characters: franchise and voices, and back', () async {
      final madoka = await artist('Madoka', kind: ArtistKind.character);
      final aoi = await artist('Aoi Yuki');
      final franchise = (await container.read(copyrightRepositoryProvider).create('Madoka Magica'))!;
      final change = await apply([
        {'op': 'character.setCopyright', 'character': 'artist:$madoka', 'copyright': 'copyright:$franchise'},
        {'op': 'character.addVoice', 'character': 'artist:$madoka', 'actor': 'artist:$aoi'},
      ]);
      var c = (await edits().watchArtist(madoka).first)!;
      expect((c.copyrightId, c.voices.single.id), (franchise, aoi));
      await service.undo(change.id);
      c = (await edits().watchArtist(madoka).first)!;
      expect(c.copyrightId, isNull);
      expect(c.voices, isEmpty);

      await expectLater(
        apply([{'op': 'character.setCopyright', 'character': 'artist:$aoi', 'copyright': 'copyright:$franchise'}]),
        throwsA(isA<ChangeProblems>().having((e) => e.problems.single.message, 'message', contains('is not a character'))),
      );
    });

    test('filing an album and a song under a franchise, and back', () async {
      final record = await album('OST');
      final song = await track('Theme', albumId: record);
      final franchise = (await container.read(copyrightRepositoryProvider).create('Madoka Magica'))!;
      final change = await apply([
        {'op': 'album.setCopyright', 'album': 'album:$record', 'copyright': 'copyright:$franchise'},
        {'op': 'track.setCopyright', 'track': 'track:$song', 'copyright': 'copyright:$franchise'},
      ]);
      expect((await edits().watchAlbum(record).first)!.copyrightId, franchise);
      expect((await edits().watchTrack(song).first)!.copyrightId, franchise);
      await service.undo(change.id);
      expect((await edits().watchAlbum(record).first)!.copyrightId, isNull);
      expect((await edits().watchTrack(song).first)!.copyrightId, isNull);
    });
  });
}
