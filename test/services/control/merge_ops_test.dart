import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// Merging duplicate artists and albums: always reviewed, and undone exactly
/// -- including what a merge throws away (colliding rows) and what it touches
/// beyond the two (the table-wide clean-ups, Home tiles).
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

  Future<ChangeDto> submit(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  SnapshotRepository snapshots() => container.read(snapshotRepositoryProvider);

  Future<int> count(String table, [String where = '1']) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $table WHERE $where').getSingle()).read<int>('n');

  Future<int> artist(String name, {ArtistKind kind = ArtistKind.unknown, String? description}) =>
      db.into(db.artists).insert(ArtistsCompanion.insert(
          name: name, nameKey: name.toLowerCase(), kind: Value(kind), description: Value(description)));

  Future<int> track(String title, {int? album}) => db.into(db.tracks).insert(
      TracksCompanion.insert(title: title, nameKey: title.toLowerCase(), albumId: Value(album)));

  Future<int> section() => db.into(db.homeSections).insert(HomeSectionsCompanion.insert(title: 'Home', position: 0));

  test('an artist merge waits even on Apply, then undoes to the exact rows', () async {
    final keep = await artist('sweet ARMS', description: '   ');
    final dupe = await artist('Sweet Arms (dupe)', kind: ArtistKind.group, description: 'Four seiyuu');
    final member = await artist('Misato');
    final a = await track('Date A Live');
    final b = await track('Trigger');
    // A credit on both: the unique key collides, and the merge drops the dupe's.
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: a, artistId: keep));
    await db.into(db.trackCredits).insert(
        TrackCreditsCompanion.insert(trackId: a, artistId: dupe, creditedAs: const Value('Sweet Arms')));
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: b, artistId: dupe));
    await db.into(db.artistAliases).insert(ArtistAliasesCompanion.insert(artistId: dupe, alias: 'SA', aliasKey: 'sa'));
    await db.into(db.artistLinks).insert(ArtistLinksCompanion.insert(artistId: dupe, url: 'https://sweetarms.jp'));
    // Membership between the two: becomes a self-membership the clean-up removes.
    await db.into(db.artistMemberships).insert(ArtistMembershipsCompanion.insert(groupId: dupe, memberId: keep));
    await db.into(db.artistMemberships).insert(ArtistMembershipsCompanion.insert(groupId: dupe, memberId: member));
    final album = await db.into(db.albums).insert(
        AlbumsCompanion.insert(title: 'Grimoire', nameKey: 'grimoire', albumArtistId: Value(dupe)));
    final home = await section();
    await db.into(db.homeItems).insert(HomeItemsCompanion.insert(sectionId: home, position: 0, kind: HomeItemKind.artist, refId: Value(keep)));
    await db.into(db.homeItems).insert(HomeItemsCompanion.insert(sectionId: home, position: 1, kind: HomeItemKind.artist, refId: Value(dupe)));
    final before = await snapshots().capture(SnapshotKind.artists, [keep, dupe, member]);

    final pending = await submit([
      {'op': 'artist.merge', 'keep': 'artist:$keep', 'merge': ['artist:$dupe']},
    ]);
    expect(pending.status, ChangeStatus.pending, reason: 'merges always wait for the person');
    expect(pending.ops.single.description,
        'Merge "Sweet Arms (dupe)" into "sweet ARMS": 2 credits, 1 other name, 1 link, 1 album move to "sweet ARMS"');
    expect(await count('artists', 'id = $dupe'), 1, reason: 'nothing happens before approval');

    final done = await service.approve(pending.id);
    expect(done.status, ChangeStatus.applied);
    expect(await count('artists', 'id = $dupe'), 0);
    expect(await count('albums', 'id = $album AND album_artist_id = $keep'), 1);
    expect(await count('artist_memberships', 'group_id = member_id'), 0);
    expect(await count('home_items', "kind = 'artist'"), 1, reason: 'the two tiles fold into one');

    await service.undo(done.id);
    final after = await snapshots().capture(SnapshotKind.artists, [keep, dupe, member]);
    expect(after.fingerprint, before.fingerprint, reason: 'every row back, ids, colliding credit and whitespace included');
    expect(await count('track_credits', "artist_id = $dupe AND track_id = $a AND credited_as = 'Sweet Arms'"), 1);
    expect(await count('artists', "id = $keep AND description = '   '"), 1);
    expect(await count('home_items', "kind = 'artist'"), 2);
  });

  test('editing the kept artist since stops the undo of a merge', () async {
    final keep = await artist('KOTONOHOUSE');
    final dupe = await artist('Kotonohouse');
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: await track('A'), artistId: dupe));
    final pending = await submit([
      {'op': 'artist.merge', 'keep': 'artist:$keep', 'merge': ['artist:$dupe']},
    ]);
    final done = await service.approve(pending.id);
    await db.customStatement("UPDATE artists SET description = 'Producer' WHERE id = $keep");

    await expectLater(service.undo(done.id), throwsA(isA<DriftError>()));
    expect(await count('artists', 'id = $dupe'), 0, reason: 'nothing was put back');
  });

  test('an artist cannot be merged into itself', () async {
    final keep = await artist('A');
    await expectLater(
      submit([
        {'op': 'artist.merge', 'keep': 'artist:$keep', 'merge': ['artist:$keep']},
      ]),
      throwsA(predicate((e) => '$e'.contains('cannot be merged into itself'))),
    );
  });

  test('an album merge moves the tracks, and undo puts them and both albums back exactly', () async {
    final keep = await db.into(db.albums).insert(AlbumsCompanion.insert(
        title: 'Clair Obscur OST', nameKey: 'clair obscur ost', label: const Value('  ')));
    final dupe = await db.into(db.albums).insert(AlbumsCompanion.insert(
        title: 'Clair Obscur: Expedition 33 OST', nameKey: 'clair obscur expedition 33 ost',
        label: const Value('Sandfall'), releaseYear: const Value(2025), releaseMonth: const Value(4)));
    await track('Lumière', album: keep);
    final moved = await track('Alicia', album: dupe);
    await track('Gommage', album: dupe);
    final tag = await db.into(db.tags).insert(TagsCompanion.insert(name: 'Game', nameKey: 'game'));
    await db.into(db.albumTags).insert(AlbumTagsCompanion.insert(albumId: keep, tagId: tag));
    await db.into(db.albumTags).insert(AlbumTagsCompanion.insert(albumId: dupe, tagId: tag));
    final home = await section();
    await db.into(db.homeItems).insert(HomeItemsCompanion.insert(sectionId: home, position: 0, kind: HomeItemKind.album, refId: Value(dupe)));
    final before = await snapshots().capture(SnapshotKind.albums, [keep, dupe]);

    final pending = await submit([
      {'op': 'album.merge', 'keep': 'album:$keep', 'merge': ['album:$dupe']},
    ]);
    expect(pending.status, ChangeStatus.pending);
    expect(pending.ops.single.description,
        'Merge "Clair Obscur: Expedition 33 OST" into the album "Clair Obscur OST": 2 tracks move to it');

    final done = await service.approve(pending.id);
    expect(await count('tracks', 'album_id = $keep'), 3);
    expect(await count('albums', "id = $keep AND label = 'Sandfall' AND release_year = 2025"), 1);
    expect(await count('home_items', "kind = 'album' AND ref_id = $keep"), 1);

    await service.undo(done.id);
    final after = await snapshots().capture(SnapshotKind.albums, [keep, dupe]);
    expect(after.fingerprint, before.fingerprint);
    expect(await count('tracks', 'id = $moved AND album_id = $dupe'), 1);
    expect(await count('albums', "id = $keep AND label = '  ' AND release_year IS NULL"), 1);
    expect(await count('album_tags', 'album_id = $dupe'), 1, reason: 'the colliding tag row, dropped by the merge, is back');
  });
}
