import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// Deleting playlists, tags and franchises, and creating franchises: always
/// reviewed, and undone exactly.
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
    // Every tier set to Apply: deletes must still wait.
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

  Future<ChangeDto> submit(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  Future<ChangeDto> applyApproved(List<Map<String, Object?>> ops) async {
    final pending = await submit(ops);
    expect(pending.status, ChangeStatus.pending, reason: 'deletes always wait for the person');
    return service.approve(pending.id);
  }

  SnapshotRepository snapshots() => container.read(snapshotRepositoryProvider);

  Future<int> track(String title) =>
      db.into(db.tracks).insert(TracksCompanion.insert(title: title, nameKey: title.toLowerCase()));

  test('a playlist delete waits even on Apply, then comes back exactly on undo', () async {
    final a = await track('A');
    final mix = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'Mix', nameKey: 'mix'));
    final other = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'Other', nameKey: 'other'));
    await container.read(playlistRepositoryProvider).addTracks(mix, [a, a]);
    await container.read(playlistRepositoryProvider).addChildPlaylist(other, mix);
    final before = await snapshots().capture(SnapshotKind.playlists, [mix]);

    final pending = await submit([{'op': 'playlist.delete', 'playlist': 'playlist:$mix'}]);
    expect(pending.status, ChangeStatus.pending);
    expect(pending.ops.single.description, 'Delete the playlist "Mix" (2 tracks)');
    expect(await container.read(playlistRepositoryProvider).watchPlaylist(mix).first, isNotNull,
        reason: 'nothing happens before approval');

    final done = await service.approve(pending.id);
    expect(await container.read(playlistRepositoryProvider).watchPlaylist(mix).first, isNull);

    await service.undo(done.id);
    final after = await snapshots().capture(SnapshotKind.playlists, [mix]);
    expect(after.fingerprint, before.fingerprint, reason: 'same id, same rows, same inclusion in Other');
  });

  test('a tag delete comes back on everything it was on', () async {
    final a = await track('A');
    final tags = container.read(tagRepositoryProvider);
    final chill = await tags.upsertTag('Chill');
    await tags.attach(TagTarget.track, a, chill);
    final done = await applyApproved([{'op': 'tag.delete', 'tag': 'tag:$chill'}]);
    expect(done.ops.single.description, 'Deleted the tag "Chill" (on 1 thing)');
    expect(await tags.findTagId('Chill'), isNull);

    await service.undo(done.id);
    expect(await tags.findTagId('Chill'), chill);
    expect(await tags.hasOwn(TagTarget.track, a, chill), isTrue);
  });

  test('a franchise delete unfiles; undo files everything back, is_verified untouched', () async {
    final franchise = (await container.read(copyrightRepositoryProvider).create('Madoka'))!;
    final album = await db.into(db.albums).insert(
        AlbumsCompanion.insert(title: 'OST', nameKey: 'ost', copyrightId: Value(franchise)));
    final done = await applyApproved([{'op': 'copyright.delete', 'copyright': 'copyright:$franchise'}]);
    expect(done.ops.single.description, contains('1 thing filed under it stay, unfiled'));
    expect((await (db.select(db.albums)..where((a) => a.id.equals(album))).getSingle()).copyrightId, isNull);

    await service.undo(done.id);
    final back = await (db.select(db.albums)..where((a) => a.id.equals(album))).getSingle();
    expect((back.copyrightId, back.isVerified), (franchise, false));
  });

  test('refiling something elsewhere since stops the undo of a franchise delete', () async {
    final franchise = (await container.read(copyrightRepositoryProvider).create('Madoka'))!;
    final another = (await container.read(copyrightRepositoryProvider).create('Puella'))!;
    final album = await db.into(db.albums).insert(
        AlbumsCompanion.insert(title: 'OST', nameKey: 'ost', copyrightId: Value(franchise)));
    final done = await applyApproved([{'op': 'copyright.delete', 'copyright': 'copyright:$franchise'}]);
    await container.read(copyrightRepositoryProvider).setAlbumCopyright(album, another);

    await expectLater(service.undo(done.id), throwsA(isA<DriftError>()));
    expect((await (db.select(db.albums)..where((a) => a.id.equals(album))).getSingle()).copyrightId, another);
  });

  test('prompt 2 as one change: make a franchise, file albums, delete a playlist and a tag', () async {
    final a = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Clair Obscur OST', nameKey: 'clair obscur ost'));
    final b = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Clair Obscur Extras', nameKey: 'clair obscur extras'));
    final playlist = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'Clair Obscur', nameKey: 'clair obscur'));
    final tag = await container.read(tagRepositoryProvider).upsertTag('Clair Obscur');

    final pending = await submit([
      {'op': 'copyright.create', 'name': 'Clair Obscur: Expedition 33'},
      {'op': 'album.setCopyright', 'album': 'album:$a', 'copyright': r'$0'},
      {'op': 'album.setCopyright', 'album': 'album:$b', 'copyright': r'$0'},
      {'op': 'playlist.delete', 'playlist': 'playlist:$playlist'},
      {'op': 'tag.delete', 'tag': 'tag:$tag'},
    ]);
    expect(pending.status, ChangeStatus.pending, reason: 'the strictest tier decides');
    expect(pending.tier, PolicyTier.mergeSplitDelete);

    final done = await service.approve(pending.id);
    final franchise = done.ops.first.created!;
    expect((await (db.select(db.albums)..where((x) => x.id.equals(a))).getSingle()).copyrightId, franchise.id);

    await service.undo(done.id);
    expect(await container.read(copyrightRepositoryProvider).watchCopyright(franchise.id).first, isNull,
        reason: 'the franchise it made is gone again');
    expect((await (db.select(db.albums)..where((x) => x.id.equals(a))).getSingle()).copyrightId, isNull);
    expect(await container.read(playlistRepositoryProvider).watchPlaylist(playlist).first, isNotNull);
    expect(await container.read(tagRepositoryProvider).findTagId('Clair Obscur'), tag);
  });

  test('copyright.create finds an existing franchise instead of making a second', () async {
    final franchise = (await container.read(copyrightRepositoryProvider).create('Madoka'))!;
    final change = await submit([{'op': 'copyright.create', 'name': 'MADOKA'}]);
    expect(change.status, ChangeStatus.applied);
    expect(change.ops.single.noop, isTrue);
    expect(change.ops.single.created, Ref.copyright(franchise));
  });
}
