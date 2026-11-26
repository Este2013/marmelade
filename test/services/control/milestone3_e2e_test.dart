import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/control_server.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade/services/control/repository_backend.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// The user's own prompts 2 and 4, as an app would send them: over HTTP to the
/// real server and backend, on a library in memory. Proposed, approved in the
/// app, undone -- and the library is exactly as it was, by fingerprint.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService changes;
  late ControlServer server;
  late RepositoryControlBackend backend;
  late Directory folder;
  const token = 'e2e-token';

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    folder = await Directory.systemTemp.createTemp('marmelade-e2e-');
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(ArtStore(Directory('${folder.path}/art'))),
      playbackEngineProvider.overrideWithValue(SilentEngine()),
    ]);
    // As the user would set it: everything but merges and deletes applied.
    TierPolicy policy(PolicyTier tier) =>
        tier == PolicyTier.mergeSplitDelete ? TierPolicy.ask : TierPolicy.apply;
    changes = ChangeService(container: container, registry: OperationRegistry.standard(), policy: policy);
    backend = RepositoryControlBackend(container, appVersion: '0.0.0-test', buildMode: 'debug', changeService: changes);
    server = ControlServer(
      backend: backend,
      token: () => token,
      policy: policy,
      discoveryDirectory: Directory('${folder.path}/control'),
      instance: DiscoveryInfo.debug,
      appVersion: '0.0.0-test',
    );
    await server.start();
  });

  tearDown(() async {
    await server.stop();
    await changes.dispose();
    container.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  Future<(int, Map<String, Object?>)> post(Map<String, Object?> body) async {
    final client = HttpClient();
    try {
      final request = await client.post('127.0.0.1', server.port, '/v1/changes');
      request.headers
        ..set('authorization', 'Bearer $token')
        ..set('x-marmelade-client', 'Claude')
        ..contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (response.statusCode, Map<String, Object?>.from(jsonDecode(text) as Map));
    } finally {
      client.close(force: true);
    }
  }

  SnapshotRepository snapshots() => container.read(snapshotRepositoryProvider);

  test('prompt 2: a franchise with its albums, and the playlist and tag it replaces', () async {
    final ost = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Clair Obscur: Expedition 33 OST', nameKey: 'clair obscur expedition 33 ost'));
    final extras = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Clair Obscur Extras', nameKey: 'clair obscur extras'));
    final song = await db.into(db.tracks).insert(TracksCompanion.insert(title: 'Lumière', nameKey: 'lumiere', albumId: Value(ost)));
    final playlist = await db.into(db.playlists).insert(PlaylistsCompanion.insert(name: 'Clair Obscur', nameKey: 'clair obscur'));
    await container.read(playlistRepositoryProvider).addTracks(playlist, [song]);
    final tags = container.read(tagRepositoryProvider);
    final tag = await tags.upsertTag('Clair Obscur');
    await tags.attach(TagTarget.album, ost, tag);
    final albumsBefore = await snapshots().capture(SnapshotKind.albums, [ost, extras]);
    final playlistBefore = await snapshots().capture(SnapshotKind.playlists, [playlist]);
    final tagBefore = await snapshots().capture(SnapshotKind.tags, [tag]);

    final (status, body) = await post({
      'summary': 'File Clair Obscur under its own franchise',
      'ops': [
        {'op': 'copyright.create', 'name': 'Clair Obscur'},
        {'op': 'album.setCopyright', 'album': 'album:$ost', 'copyright': r'$0'},
        {'op': 'album.setCopyright', 'album': 'album:$extras', 'copyright': r'$0'},
        {'op': 'playlist.delete', 'playlist': 'playlist:$playlist'},
        {'op': 'tag.delete', 'tag': 'tag:$tag'},
      ],
    });
    expect(status, 202, reason: 'the deletes make the whole change wait');
    final pending = ChangeDto.fromJson(Map<String, Object?>.from(body['change'] as Map));
    expect(await db.select(db.copyrights).get(), isEmpty, reason: 'nothing before approval');

    final done = await changes.approve(pending.id);
    final franchise = done.ops.first.created!.id;
    expect((await (db.select(db.albums)..where((a) => a.id.isIn([ost, extras]))).get()).map((a) => a.copyrightId),
        everyElement(franchise));
    expect(await db.select(db.playlists).get(), isEmpty);
    expect(await tags.findTagId('Clair Obscur'), isNull);

    // Undone later, as the person would: timestamps written now differ.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await changes.undo(done.id);
    expect(await db.select(db.copyrights).get(), isEmpty);
    final albumsAfter = await snapshots().capture(SnapshotKind.albums, [ost, extras]);
    expect(albumsAfter.contentFingerprint, albumsBefore.contentFingerprint,
        reason: 'filed back under nothing; only updated_at says it was touched');
    expect(albumsAfter.entities.map((a) => a['is_verified']), everyElement(0),
        reason: 'never edited by hand, and not left marked as if they were');
    expect((await snapshots().capture(SnapshotKind.playlists, [playlist])).fingerprint, playlistBefore.fingerprint);
    expect((await snapshots().capture(SnapshotKind.tags, [tag])).fingerprint, tagBefore.fingerprint);
  });

  test('prompt 4: merge the dupe, make it a group, register its four members', () async {
    Future<int> artist(String name) =>
        db.into(db.artists).insert(ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase()));
    final group = await artist('sweet ARMS');
    final dupe = await artist('sweet ARMS (Misato Fukuen)');
    final members = [for (final name in ['Misato Fukuen', 'Iori Nomizu', 'Kaori Sadohara', 'Misuzu Togashi']) await artist(name)];
    final a = await db.into(db.tracks).insert(TracksCompanion.insert(title: 'Date A Live', nameKey: 'date a live'));
    final b = await db.into(db.tracks).insert(TracksCompanion.insert(title: 'Trigger', nameKey: 'trigger'));
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: a, artistId: group));
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(trackId: b, artistId: dupe));
    final everyone = [group, dupe, ...members];
    final before = await snapshots().capture(SnapshotKind.artists, everyone);

    final (status, body) = await post({
      'summary': 'Tidy up sweet ARMS',
      'ops': [
        {'op': 'artist.merge', 'keep': 'artist:$group', 'merge': ['artist:$dupe']},
        {'op': 'artist.update', 'artist': 'artist:$group', 'kind': 'group'},
        for (final m in members) {'op': 'artist.addMember', 'group': 'artist:$group', 'member': 'artist:$m'},
      ],
    });
    expect(status, 202);
    final pending = ChangeDto.fromJson(Map<String, Object?>.from(body['change'] as Map));
    expect(pending.ops.first.description, startsWith('Merge "sweet ARMS (Misato Fukuen)" into "sweet ARMS": 1 credit'));

    final done = await changes.approve(pending.id);
    expect(done.status, ChangeStatus.applied);
    final kept = await (db.select(db.artists)..where((x) => x.id.equals(group))).getSingle();
    expect(kept.kind, ArtistKind.group);
    expect(await (db.select(db.artistMemberships)..where((m) => m.groupId.equals(group))).get(), hasLength(4));
    expect(await (db.select(db.trackCredits)..where((c) => c.artistId.equals(group))).get(), hasLength(2));

    // Later, so undoing the kind stamps a new updated_at: that must not read
    // as an edit made since the merge.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await changes.undo(done.id);
    expect((await snapshots().capture(SnapshotKind.artists, everyone)).fingerprint, before.fingerprint,
        reason: 'the dupe back with its credit, the kind back, no members');
  });
}
