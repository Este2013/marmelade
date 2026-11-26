import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// Playlists, tags and favourites, done by an app and undone by the person.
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

  Future<int> track(String title, {int? albumId, int? trackNo}) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            title: title,
            nameKey: title.toLowerCase(),
            albumId: Value(albumId),
            trackNo: Value(trackNo),
          ));

  Future<int> album(String title) =>
      db.into(db.albums).insert(AlbumsCompanion.insert(title: title, nameKey: title.toLowerCase()));

  Future<int> playlist(String name, {String kind = 'manual'}) =>
      db.customInsert(
        'INSERT INTO playlists (name, name_key, kind, created_at, updated_at) '
        "VALUES (?1, ?2, ?3, strftime('%s','now'), strftime('%s','now'))",
        variables: [Variable(name), Variable(name.toLowerCase()), Variable(kind)],
        updates: {db.playlists},
      );

  Future<List<int>> tracksIn(int playlistId) async => [
        for (final e in await container.read(playlistRepositoryProvider).watchEntries(playlistId).first)
          if (e.trackId != null) e.trackId!,
      ];

  Future<ChangeDto> apply(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  TagRepository tags() => container.read(tagRepositoryProvider);

  group('playlists', () {
    test('made and filled in one change, through "\$0", and undone as one', () async {
      final a = await track('A');
      final b = await track('B');
      final change = await apply([
        {'op': 'playlist.create', 'name': 'Night drive', 'description': 'Late and loud'},
        {'op': 'playlist.addItems', 'playlist': r'$0', 'items': ['track:$a', 'track:$b']},
      ]);
      final made = change.ops.first.created!;
      expect(made.kind, RefKind.playlist);
      expect(await tracksIn(made.id), [a, b]);
      expect(change.ops.last.description, 'Added 2 tracks to "Night drive"');

      await service.undo(change.id);
      expect(await container.read(playlistRepositoryProvider).watchPlaylist(made.id).first, isNull);
    });

    test('undoing a playlist made by an app stops if the person added to it since', () async {
      final a = await track('A');
      final change = await apply([{'op': 'playlist.create', 'name': 'Mine now'}]);
      final made = change.ops.single.created!;
      await container.read(playlistRepositoryProvider).addTracks(made.id, [a]);
      await expectLater(service.undo(change.id), throwsA(isA<DriftError>()));
      expect(await tracksIn(made.id), [a]);
    });

    test('adding an album adds its tracks in order; undo takes back only those', () async {
      final record = await album('Record');
      final two = await track('Two', albumId: record, trackNo: 2);
      final one = await track('One', albumId: record, trackNo: 1);
      final loose = await track('Loose');
      final mix = await playlist('Mix');
      await container.read(playlistRepositoryProvider).addTracks(mix, [loose]);

      final change = await apply([
        {'op': 'playlist.addItems', 'playlist': 'playlist:$mix', 'items': ['album:$record', 'track:$loose']},
      ]);
      expect(await tracksIn(mix), [loose, one, two, loose], reason: 'repeats are allowed');

      await service.undo(change.id);
      expect(await tracksIn(mix), [loose], reason: 'what was there before stays');
    });

    test('removed tracks go back exactly where they were', () async {
      final ids = [for (final t in ['A', 'B', 'C', 'D']) await track(t)];
      final mix = await playlist('Mix');
      await container.read(playlistRepositoryProvider).addTracks(mix, [ids[0], ids[1], ids[2], ids[1], ids[3]]);

      final change = await apply([
        {'op': 'playlist.removeTracks', 'playlist': 'playlist:$mix', 'tracks': ['track:${ids[1]}']},
      ]);
      expect(await tracksIn(mix), [ids[0], ids[2], ids[3]], reason: 'every appearance');
      expect(change.ops.single.description, 'Removed 2 tracks from "Mix"');

      await service.undo(change.id);
      expect(await tracksIn(mix), [ids[0], ids[1], ids[2], ids[1], ids[3]]);
    });

    test('moving a track, and moving it back', () async {
      final ids = [for (final t in ['A', 'B', 'C']) await track(t)];
      final mix = await playlist('Mix');
      await container.read(playlistRepositoryProvider).addTracks(mix, ids);

      final change = await apply([
        {'op': 'playlist.moveTrack', 'playlist': 'playlist:$mix', 'track': 'track:${ids[0]}', 'to': 2},
      ]);
      expect(await tracksIn(mix), [ids[1], ids[2], ids[0]]);
      expect(change.ops.single.description, 'Moved "A" from place 1 to place 3 in "Mix"');
      await service.undo(change.id);
      expect(await tracksIn(mix), ids);
    });

    test('a smart playlist takes no tracks from an app', () async {
      final a = await track('A');
      final smart = await playlist('Loud', kind: 'smart');
      await expectLater(
        apply([{'op': 'playlist.addItems', 'playlist': 'playlist:$smart', 'items': ['track:$a']}]),
        throwsA(isA<ChangeProblems>().having((e) => e.problems.single.message, 'message', contains('smart playlist'))),
      );
    });

    test('a description is set, cleared and put back', () async {
      final mix = await playlist('Mix');
      final change = await apply([
        {'op': 'playlist.setDescription', 'playlist': 'playlist:$mix', 'description': 'For the train'},
      ]);
      expect((await container.read(playlistRepositoryProvider).watchPlaylist(mix).first)!.description, 'For the train');
      await service.undo(change.id);
      expect((await container.read(playlistRepositoryProvider).watchPlaylist(mix).first)!.description, isNull);
    });
  });

  group('tags', () {
    test('tagging by a new name makes the tag; undo untags and removes it', () async {
      final a = await track('A');
      final record = await album('Record');
      final change = await apply([
        {'op': 'tag.attach', 'name': 'Workout', 'targets': ['track:$a', 'album:$record']},
      ]);
      final tag = change.ops.single.created!;
      expect(change.ops.single.description, 'Tagged 2 things "Workout" (a new tag)');
      expect(await tags().hasOwn(TagTarget.track, a, tag.id), isTrue);
      expect(await tags().hasOwn(TagTarget.album, record, tag.id), isTrue);

      await service.undo(change.id);
      expect(await tags().findTagId('Workout'), isNull);
    });

    test('something already tagged is left alone, by the change and by its undo', () async {
      final a = await track('A');
      final b = await track('B');
      final chill = await tags().upsertTag('Chill');
      await tags().attach(TagTarget.track, a, chill);

      final change = await apply([
        {'op': 'tag.attach', 'tag': 'tag:$chill', 'targets': ['track:$a', 'track:$b']},
      ]);
      expect(change.ops.single.description, 'Tag 1 thing "Chill"'.replaceFirst('Tag ', 'Tagged '));
      await service.undo(change.id);
      expect(await tags().hasOwn(TagTarget.track, a, chill), isTrue, reason: 'it had it before');
      expect(await tags().hasOwn(TagTarget.track, b, chill), isFalse);
      expect(await tags().findTagId('Chill'), chill, reason: 'an existing tag is never deleted');
    });

    test('tag.create finds an existing tag, and \$0 carries it on', () async {
      final a = await track('A');
      final chill = await tags().upsertTag('Chill');
      final change = await apply([
        {'op': 'tag.create', 'name': 'chill'},
        {'op': 'tag.attach', 'tag': r'$0', 'targets': ['track:$a']},
      ]);
      expect(change.ops.first.noop, isTrue);
      expect(change.ops.first.created, Ref.tag(chill));
      expect(await tags().hasOwn(TagTarget.track, a, chill), isTrue);
    });

    test('untagging, and putting it back', () async {
      final a = await track('A');
      final chill = await tags().upsertTag('Chill');
      await tags().attach(TagTarget.track, a, chill);
      final change = await apply([
        {'op': 'tag.detach', 'tag': 'tag:$chill', 'targets': ['track:$a']},
      ]);
      expect(await tags().hasOwn(TagTarget.track, a, chill), isFalse);
      await service.undo(change.id);
      expect(await tags().hasOwn(TagTarget.track, a, chill), isTrue);
    });

    test('a rename onto another tag\'s name is refused', () async {
      final chill = await tags().upsertTag('Chill');
      await tags().upsertTag('Calm');
      await expectLater(
        apply([{'op': 'tag.rename', 'tag': 'tag:$chill', 'name': 'calm'}]),
        throwsA(isA<ChangeProblems>()),
      );
      final change = await apply([{'op': 'tag.rename', 'tag': 'tag:$chill', 'name': 'Chillout'}]);
      expect((await tags().watchTags(ids: [chill]).first).single.name, 'Chillout');
      await service.undo(change.id);
      expect((await tags().watchTags(ids: [chill]).first).single.name, 'Chill');
    });
  });

  group('favourites', () {
    test('set, and undone; a later change of heart stops the undo', () async {
      final a = await track('A');
      final library = container.read(libraryRepositoryProvider);
      final change = await apply([{'op': 'favourite.set', 'target': 'track:$a', 'on': true}]);
      expect(await library.isFavourite(FavouriteKind.track, a), isTrue);
      await service.undo(change.id);
      expect(await library.isFavourite(FavouriteKind.track, a), isFalse);

      final again = await apply([{'op': 'favourite.set', 'target': 'track:$a', 'on': true}]);
      await library.setFavourite(FavouriteKind.track, a, false);
      await expectLater(service.undo(again.id), throwsA(isA<DriftError>()));
    });

    test('setting is idempotent, unlike the old toggle', () async {
      final a = await track('A');
      final library = container.read(libraryRepositoryProvider);
      await library.setFavourite(FavouriteKind.track, a, true);
      await library.setFavourite(FavouriteKind.track, a, true);
      expect(await library.isFavourite(FavouriteKind.track, a), isTrue);
      expect(await library.isFavourite(FavouriteKind.album, 999), isNull);
    });
  });
}
