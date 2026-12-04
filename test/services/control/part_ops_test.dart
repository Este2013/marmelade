import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/part_repository.dart';
import 'package:marmelade/domain/models/copyright_map.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade/services/control/repository_backend.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// A franchise's parts, made and filled by an app: arranging is filing, a
/// delete always waits, and everything is undone exactly.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService service;
  late int franchise;
  late int ost;
  late List<int> songs;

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
    franchise = (await container
        .read(copyrightRepositoryProvider)
        .create('Hollow Knight'))!;
    ost = await db
        .into(db.albums)
        .insert(
          AlbumsCompanion.insert(
            title: 'Hollow Knight OST',
            nameKey: 'hollow knight ost',
            copyrightId: Value(franchise),
          ),
        );
    songs = [
      for (final (no, title) in [
        (2, 'Dirtmouth'),
        (1, 'Enter Hallownest'),
        (3, 'Greenpath'),
      ])
        await db
            .into(db.tracks)
            .insert(
              TracksCompanion.insert(
                title: title,
                nameKey: title.toLowerCase(),
                albumId: Value(ost),
                trackNo: Value(no),
              ),
            ),
    ];
  });

  tearDown(() async {
    await service.dispose();
    container.dispose();
    await db.close();
  });

  PartRepository parts() => container.read(partRepositoryProvider);

  Future<ChangeDto> submit(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  Future<List<(int, String?)>> members(int part) async => [
    for (final m in await parts().membersOf(part)) (m.trackId, m.role),
  ];

  test(
    'a whole tree goes in as one change, an album filling a part in disc and '
    'track order, and comes out again on undo',
    () async {
      final done = await submit([
        {
          'op': 'part.create',
          'copyright': 'copyright:$franchise',
          'name': 'Hollow Knight',
          'kind': 'Game',
          'releaseDate': '2017-02-24',
        },
        {
          'op': 'part.create',
          'parent': r'$0',
          'name': 'Hallownest',
          'kind': 'region',
          'albums': ['album:$ost'],
          'role': 'area',
        },
      ]);

      expect(
        done.status,
        ChangeStatus.applied,
        reason: 'filing, applied on Apply',
      );
      final game = done.ops[0].created!;
      final region = done.ops[1].created!;
      expect(game.kind, RefKind.part);
      expect(
        done.ops[1].description,
        'Added the region "Hallownest" to "Hollow Knight", with 3 songs',
      );
      final made = await parts().part(game.id);
      expect(
        (made!.kind, made.releaseDate),
        ('game', '2017-02-24'),
        reason: 'kinds are lower case',
      );
      expect((await parts().part(region.id))!.parentId, game.id);
      expect(await members(region.id), [
        (songs[1], 'area'),
        (songs[0], 'area'),
        (songs[2], 'area'),
      ]);

      await service.undo(done.id);
      expect(await parts().watchParts(franchise).first, isEmpty);
      expect(await db.select(db.copyrightPartTracks).get(), isEmpty);
    },
  );

  test(
    "only the franchise's songs go in, and the refusal says which",
    () async {
      final stray = await db
          .into(db.tracks)
          .insert(TracksCompanion.insert(title: 'Stray', nameKey: 'stray'));
      final part = await parts().create(copyrightId: franchise, name: 'OST');

      await expectLater(
        submit([
          {
            'op': 'part.addTracks',
            'part': 'part:$part',
            'tracks': ['track:${songs[0]}', 'track:$stray'],
          },
        ]),
        throwsA(
          isA<ChangeProblems>().having(
            (e) => '$e',
            'message',
            contains('track:$stray is not one of the songs'),
          ),
        ),
      );
      expect(await members(part), isEmpty);
    },
  );

  test('adding keeps what is there, sets the role on all given, and undoes row '
      'for row', () async {
    final part = await parts().create(copyrightId: franchise, name: 'Bosses');
    await parts().addTracks(part, [songs[2]], role: 'boss');

    final done = await submit([
      {
        'op': 'part.addTracks',
        'part': 'part:$part',
        'tracks': ['track:${songs[0]}', 'track:${songs[2]}'],
        'role': 'final boss',
      },
    ]);
    expect(await members(part), [
      (songs[2], 'final boss'),
      (songs[0], 'final boss'),
    ]);
    expect(done.ops.single.description, contains('1 song'));

    await service.undo(done.id);
    expect(await members(part), [(songs[2], 'boss')]);
  });

  test('taking out and setting roles undo too, and an edit since stops the '
      'undo', () async {
    final part = await parts().create(copyrightId: franchise, name: 'OST');
    await parts().addTracks(part, songs);

    final out = await submit([
      {
        'op': 'part.removeTracks',
        'part': 'part:$part',
        'tracks': ['track:${songs[1]}'],
      },
      {
        'op': 'part.setRole',
        'part': 'part:$part',
        'tracks': ['track:${songs[0]}'],
        'role': 'menu',
      },
    ]);
    expect(await members(part), [(songs[0], 'menu'), (songs[2], null)]);
    await service.undo(out.id);
    expect(await members(part), [
      (songs[0], null),
      (songs[1], null),
      (songs[2], null),
    ]);

    final again = await submit([
      {
        'op': 'part.removeTracks',
        'part': 'part:$part',
        'tracks': ['track:${songs[1]}'],
      },
    ]);
    await parts().setRole(part, [songs[0]], 'title');
    await expectLater(service.undo(again.id), throwsA(isA<DriftError>()));
  });

  test('a part moves inside another and back; never inside itself', () async {
    final a = await parts().create(copyrightId: franchise, name: 'A');
    final b = await parts().create(copyrightId: franchise, name: 'B');
    final c = await parts().create(
      copyrightId: franchise,
      name: 'C',
      parentId: b,
    );

    final done = await submit([
      {
        'op': 'part.update',
        'part': 'part:$a',
        'parent': 'part:$b',
        'name': 'A1',
      },
    ]);
    expect(
      done.ops.single.description,
      'Changed the part "A": rename it "A1", move it into B',
    );
    expect((await parts().part(a))!.parentId, b);
    await service.undo(done.id);
    final back = (await parts().part(a))!;
    expect((back.name, back.parentId), ('A', null));
    expect(
      [
        for (final p in await parts().watchParts(franchise).first)
          if (p.parentId == null) p.name,
      ],
      ['A', 'B'],
      reason: 'back in its place among its siblings',
    );

    await expectLater(
      submit([
        {'op': 'part.update', 'part': 'part:$b', 'parent': 'part:$c'},
      ]),
      throwsA(
        isA<ChangeProblems>().having(
          (e) => '$e',
          'message',
          contains('cannot go inside itself'),
        ),
      ),
    );
  });

  test('a delete waits even on Apply, takes the parts inside along, and comes '
      'back exactly', () async {
    final game = await parts().create(
      copyrightId: franchise,
      name: 'Hollow Knight',
    );
    final area = await parts().create(
      copyrightId: franchise,
      name: 'Greenpath',
      parentId: game,
    );
    await parts().addTracks(game, [songs[0]]);
    await parts().addTracks(area, [songs[2]], role: 'area');
    final snapshots = container.read(snapshotRepositoryProvider);
    final before = await snapshots.capture(SnapshotKind.parts, [game]);

    final pending = await submit([
      {'op': 'part.delete', 'part': 'part:$game'},
    ]);
    expect(pending.status, ChangeStatus.pending);
    expect(
      pending.ops.single.description,
      'Delete the part "Hollow Knight", with 1 part inside it and the places of 2 songs (the songs stay)',
    );
    final done = await service.approve(pending.id);
    expect(await parts().watchParts(franchise).first, isEmpty);

    await service.undo(done.id);
    expect(
      (await snapshots.capture(SnapshotKind.parts, [game])).fingerprint,
      before.fingerprint,
    );
    expect(await members(area), [(songs[2], 'area')]);
  });

  group('the Path', () {
    test('a height and a branch are set, said, and undone', () async {
      final keep = await parts().create(copyrightId: franchise, name: 'Keep');
      final oubliette = await parts().create(copyrightId: franchise, name: 'Oubliette');

      final done = await submit([
        {'op': 'part.update', 'part': 'part:$keep', 'height': -1},
        {
          'op': 'part.update',
          'part': 'part:$oubliette',
          'height': -1.5,
          'branchOf': 'part:$keep',
        },
      ]);
      expect(done.status, ChangeStatus.applied);
      expect(
        [for (final op in done.ops) op.description],
        [
          'Changed the part "Keep": put it at height -1 on the Path',
          'Changed the part "Oubliette": put it at height -1.5 on the Path, '
              'make it a side branch off "Keep"',
        ],
      );
      final branch = (await parts().part(oubliette))!;
      expect((branch.height, branch.branchOf), (-1.5, keep));

      final back = await submit([
        {'op': 'part.update', 'part': 'part:$oubliette', 'branchOf': null, 'height': null},
      ]);
      expect(
        back.ops.single.description,
        'Changed the part "Oubliette": take it off the Path, make it a stop on the Path',
      );
      await service.undo(back.id);
      final again = (await parts().part(oubliette))!;
      expect((again.height, again.branchOf), (-1.5, keep));

      await service.undo(done.id);
      final none = (await parts().part(oubliette))!;
      expect((none.height, none.branchOf), (null, null));
      expect((await parts().part(keep))!.height, isNull);
    });

    test('made with a place on it, the branch named by its place in the change', () async {
      final done = await submit([
        {'op': 'part.create', 'copyright': 'copyright:$franchise', 'name': 'Hollow', 'height': -4},
        {
          'op': 'part.create',
          'copyright': 'copyright:$franchise',
          'name': 'R&G Dept.',
          'height': -4.5,
          'branchOf': r'$0',
        },
      ]);
      final hollow = done.ops[0].created!.id;
      final rg = (await parts().part(done.ops[1].created!.id))!;
      expect((rg.height, rg.branchOf), (-4.5, hollow));
    });

    test('a branch of itself or of another franchise is refused', () async {
      final keep = await parts().create(copyrightId: franchise, name: 'Keep');
      final other = (await container.read(copyrightRepositoryProvider).create('Celeste'))!;
      final summit = await parts().create(copyrightId: other, name: 'Summit');

      for (final (target, problem) in [
        (keep, 'cannot be a branch of itself'),
        (summit, 'a part of another franchise'),
      ]) {
        await expectLater(
          submit([
            {'op': 'part.update', 'part': 'part:$keep', 'branchOf': 'part:$target'},
          ]),
          throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains(problem))),
        );
      }
      await expectLater(
        submit([
          {'op': 'part.update', 'part': 'part:$keep', 'height': 'high'},
        ]),
        throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains('must be a number'))),
      );
    });

    test("deleting a stop and undoing it gives its side branches back their link", () async {
      final keep = await parts().create(copyrightId: franchise, name: 'Keep', height: -1);
      final oubliette = await parts().create(
        copyrightId: franchise,
        name: 'Oubliette',
        height: -1.5,
        branchOf: keep,
      );

      final pending = await submit([
        {'op': 'part.delete', 'part': 'part:$keep'},
      ]);
      final done = await service.approve(pending.id);
      expect((await parts().part(oubliette))!.branchOf, isNull);

      await service.undo(done.id);
      expect((await parts().part(keep))!.height, -1);
      expect((await parts().part(oubliette))!.branchOf, keep);
    });

    test('a part read through the API says where it is on the Path', () async {
      final keep = await parts().create(copyrightId: franchise, name: 'Keep', height: -1);
      final oubliette = await parts().create(
        copyrightId: franchise,
        name: 'Oubliette',
        height: -1.5,
        branchOf: keep,
      );
      final backend = RepositoryControlBackend(container, appVersion: '0.0.0-test', buildMode: 'debug');
      addTearDown(backend.dispose);
      final json = (await backend.part(oubliette))!.toJson();
      expect((json['height'], json['branchOf']), (-1.5, 'part:$keep'));
      final plain = (await backend.part(keep))!.toJson();
      expect(plain.containsKey('branchOf'), isFalse);
    });
  });

  group('the map', () {
    test('a shape is drawn, redrawn, taken off, and each step undone', () async {
      final crossroads = await parts().create(copyrightId: franchise, name: 'Forgotten Crossroads');

      final drawn = await submit([
        {
          'op': 'part.setShape',
          'part': 'part:$crossroads',
          'shape': {
            'outline': [[0, 0], [100, 0], [100, 80], [0, 80]],
            'smooth': true,
            'border': '#5d7fa3',
          },
        },
      ]);
      expect(drawn.status, ChangeStatus.applied);
      expect(drawn.ops.single.description,
          'Drew "Forgotten Crossroads" on the map as a smooth outline of 4 points');
      expect((await parts().part(crossroads))!.mapShape, contains('"smooth":true'));

      final moved = await submit([
        {'op': 'part.setShape', 'part': 'part:$crossroads', 'shape': {'node': [10, 10]}},
      ]);
      expect(moved.ops.single.description, 'Redrew "Forgotten Crossroads" on the map as a node');
      final off = await submit([
        {'op': 'part.setShape', 'part': 'part:$crossroads', 'shape': null},
      ]);
      expect(off.ops.single.description, 'Took "Forgotten Crossroads" off the map');
      expect((await parts().part(crossroads))!.mapShape, isNull);

      await service.undo(off.id);
      expect((await parts().part(crossroads))!.mapShape, '{"node":[10.0,10.0]}');
      await service.undo(moved.id);
      expect((await parts().part(crossroads))!.mapShape, contains('outline'));
      await service.undo(drawn.id);
      expect((await parts().part(crossroads))!.mapShape, isNull);
    });

    test('a shape that does not read is refused, saying why', () async {
      final keep = await parts().create(copyrightId: franchise, name: 'Keep');
      await expectLater(
        submit([
          {
            'op': 'part.setShape',
            'part': 'part:$keep',
            'shape': {
              'outline': [[0, 0], [1, 1]],
            },
          },
        ]),
        throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains('at least 3'))),
      );
    });

    test('a way is made, changed, taken away and put back; either end names it', () async {
      final dirtmouth = await parts().create(copyrightId: franchise, name: 'Dirtmouth');
      final crossroads = await parts().create(copyrightId: franchise, name: 'Crossroads');

      final joined = await submit([
        {'op': 'part.link', 'from': 'part:$dirtmouth', 'to': 'part:$crossroads', 'label': 'Well'},
      ]);
      expect(joined.ops.single.description, 'Joined "Dirtmouth" and "Crossroads" ("Well")');
      final changed = await submit([
        {
          'op': 'part.link',
          'from': 'part:$crossroads',
          'to': 'part:$dirtmouth',
          'style': 'dashed',
          'oneWay': true,
        },
      ]);
      expect(changed.ops.single.description,
          'Changed the way between "Crossroads" and "Dirtmouth", dashed, one way');
      final link = (await parts().linkBetween(dirtmouth, crossroads))!;
      expect((link.fromPartId, link.label, link.dashed, link.oneWay), (crossroads, null, true, true),
          reason: 'one way per pair: the new one replaced the old');

      final gone = await submit([
        {'op': 'part.unlink', 'from': 'part:$dirtmouth', 'to': 'part:$crossroads'},
      ]);
      expect(gone.ops.single.description, 'Took away the way between "Dirtmouth" and "Crossroads"');
      expect(await parts().linkBetween(dirtmouth, crossroads), isNull);

      await service.undo(gone.id);
      expect((await parts().linkBetween(crossroads, dirtmouth))!.oneWay, isTrue);
      await service.undo(changed.id);
      final back = (await parts().linkBetween(dirtmouth, crossroads))!;
      expect((back.fromPartId, back.label, back.oneWay), (dirtmouth, 'Well', false));
      await service.undo(joined.id);
      expect(await db.select(db.partLinks).get(), isEmpty);
    });

    test('a way to itself or into another franchise is refused', () async {
      final keep = await parts().create(copyrightId: franchise, name: 'Keep');
      final other = (await container.read(copyrightRepositoryProvider).create('Celeste'))!;
      final summit = await parts().create(copyrightId: other, name: 'Summit');
      for (final (target, problem) in [
        (keep, 'two different places'),
        (summit, 'different franchises'),
      ]) {
        await expectLater(
          submit([
            {'op': 'part.link', 'from': 'part:$keep', 'to': 'part:$target'},
          ]),
          throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains(problem))),
        );
      }
    });

    test('deleting a place takes its ways along, and undoing it brings them back', () async {
      final a = await parts().create(copyrightId: franchise, name: 'A');
      final b = await parts().create(copyrightId: franchise, name: 'B');
      await parts().link(PartLinkRow(fromPartId: a, toPartId: b, label: 'Gate'));
      final pending = await submit([
        {'op': 'part.delete', 'part': 'part:$b'},
      ]);
      final done = await service.approve(pending.id);
      expect(await db.select(db.partLinks).get(), isEmpty);
      await service.undo(done.id);
      expect((await parts().linkBetween(a, b))!.label, 'Gate');
    });

    test('a place read through the API says how it is drawn and where its ways go', () async {
      final a = await parts().create(copyrightId: franchise, name: 'A');
      final b = await parts().create(copyrightId: franchise, name: 'B');
      await parts().setShape(a, MapShape.parse({'node': [0, 0]}));
      await parts().link(PartLinkRow(fromPartId: a, toPartId: b, oneWay: true));
      final backend = RepositoryControlBackend(container, appVersion: '0.0.0-test', buildMode: 'debug');
      addTearDown(backend.dispose);
      final json = (await backend.part(a))!.toJson();
      expect(json['shape'], {'node': [0.0, 0.0]});
      expect(json['links'], [
        {'from': 'part:$a', 'to': 'part:$b', 'style': 'solid', 'oneWay': true},
      ]);
      expect((await backend.part(b))!.toJson().containsKey('shape'), isFalse);
      final whole = (await backend.copyright(franchise))!.toJson();
      expect((whole['links']! as List).length, 1);
    });
  });

  test("deleting the franchise and undoing it brings its parts back", () async {
    final part = await parts().create(copyrightId: franchise, name: 'OST');
    await parts().addTracks(part, songs, role: 'score');

    final pending = await submit([
      {'op': 'copyright.delete', 'copyright': 'copyright:$franchise'},
    ]);
    final done = await service.approve(pending.id);
    expect(await db.select(db.copyrightParts).get(), isEmpty);

    await service.undo(done.id);
    expect((await parts().part(part))!.name, 'OST');
    expect(await members(part), [for (final s in songs) (s, 'score')]);
  });

  test('a part is a ref like any other, but not one to search for', () {
    expect(Ref.parse('part:4'), const Ref.part(4));
    expect(
      OperationRegistry.standard().catalogue.map((o) => o.name),
      containsAll([
        'part.create',
        'part.update',
        'part.delete',
        'part.addTracks',
        'part.removeTracks',
        'part.setRole',
      ]),
    );
    expect(
      OperationRegistry.standard().catalogue.map((o) => o.name),
      isNot(contains('part.restoreTracks')),
    );
  });
}
