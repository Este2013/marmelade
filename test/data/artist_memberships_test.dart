import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/library_repository.dart';

/// The two sides of a group membership that an artist's page shows: a group's
/// Members row, and a member's "Member of" chips.
void main() {
  late MarmeladeDatabase db;
  late LibraryRepository library;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    library = LibraryRepository(db);
  });

  tearDown(() => db.close());

  Future<int> artist(String name, {ArtistKind kind = ArtistKind.person}) =>
      db.into(db.artists).insert(ArtistsCompanion.insert(
            name: name,
            nameKey: name.toLowerCase(),
            sortName: Value(name),
            kind: Value(kind),
          ));

  Future<void> join(int group, int member, {String? role, int order = 0}) =>
      db.into(db.artistMemberships).insert(ArtistMembershipsCompanion.insert(
            groupId: group,
            memberId: member,
            role: Value(role),
            sortOrder: Value(order),
          ));

  test('a group gives its members, in their order, with their part in it',
      () async {
    final group = await artist('sweet ARMS', kind: ArtistKind.group);
    final iori = await artist('野水伊織');
    final misuzu = await artist('富樫美鈴');
    await join(group, misuzu, order: 1);
    await join(group, iori, role: 'Vocals');

    final members = await library.watchMembers(group).first;
    expect([for (final m in members) m.id], [iori, misuzu]);
    expect(members.first.role, 'Vocals');
    expect(members.first.kind, 'person');
  });

  test('a member gives the groups they are in, and a group its own groups '
      'none of its members', () async {
    final group = await artist('sweet ARMS', kind: ArtistKind.group);
    final other = await artist('Another Unit', kind: ArtistKind.group);
    final iori = await artist('野水伊織');
    await join(group, iori);
    await join(other, iori, role: 'Leader');

    final groups = await library.watchGroupsOf(iori).first;
    expect({for (final g in groups) g.id}, {group, other});
    expect(groups.every((g) => g.isGroup), isTrue);
    expect(await library.watchGroupsOf(group).first, isEmpty);
  });

  test('follows a rename', () async {
    final group = await artist('sweet ARMS', kind: ArtistKind.group);
    final iori = await artist('Iori');
    await join(group, iori);

    final names = library.watchMembers(group).map((m) => m.single.name);
    final seen = <String>[];
    final sub = names.listen(seen.add);
    await pumpEventQueue();
    await (db.update(db.artists)..where((a) => a.id.equals(iori)))
        .write(const ArtistsCompanion(name: Value('野水伊織')));
    await pumpEventQueue();
    await sub.cancel();

    expect(seen.last, '野水伊織');
  });
}
