import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/models/copyright_parts.dart';
import 'package:marmelade/domain/models/library_views.dart';

/// The Seasons (a card per season or film, its opening and ending first) and
/// the Cast (a tile per character, the songs they sing, then the songs about
/// them).
void main() {
  TrackRow song(int id) =>
      TrackRow(id: id, title: 'Song $id', credits: const [], durationMs: 1000);
  List<TrackRow> songs(Iterable<int> ids) => [for (final id in ids) song(id)];

  PartRow part(
    int id,
    String name, {
    String kind = 'season',
    int? parent,
    int order = 0,
    String? date,
  }) =>
      PartRow(
        id: id,
        copyrightId: 1,
        name: name,
        kind: kind,
        parentId: parent,
        sortOrder: order,
        releaseDate: date,
      );

  PartTrackRow inPart(int partId, int trackId, {int order = 0, String? role}) =>
      PartTrackRow(
          partId: partId, trackId: trackId, sortOrder: order, role: role);

  group('Seasons', () {
    test('a card per top-level part in their order, every song under it once, '
        'and the songs in no part on a last card', () {
      final seasons = buildSeasons(
        parts: [
          part(2, 'Films', kind: 'movie', order: 1, date: '2012'),
          part(1, 'TV', order: 0, date: '2011-01'),
          part(3, 'Beginnings', kind: 'movie', parent: 2),
          part(4, 'Character songs', kind: 'collection', order: 2),
        ],
        memberships: [
          inPart(1, 10, order: 1, role: 'ending'),
          inPart(1, 11, order: 0, role: 'opening'),
          inPart(2, 12),
          inPart(3, 12),
          inPart(3, 13, role: 'theme'),
          inPart(4, 14, role: 'character song'),
        ],
        tracks: songs([10, 11, 12, 13, 14, 15]),
      );
      expect([for (final c in seasons.cards) c.name],
          ['TV', 'Films', 'Character songs', otherSongsTitle]);
      List<int> ids(SeasonCard c) => [for (final i in c.cells) seasons.tracks[i].id];
      expect(ids(seasons.cards[0]), [11, 10], reason: "the part's own order");
      expect(ids(seasons.cards[1]), [12, 13], reason: 'a film inside counts, a song once');
      expect(ids(seasons.cards[3]), [15]);
      expect(seasons.cards[3].isRest, isTrue);
      expect(seasons.card(SeasonsLayout.restId)!.name, otherSongsTitle);
      expect(seasons.cellsOf(2), seasons.cards[1].cells);
      expect(seasons.cellsOf(99), isNull);
      expect(seasons.cards[0].releaseDate, '2011-01');
    });

    test('a card shows its opening and ending first, then the other roles '
        'in their order, then songs with none', () {
      final seasons = buildSeasons(
        parts: [part(1, 'Season II')],
        memberships: [
          inPart(1, 10, order: 0),
          inPart(1, 11, order: 1, role: 'score'),
          inPart(1, 12, order: 2, role: 'ending'),
          inPart(1, 13, order: 3, role: 'Insert'),
          inPart(1, 14, order: 4, role: 'boss'),
          inPart(1, 15, order: 5, role: 'opening'),
        ],
        tracks: songs([10, 11, 12, 13, 14, 15]),
      );
      final card = seasons.cards.single;
      expect([for (final i in seasons.slotted(card)) seasons.tracks[i].id],
          [15, 12, 13, 11, 14, 10]);
    });

    test('is only offered when a top-level part is broadcast', () {
      final game = buildSeasons(
        parts: [part(1, 'Enter the Gungeon', kind: 'game')],
        memberships: [inPart(1, 10)],
        tracks: songs([10]),
      );
      expect(game.isEmpty, isTrue);
      // A film inside a game does not make the game broadcast.
      final nested = buildSeasons(
        parts: [
          part(1, 'Game', kind: 'game'),
          part(2, 'Cutscenes', kind: 'movie', parent: 1),
        ],
        memberships: [inPart(2, 10)],
        tracks: songs([10]),
      );
      expect(nested.isEmpty, isTrue);
      final film = buildSeasons(
        parts: [part(1, 'Rebellion', kind: ' Movie ')],
        memberships: [inPart(1, 10)],
        tracks: songs([10]),
      );
      expect(film.isEmpty, isFalse);
    });

    test('a part with no songs has no card, and the whole board plays', () {
      final seasons = buildSeasons(
        parts: [part(1, 'Season I'), part(2, 'Season IV', order: 1)],
        memberships: [inPart(1, 10), inPart(1, 11)],
        tracks: songs([10, 11]),
      );
      expect([for (final c in seasons.cards) c.name], ['Season I']);
      expect(seasons.queueFor(1), [0, 1]);
    });

    test('memberships of songs no longer in the franchise are skipped', () {
      final seasons = buildSeasons(
        parts: [part(1, 'Season I')],
        memberships: [inPart(1, 10), inPart(1, 99)],
        tracks: songs([10]),
      );
      expect([for (final t in seasons.tracks) t.id], [10]);
    });
  });

  group('Cast', () {
    const tohka = CastPerson(artistId: 1, name: 'Tohka', voices: ['Marina Inoue']);
    const kurumi = CastPerson(artistId: 2, name: 'Kurumi', voices: ['Asami Sanada']);
    const shiori = CastPerson(artistId: 3, name: 'Shiori');
    const lune = CastPerson(artistId: 4, name: 'Lune');
    CastLink sings(int artist, int track) =>
        CastLink(artistId: artist, trackId: track, isTheme: false);
    CastLink about(int artist, int track) =>
        CastLink(artistId: artist, trackId: track, isTheme: true);

    test('a tile per person with songs, the busiest first then by name; '
        'their songs in release order, then the songs about them', () {
      final cast = buildCast(
        people: const [kurumi, tohka, shiori, lune],
        links: [
          sings(1, 12),
          sings(1, 10),
          about(1, 11),
          sings(2, 13),
          sings(3, 12),
          about(4, 14),
        ],
        tracks: songs([10, 11, 12, 13, 14]),
      );
      expect([for (final m in cast.members) m.person.name],
          ['Tohka', 'Kurumi', 'Lune', 'Shiori']);
      final first = cast.members.first;
      expect([for (final i in first.cells) cast.tracks[i].id], [10, 12, 11]);
      expect([for (final i in first.cells) cast.roles[i]], [null, null, themeRole]);
      expect((first.songCount, first.themeCount), (2, 1));
      expect(cast.member(4)!.themeCount, 1);
      expect(cast.member(4)!.songCount, 0);
    });

    test('a duet is on both tiles, and playing it goes on with that tile '
        'only', () {
      final cast = buildCast(
        people: const [tohka, shiori],
        links: [sings(1, 10), sings(1, 11), sings(3, 11), sings(3, 12)],
        tracks: songs([10, 11, 12]),
      );
      final shioriCells = cast.member(3)!.cells;
      expect([for (final i in shioriCells) cast.tracks[i].id], [11, 12]);
      expect(cast.queueFor(shioriCells.first), shioriCells);
      expect(cast.queueFor(cast.member(1)!.cells.last), cast.member(1)!.cells);
    });

    test('a song both sung by and about someone is listed once, as theirs', () {
      final cast = buildCast(
        people: const [tohka],
        links: [sings(1, 10), about(1, 10)],
        tracks: songs([10]),
      );
      expect(cast.members.single.cells.length, 1);
      expect(cast.roles.single, isNull);
      expect(cast.members.single.themeCount, 0);
    });

    test('someone with no songs here, and links to songs no longer in the '
        'franchise, are left out', () {
      final cast = buildCast(
        people: const [tohka, kurumi],
        links: [sings(1, 10), sings(2, 99)],
        tracks: songs([10]),
      );
      expect([for (final m in cast.members) m.person.name], ['Tohka']);
      expect(
        buildCast(people: const [tohka], links: const [], tracks: songs([10])).isEmpty,
        isTrue,
      );
    });

    test("a tile names the franchise's top-level parts their songs are in, "
        "in the parts' order", () {
      final cast = buildCast(
        people: const [tohka],
        links: [sings(1, 10), sings(1, 11), about(1, 12)],
        tracks: songs([10, 11, 12]),
        parts: [
          part(1, 'Season I', order: 0),
          part(2, 'Mayuri Judgment', kind: 'movie', order: 1),
          part(3, 'Score', kind: 'collection', parent: 2),
          part(4, 'Season V', order: 2),
        ],
        memberships: [inPart(4, 10), inPart(3, 12), inPart(1, 11)],
      );
      expect(cast.members.single.parts,
          ['Season I', 'Mayuri Judgment', 'Season V']);
    });
  });
}
