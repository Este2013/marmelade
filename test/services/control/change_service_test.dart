import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// An operation that writes, then fails: what proves a change is all or
/// nothing.
class _WritesThenFails extends Operation {
  const _WritesThenFails();

  @override
  String get name => 'test.writesThenFails';
  @override
  PolicyTier get tier => PolicyTier.collections;
  @override
  String get title => 'Fail';
  @override
  String get description => 'Writes, then fails.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async => Prepared(
        description: 'Write then fail',
        target: null,
        before: null,
        run: (c) async {
          await c.playlists.rename(1, 'Written by the failing step');
          throw const OperationError('it failed on purpose');
        },
      );
}

/// The change pipeline itself: policy, dry run, the journal, undo.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService service;
  late Map<PolicyTier, TierPolicy> policy;
  late List<ChangeDto> events;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(ArtStore(Directory.systemTemp)),
      playbackEngineProvider.overrideWithValue(SilentEngine()),
    ]);
    policy = {for (final t in PolicyTier.values) t: TierPolicy.apply};
    service = ChangeService(
      container: container,
      registry: OperationRegistry([
        ...OperationRegistry.standard().all,
        const _WritesThenFails(),
      ]),
      policy: (tier) => policy[tier]!,
    );
    events = [];
    service.events.listen((e) => events.add(e.change));
  });

  tearDown(() async {
    await service.dispose();
    container.dispose();
    await db.close();
  });

  Future<int> artist(String name, {String? alias}) async {
    final id = await db.into(db.artists).insert(
        ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase()));
    if (alias != null) {
      await db.into(db.artistAliases).insert(ArtistAliasesCompanion.insert(
          artistId: id, alias: alias, aliasKey: alias.toLowerCase()));
    }
    return id;
  }

  Future<int> playlist(String name) => db.into(db.playlists).insert(
      PlaylistsCompanion.insert(name: name, nameKey: name.toLowerCase()));

  Future<List<String>> aliasesOf(int artistId) async => [
        for (final row in await (db.select(db.artistAliases)
              ..where((a) => a.artistId.equals(artistId)))
            .get())
          row.alias,
      ];

  Future<String> playlistName(int id) async =>
      (await (db.select(db.playlists)..where((p) => p.id.equals(id))).getSingle()).name;

  Future<int> journalRows() async => (await db.select(db.controlChanges).get()).length;

  ChangeRequest change(List<Map<String, Object?>> ops, {bool preview = false}) =>
      ChangeRequest(ops: ops, summary: 'test change', preview: preview);

  group('applying and undoing', () {
    test('applied, journalled with its inverse, and undone', () async {
      final camellia = await artist('Camellia');
      final applied = await service.submit(
        change([
          {'op': 'artist.addOtherName', 'artist': 'artist:$camellia', 'name': 'かめりあ', 'kind': 'nativeScript'},
        ]),
        client: 'Claude',
      );
      expect(applied.status, ChangeStatus.applied);
      expect(applied.id, greaterThan(0));
      expect(applied.client, 'Claude');
      expect(applied.tier, PolicyTier.notesNamesLinks);
      expect(applied.ops.single.description, contains('かめりあ'));
      expect(applied.ops.single.after, {'present': true});
      expect(await aliasesOf(camellia), ['かめりあ']);

      final undone = await service.undo(applied.id);
      expect(undone.status, ChangeStatus.undone);
      expect(undone.undoneAt, isNotNull);
      expect(await aliasesOf(camellia), isEmpty);
      expect(events.map((e) => e.status), [ChangeStatus.applied, ChangeStatus.undone]);
    });

    test('a name it already has is a no-op, and undoing it keeps the name', () async {
      final camellia = await artist('Camellia', alias: 'かめりあ');
      final applied = await service.submit(
        change([
          {'op': 'artist.addOtherName', 'artist': 'artist:$camellia', 'name': 'かめりあ'},
        ]),
        client: 'Claude',
      );
      expect(applied.ops.single.noop, isTrue);
      await service.undo(applied.id);
      expect(await aliasesOf(camellia), ['かめりあ'], reason: 'it was there before');
    });

    test('undo stops when the thing was changed since, unless told to go on', () async {
      final id = await playlist('Mix');
      final applied = await service.submit(
        change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'Night mix'}]),
        client: 'Claude',
      );
      // The person renames it again in the app.
      await container.read(playlistRepositoryProvider).rename(id, 'My own name');

      await expectLater(service.undo(applied.id), throwsA(isA<DriftError>()));
      expect(await playlistName(id), 'My own name', reason: 'nothing undone');
      expect((await service.get(applied.id))!.status, ChangeStatus.applied);

      await service.undo(applied.id, force: true);
      expect(await playlistName(id), 'Mix');
    });

    test('a change is all or nothing', () async {
      final id = await playlist('Mix');
      final camellia = await artist('Camellia');
      await expectLater(
        service.submit(
          change([
            {'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'Renamed'},
            {'op': 'artist.addOtherName', 'artist': 'artist:$camellia', 'name': 'Kamelia'},
            {'op': 'test.writesThenFails'},
          ]),
          client: 'Claude',
        ),
        throwsA(isA<ChangeProblems>().having(
            (e) => e.problems.single, 'problem', (index: 2, op: 'test.writesThenFails', message: 'it failed on purpose'))),
      );
      expect(await playlistName(id), 'Mix');
      expect(await aliasesOf(camellia), isEmpty);
      expect(await journalRows(), 0);
    });

    test('a ref to nothing names the operation and what was wrong', () async {
      await expectLater(
        service.submit(
          change([{'op': 'artist.addOtherName', 'artist': 'artist:999', 'name': 'X'}]),
          client: 'Claude',
        ),
        throwsA(isA<ChangeProblems>().having((e) => e.problems.single.message, 'message', 'There is no artist:999.')),
      );
      await expectLater(
        service.submit(change([{'op': 'artist.delete', 'artist': 'artist:1'}]), client: 'Claude'),
        throwsA(isA<ChangeProblems>()),
        reason: 'no such operation',
      );
    });

    test('a preview checks and describes, and writes nothing at all', () async {
      final id = await playlist('Mix');
      final preview = await service.submit(
        change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'Night mix'}], preview: true),
        client: 'Claude',
      );
      expect(preview.id, 0);
      expect(preview.status, ChangeStatus.applied, reason: 'what would happen');
      expect(preview.ops.single.description, 'Rename the playlist "Mix" to "Night mix"', reason: 'a preview says what would happen');
      expect(await playlistName(id), 'Mix');
      expect(await journalRows(), 0);
      expect(events, isEmpty);
    });

    test('a client cannot steer undo: underscore arguments are dropped', () async {
      final id = await playlist('Mix');
      final applied = await service.submit(
        change([
          {'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'B', '_expect': {'name': 'nonsense'}},
        ]),
        client: 'Claude',
      );
      expect(applied.status, ChangeStatus.applied, reason: 'the _expect was ignored');
    });
  });

  group('the policy', () {
    test('Off refuses the whole change and records nothing', () async {
      final id = await playlist('Mix');
      policy[PolicyTier.collections] = TierPolicy.off;
      await expectLater(
        service.submit(
          change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'B'}]),
          client: 'Claude',
        ),
        throwsA(isA<PolicyRefused>()
            .having((e) => e.tier, 'tier', PolicyTier.collections)
            .having((e) => e.ops, 'ops', ['playlist.rename'])),
      );
      expect(await journalRows(), 0);
      expect(await playlistName(id), 'Mix');
    });

    test('Ask keeps it for review; approving applies it', () async {
      final id = await playlist('Mix');
      policy[PolicyTier.collections] = TierPolicy.ask;
      final pending = await service.submit(
        change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'Night mix'}]),
        client: 'Claude',
      );
      expect(pending.status, ChangeStatus.pending);
      expect(pending.ops.single.description, contains('Night mix'),
          reason: 'described for the review list');
      expect(await playlistName(id), 'Mix', reason: 'nothing happens before approval');

      final approved = await service.approve(pending.id);
      expect(approved.status, ChangeStatus.applied);
      expect(approved.decidedAt, isNotNull);
      expect(await playlistName(id), 'Night mix');
      await service.undo(approved.id);
      expect(await playlistName(id), 'Mix');
    });

    test('the strictest tier decides: one Ask operation holds the whole change', () async {
      final id = await playlist('Mix');
      final camellia = await artist('Camellia');
      policy[PolicyTier.notesNamesLinks] = TierPolicy.ask;
      final pending = await service.submit(
        change([
          {'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'B'},
          {'op': 'artist.addOtherName', 'artist': 'artist:$camellia', 'name': 'Kamelia'},
        ]),
        client: 'Claude',
      );
      expect(pending.status, ChangeStatus.pending);
      expect(pending.tier, PolicyTier.notesNamesLinks);
      expect(await playlistName(id), 'Mix');
    });

    test('rejecting marks it and changes nothing', () async {
      final id = await playlist('Mix');
      policy[PolicyTier.collections] = TierPolicy.ask;
      final pending = await service.submit(
        change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'B'}]),
        client: 'Claude',
      );
      final rejected = await service.reject(pending.id);
      expect(rejected.status, ChangeStatus.rejected);
      expect(await playlistName(id), 'Mix');
      await expectLater(service.approve(pending.id), throwsA(isA<ChangeProblems>()));
    });

    test('a proposal that went stale stays pending with the reason', () async {
      final id = await playlist('Mix');
      policy[PolicyTier.collections] = TierPolicy.ask;
      final pending = await service.submit(
        change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'B'}]),
        client: 'Claude',
      );
      await container.read(playlistRepositoryProvider).delete(id);
      await expectLater(service.approve(pending.id), throwsA(isA<ChangeProblems>()));
      final after = (await service.get(pending.id))!;
      expect(after.status, ChangeStatus.pending);
      expect(after.error, contains('There is no playlist:$id'));
      expect((await service.reject(pending.id)).status, ChangeStatus.rejected);
    });

    test('only the client that proposed it can withdraw it', () async {
      final id = await playlist('Mix');
      policy[PolicyTier.collections] = TierPolicy.ask;
      final pending = await service.submit(
        change([{'op': 'playlist.rename', 'playlist': 'playlist:$id', 'name': 'B'}]),
        client: 'Claude',
      );
      await expectLater(service.withdraw(pending.id, client: 'Codex'), throwsA(isA<ChangeProblems>()));
      final withdrawn = await service.withdraw(pending.id, client: 'Claude');
      expect(withdrawn.status, ChangeStatus.withdrawn);
    });
  });

  test('the catalogue lists what clients may send, by tier, and no undo-only steps', () {
    final catalogue = OperationRegistry.standard().catalogue;
    final names = [for (final op in catalogue) op.name];
    expect(names, containsAll(['playlist.rename', 'artist.addOtherName', 'copyright.removeOtherName']));
    expect(catalogue.every((op) => op.arguments['type'] == 'object'), isTrue);
    final tiers = [for (final op in catalogue) op.tier.index];
    expect(tiers, [...tiers]..sort(), reason: 'grouped by tier');
  });
}
