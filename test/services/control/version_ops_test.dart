import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/data/repositories/version_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// Version groups, made and filled by an app: grouping is filing, ungrouping
/// waits, a song is a version of one song, and everything is undone exactly.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService service;
  late int single;
  late int cover;
  late int instrumental;
  late int remix;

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
    Future<int> song(String title) =>
        db.into(db.tracks).insert(TracksCompanion.insert(title: title, nameKey: title.toLowerCase()));
    single = await song('Emberfire');
    instrumental = await song('Emberfire (Instrumental)');
    remix = await song('Emberfire (Someone Remix)');
    cover = await song('Something else');
  });

  tearDown(() async {
    await service.dispose();
    container.dispose();
    await db.close();
  });

  VersionRepository versions() => container.read(versionRepositoryProvider);

  Future<ChangeDto> submit(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  Future<List<(int, String?)>> members(int group) async => [
        for (final m in await versions().membersOf(group)) (m.trackId, m.variant),
      ];

  test('songs grouped in one change, named after the original, and ungrouped '
      'on undo', () async {
    final done = await submit([
      {
        'op': 'versions.create',
        'tracks': [
          {'track': 'track:$instrumental', 'variant': 'Instrumental'},
          'track:$single',
        ],
      },
    ]);

    expect(done.status, ChangeStatus.applied, reason: 'filing, applied on Apply');
    final made = done.ops.single.created!;
    expect(made.kind, RefKind.versions);
    expect(done.ops.single.description, 'Grouped 2 songs as "Emberfire": the original and 1 version');
    expect((await versions().group(made.id))!.name, 'Emberfire');
    expect(await members(made.id), [(instrumental, 'Instrumental'), (single, null)]);

    await service.undo(done.id);
    expect(await versions().group(made.id), isNull);
    expect(await db.select(db.versionGroupTracks).get(), isEmpty);
  });

  test('a song is a version of one song: the refusal says where it is', () async {
    final group = await versions().create(name: 'Emberfire');
    await versions().addTracks(group, [(single, null)]);

    await expectLater(
      submit([
        {
          'op': 'versions.create',
          'tracks': ['track:$single', 'track:$cover'],
        },
      ]),
      throwsA(isA<ChangeProblems>().having(
        (e) => '$e',
        'message',
        contains('track:$single is in versions:$group ("Emberfire")'),
      )),
    );

    // A thread is looser: the same song can be in one too.
    final thread = await submit([
      {
        'op': 'versions.create',
        'name': 'The motif',
        'kind': 'thread',
        'tracks': ['track:$single', 'track:$cover'],
      },
    ]);
    expect(thread.status, ChangeStatus.applied);
  });

  test('adding keeps what is there, relabels only what says so, and undoes row '
      'for row', () async {
    final group = await versions().create(name: 'Emberfire');
    await versions().addTracks(group, [(single, null), (instrumental, 'Inst')]);

    final done = await submit([
      {
        'op': 'versions.addTracks',
        'versions': 'versions:$group',
        'tracks': [
          'track:$single',
          {'track': 'track:$instrumental', 'variant': 'Instrumental'},
          {'track': 'track:$remix', 'variant': 'Someone Remix'},
        ],
      },
    ]);
    expect(done.ops.single.description, 'Added 1 song to "Emberfire" (1 version) and relabelled 1 song there');
    expect(await members(group), [
      (single, null),
      (instrumental, 'Instrumental'),
      (remix, 'Someone Remix'),
    ]);

    await service.undo(done.id);
    expect(await members(group), [(single, null), (instrumental, 'Inst')]);
  });

  test('taking out and relabelling undo too, and an edit since stops the undo', () async {
    final group = await versions().create(name: 'Emberfire');
    await versions().addTracks(group, [(single, null), (instrumental, null), (remix, null)]);

    final out = await submit([
      {
        'op': 'versions.removeTracks',
        'versions': 'versions:$group',
        'tracks': ['track:$remix'],
      },
      {
        'op': 'versions.setVariant',
        'versions': 'versions:$group',
        'tracks': ['track:$instrumental'],
        'variant': 'Instrumental',
      },
    ]);
    expect(await members(group), [(single, null), (instrumental, 'Instrumental')]);
    await service.undo(out.id);
    expect(await members(group), [(single, null), (instrumental, null), (remix, null)]);

    final again = await submit([
      {
        'op': 'versions.removeTracks',
        'versions': 'versions:$group',
        'tracks': ['track:$remix'],
      },
    ]);
    await versions().setVariant(group, [single], 'Radio Edit');
    await expectLater(service.undo(again.id), throwsA(isA<DriftError>()));
  });

  test('renaming and making it a thread undo to what it was', () async {
    final group = await versions().create(name: 'Embrefire');
    await versions().addTracks(group, [(single, null)]);

    final done = await submit([
      {'op': 'versions.update', 'versions': 'versions:$group', 'name': 'Emberfire', 'notes': 'From the event.'},
    ]);
    expect(done.ops.single.description, 'Changed the group "Embrefire": rename it "Emberfire", change its notes');
    await service.undo(done.id);
    final back = (await versions().group(group))!;
    expect((back.name, back.notes), ('Embrefire', null));
  });

  test('ungrouping waits even on Apply and comes back exactly', () async {
    final group = await versions().create(name: 'Emberfire');
    await versions().addTracks(group, [(single, null), (instrumental, 'Instrumental')]);
    final snapshots = container.read(snapshotRepositoryProvider);
    final before = await snapshots.capture(SnapshotKind.versions, [group]);

    final pending = await submit([
      {'op': 'versions.delete', 'versions': 'versions:$group'},
    ]);
    expect(pending.status, ChangeStatus.pending);
    expect(pending.ops.single.description, 'Ungroup "Emberfire" (2 songs; the songs stay)');
    final done = await service.approve(pending.id);
    expect(await versions().group(group), isNull);
    expect((await db.select(db.tracks).get()).length, 4, reason: 'the songs stay');

    await service.undo(done.id);
    expect((await snapshots.capture(SnapshotKind.versions, [group])).fingerprint, before.fingerprint);
  });

  test('a song that is not there is named', () async {
    await expectLater(
      submit([
        {
          'op': 'versions.create',
          'tracks': ['track:$single', 'track:9999'],
        },
      ]),
      throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains('There is no track:9999'))),
    );
  });

  test('a group is a ref like any other, but not one to search for', () {
    expect(Ref.parse('versions:4'), const Ref.versions(4));
    final names = OperationRegistry.standard().catalogue.map((o) => o.name);
    expect(
      names,
      containsAll([
        'versions.create',
        'versions.update',
        'versions.delete',
        'versions.addTracks',
        'versions.removeTracks',
        'versions.setVariant',
      ]),
    );
    expect(names, isNot(contains('versions.restoreTracks')));
  });
}
