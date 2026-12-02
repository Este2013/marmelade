import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/models/versions.dart';

/// Reading versions out of titles, grouping them, and laying them out. The
/// titles are real ones from the library this was built against.
void main() {
  group('reading a title', () {
    (String, String?) read(String title) {
      final t = parseVersionTitle(title);
      return (t.base, t.variant);
    }

    test('a version in brackets, with or without a space before them', () {
      expect(read('Alicia (Music Box)'), ('Alicia', 'Music Box'));
      expect(read('Aftersnow(Instrumental Ver.)'), ('Aftersnow', 'Instrumental'));
      expect(read('Solringen [Crossfade DEMO ver.]'), ('Solringen', 'Crossfade DEMO Version'));
      expect(read('Rizomata (seatrus \'\'Absorb\'\' Remix)'), ('Rizomata', "seatrus ''Absorb'' Remix"));
    });

    test('after a dash', () {
      expect(read('Mango Mesa - Relics of the Past Mix'), ('Mango Mesa', 'Relics of the Past Mix'));
      expect(read('Pastel - Instrumental'), ('Pastel', 'Instrumental'));
      expect(read('Snowcapped - Edit'), ('Snowcapped', 'Edit'));
    });

    test('every kind of instrumental is one', () {
      for (final title in [
        'ルイナ(Instrumental)',
        'Exclaim of Genesis (inst)',
        'Fine (inst.)',
        'Gertrude (off vocal)',
        'Sky in your BLUE(Instrumental mix)',
        'Sea and Space (Instrumental Version)',
        '全知全能​(​Instrumental Ver​.​)',
      ]) {
        expect(read(title).$2, 'Instrumental', reason: title);
      }
    });

    test('labels are tidied: "ver." spelled out, lower case given a capital', () {
      expect(read('Supplication (Short ver.)').$2, 'Short Version');
      expect(read('Jellyfish (8bit ver)').$2, '8bit version');
      expect(read('Blossom (slowed)').$2, 'Slowed');
      expect(read('Memory Drive (earthtown Remix)').$2, 'earthtown Remix', reason: 'a name keeps its case');
    });

    test('two versions at once are both said', () {
      expect(
        read('Stars Leave Me Now - slowed + reverb (Caspro Remix)'),
        ('Stars Leave Me Now', 'Slowed + reverb, Caspro Remix'),
      );
    });

    test('"Original Mix" is the original', () {
      final t = parseVersionTitle('Costa Chill (Original Mix)');
      expect((t.base, t.variant, t.saysOriginal), ('Costa Chill', null, true));
    });

    test('a bonus track is a place on the release, not a version', () {
      expect(read('Knight of Firmament (Instrumental) [Bonus Track]'), ('Knight of Firmament', 'Instrumental'));
      expect(read('Song [Bonus Track]'), ('Song', null));
    });

    test('"feat." stays part of the name, without hiding a version', () {
      expect(read('すとろべりーカルテ (feat. 桃箱)'), ('すとろべりーカルテ (feat. 桃箱)', null));
      expect(read('すとろべりーカルテ (feat. 桃箱) [Instrumental]'), ('すとろべりーカルテ (feat. 桃箱)', 'Instrumental'));
      expect(
        parseVersionTitle('すとろべりーカルテ (feat. 桃箱) [Instrumental]').key,
        parseVersionTitle('すとろべりーカルテ (feat. 桃箱)').key,
      );
    });

    test('anything else in brackets is part of the name', () {
      expect(read('Disco Descent (1-1)'), ('Disco Descent (1-1)', null));
      expect(read('Crypteque (King Conga)'), ('Crypteque (King Conga)', null));
      expect(
        read('The Road Not Taken (Genshin Impact Animated Short "The Road Not Taken" Original Soundtrack)').$2,
        isNull,
      );
    });

    test('only the last words count: a version word inside a name is not one', () {
      expect(read('Remix Culture'), ('Remix Culture', null));
      expect(read('Live Forever (Demo)'), ('Live Forever', 'Demo'));
    });

    test('a theme song in another language says which, after a colon', () {
      expect(
        read("The Long Way Home (Genshin Impact's 5th Anniversary Theme Song: English Version)"),
        ('The Long Way Home', 'English Version'),
      );
    });
  });

  group('suggesting', () {
    VersionCandidate song(int id, String title, {int? album, Set<int> by = const {}, int seconds = 200, int? group}) =>
        VersionCandidate(id: id, title: title, albumId: album, artistIds: by, durationMs: seconds * 1000, groupId: group);

    /// Each suggestion as "Name: id, id=Version (into group)".
    List<String> suggest(List<VersionCandidate> songs) => [
          for (final s in suggestVersions(songs))
            '${s.name}: ${[for (final (id, v) in s.members) v == null ? '$id' : '$id=$v'].join(', ')}'
                '${s.groupId == null ? '' : ' (into ${s.groupId})'}',
        ];

    test("a song and its instrumental on one album, the original first", () {
      expect(
        suggest([
          song(2, 'Emberfire (Instrumental)', album: 1),
          song(1, 'Emberfire', album: 1),
        ]),
        ['Emberfire: 1, 2=Instrumental'],
      );
    });

    test('across albums only with someone in common', () {
      expect(
        suggest([
          song(1, 'Alicia', album: 7, by: {50}),
          song(2, 'Alicia (Music Box)', album: 9, by: {50}),
          song(3, 'Aurora', album: 1, by: {1}),
          song(4, 'Aurora(instrumental)', album: 2, by: {2}),
        ]),
        ['Alicia: 1, 2=Music Box'],
      );
    });

    test('the same recording on two albums, but not a short edit of it', () {
      expect(
        suggest([
          song(1, 'Fine', album: 1, by: {9}, seconds: 292),
          song(2, 'Fine', album: 2, by: {9}, seconds: 294),
          song(3, '穢れなき薔薇十字', album: 3, by: {9}, seconds: 155),
          song(4, '穢れなき薔薇十字', album: 1, by: {9}, seconds: 355),
        ]),
        ['Fine: 1, 2'],
      );
    });

    test('versions by name, after the originals', () {
      expect(
        suggest([
          song(5, 'Somnusphere (Stilz Remix)', album: 1),
          song(4, 'Somnusphere (Ferus Melek Remix)', album: 1),
          song(3, 'Somnusphere', album: 1),
        ]),
        ['Somnusphere: 3, 4=Ferus Melek Remix, 5=Stilz Remix'],
      );
    });

    test('a song already grouped brings the rest into its group', () {
      expect(
        suggest([
          song(1, 'Lune', album: 1, group: 40),
          song(2, 'Lune (Music Box)', album: 1),
        ]),
        ['Lune: 2=Music Box (into 40)'],
      );
    });

    test('nothing for songs already together, or split between two groups', () {
      expect(
        suggest([
          song(1, 'Lune', album: 1, group: 40),
          song(2, 'Lune (Music Box)', album: 1, group: 40),
          song(3, 'Verso', album: 1, group: 41),
          song(4, 'Verso (Music Box)', album: 1, group: 42),
        ]),
        isEmpty,
      );
    });
  });

  group('the grid', () {
    const groups = [
      VersionGroupRow(id: 1, name: 'Disco Descent'),
      VersionGroupRow(id: 2, name: 'Crypteque'),
      VersionGroupRow(id: 3, name: 'A thread', kind: 'thread'),
      VersionGroupRow(id: 4, name: 'Elsewhere'),
    ];
    const members = [
      VersionMemberRow(groupId: 1, trackId: 10),
      VersionMemberRow(groupId: 1, trackId: 11, variant: 'Shopkeeper', sortOrder: 1),
      VersionMemberRow(groupId: 1, trackId: 12, variant: 'A_Rival', sortOrder: 2),
      VersionMemberRow(groupId: 2, trackId: 20),
      VersionMemberRow(groupId: 2, trackId: 22, variant: 'A_Rival', sortOrder: 1),
      VersionMemberRow(groupId: 3, trackId: 10),
      VersionMemberRow(groupId: 4, trackId: 99),
    ];

    test('a row per song in the order its first version comes, the original '
        'column first and then the most common', () {
      final grid = buildVersionGrid(groups: groups, members: members, order: [20, 22, 10, 11, 12]);

      expect(grid.columns, [null, 'A_Rival', 'Shopkeeper']);
      expect([for (final r in grid.rows) r.group.name], ['Crypteque', 'Disco Descent'],
          reason: 'threads and groups with none of the songs are left out');
      expect(grid.rows.last.cells, {
        null: [10],
        'Shopkeeper': [11],
        'A_Rival': [12],
      });
      expect(grid.rows.last.tracksIn(grid.columns), [10, 12, 11]);
    });

    test('nothing in order, nothing to show', () {
      expect(buildVersionGrid(groups: groups, members: members, order: const []).isEmpty, isTrue);
    });
  });
}
