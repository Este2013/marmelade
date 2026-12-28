import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/core/experimental.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade/services/control/repository_backend.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// What a released build does with a library that already holds franchise parts,
/// versions and themes: shows none of it, offers none of it to connected apps,
/// and keeps every row.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService service;
  late int franchise, album, song, character, part, group;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        artStoreProvider.overrideWithValue(ArtStore(Directory.systemTemp)),
        playbackEngineProvider.overrideWithValue(SilentEngine()),
      ],
    );
    service = ChangeService(
      container: container,
      registry: OperationRegistry.standard(),
      policy: (_) => TierPolicy.apply,
    );
    franchise = (await container.read(copyrightRepositoryProvider).create('Celeste'))!;
    album = await db.into(db.albums).insert(AlbumsCompanion.insert(
          title: 'Celeste',
          nameKey: 'celeste',
          copyrightId: Value(franchise),
        ));
    final songs = [
      for (final title in ['First Steps', 'First Steps (Piano)'])
        await db.into(db.tracks).insert(TracksCompanion.insert(
              title: title,
              nameKey: title.toLowerCase(),
              albumId: Value(album),
            )),
    ];
    song = songs.first;
    character = await db.into(db.artists).insert(ArtistsCompanion.insert(
          name: 'Madeline',
          nameKey: 'madeline',
          copyrightId: Value(franchise),
        ));
    await db.into(db.trackCredits).insert(TrackCreditsCompanion.insert(
          trackId: song,
          artistId: character,
        ));
    await container.read(editRepositoryProvider).setTrackSubjects(song, [character]);
    part = await db.into(db.copyrightParts).insert(CopyrightPartsCompanion.insert(
          copyrightId: franchise,
          name: 'Forsaken City',
          height: const Value(1),
          mapShape: const Value('{"node":[1,1],"size":10}'),
        ));
    await db.into(db.copyrightPartTracks).insert(
        CopyrightPartTracksCompanion.insert(partId: part, trackId: song));
    group = await db
        .into(db.versionGroups)
        .insert(VersionGroupsCompanion.insert(name: 'First Steps'));
    for (final id in songs) {
      await db.into(db.versionGroupTracks).insert(
          VersionGroupTracksCompanion.insert(groupId: group, trackId: id));
    }
  });

  tearDown(() async {
    experimentalFranchises = true;
    await service.dispose();
    container.dispose();
    await db.close();
  });

  Future<T> first<T>(StreamProvider<T> provider) async {
    final sub = container.listen(provider, (_, _) {});
    try {
      return await container.read(provider.future);
    } finally {
      sub.close();
    }
  }

  Future<List<int>> shown() async {
    // A family keeps its answer; each run asks afresh.
    container.invalidate(copyrightPartsProvider);
    container.invalidate(copyrightCastLinksProvider);
    container.invalidate(copyrightVersionsProvider);
    container.invalidate(albumVersionsProvider);
    container.invalidate(trackVersionsProvider);
    container.invalidate(trackVersionIndexProvider);
    container.invalidate(artistThemesProvider);
    return [
      (await first(copyrightPartsProvider(franchise))).length,
      (await first(copyrightCastLinksProvider(franchise))).$2.length,
      (await first(copyrightVersionsProvider(franchise))).$1.length,
      (await first(albumVersionsProvider(album))).$1.length,
      (await first(trackVersionsProvider(song))).$1.length,
      (await first(trackVersionIndexProvider)).length,
      (await first(artistThemesProvider(character))).length,
    ];
  }

  test('nothing is shown while off, and all of it again once on', () async {
    expect(await shown(), everyElement(greaterThan(0)));
    experimentalFranchises = false;
    expect(await shown(), everyElement(0));
    experimentalFranchises = true;
    expect(await shown(), everyElement(greaterThan(0)));
  });

  test('connected apps are not offered it, and are refused it', () async {
    experimentalFranchises = false;
    final registry = OperationRegistry.standard();
    final names = [for (final op in registry.catalogue) op.name];
    expect(names.where((n) => n.startsWith('part.') || n.startsWith('versions.')), isEmpty);
    expect(names, isNot(contains('track.setSubjects')));
    expect(names, containsAll(['track.update', 'playlist.create', 'picture.set']));

    await expectLater(
      service.submit(
        ChangeRequest(ops: [
          {'op': 'part.delete', 'part': 'part:$part'},
        ]),
        client: 'Claude',
      ),
      throwsA(isA<ChangeProblems>()),
    );
    expect(await db.select(db.copyrightParts).get(), hasLength(1));
  });

  test('and reading a franchise or a song says nothing of it', () async {
    final backend = RepositoryControlBackend(container, appVersion: '0.0.0-test', buildMode: 'release');
    addTearDown(backend.dispose);
    experimentalFranchises = false;
    final copyright = (await backend.copyright(franchise))!;
    expect([...copyright.parts, ...copyright.links], isEmpty);
    expect(copyright.trackCount, 2);
    final track = (await backend.track(song))!;
    expect([...?track.versions, ...?track.subjects], isEmpty);
    expect(await backend.part(part), isNull);
    expect(await backend.versions(group), isNull);
  });
}
