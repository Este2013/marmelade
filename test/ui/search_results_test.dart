import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/features/home/search_results.dart';

/// What a search's answers are shown as: themselves, or -- once it gathers
/// them -- one tile per heading, each of which opens into what is under it.
void main() {
  HomeItemView search({HomeQueryGroup group = HomeQueryGroup.none}) =>
      HomeItemView(
        id: 7,
        sectionId: 3,
        kind: HomeItemKind.query,
        title: 'Loud',
        query: 'tag:hardcore',
        queryType: HomeQueryType.track,
        queryGroup: group,
      );

  HomeItemView song(int id, String title, {String? group, String? image}) =>
      HomeItemView(
        id: -id,
        kind: HomeItemKind.track,
        title: title,
        refId: id,
        group: group,
        imagePath: image,
      );

  test('answers that are not gathered are shown as they came', () {
    final found = [song(1, 'Alpha'), song(2, 'Bravo')];

    expect(searchTiles(search(), found), same(found));
  });

  test('gathered ones become one tile per heading, in the order met', () {
    final found = [
      song(1, 'Alpha', group: 'First Light'),
      song(2, 'Charlie', group: 'First Light'),
      song(3, 'Bravo', group: 'Second Wind'),
    ];

    final tiles = searchTiles(search(group: HomeQueryGroup.album), found);

    expect([for (final t in tiles) t.title], ['First Light', 'Second Wind']);
    expect([for (final t in tiles) t.subtitle], ['2 songs', '1 song']);
    expect([for (final c in tiles.first.children) c.title], ['Alpha', 'Charlie']);
  });

  test('a tile is a collection nobody placed, so it reads as one', () {
    final tiles = searchTiles(
      search(group: HomeQueryGroup.album),
      [song(1, 'Alpha', group: 'First Light')],
    );

    expect(tiles.single.isCollection, isTrue);
    expect(tiles.single.isComputed, isTrue,
        reason: 'a negative number: no row to rearrange or remove');
    expect(tiles.single.sectionId, 3);
  });

  test('every tile has a number of its own', () {
    final tiles = searchTiles(
      search(group: HomeQueryGroup.album),
      [
        song(1, 'Alpha', group: 'A'),
        song(2, 'Bravo', group: 'B'),
        song(3, 'Charlie', group: 'C'),
      ],
    );

    expect({for (final t in tiles) t.id}, hasLength(3));
    expect(tiles.every((t) => t.id < 0), isTrue);
  });

  test('an album\'s tile wears its cover, and a whole one', () {
    final tiles = searchTiles(
      search(group: HomeQueryGroup.album),
      [
        song(1, 'Alpha', group: 'First Light', image: 'ab/abc.jpg'),
        song(2, 'Charlie', group: 'First Light', image: 'ab/abc.jpg'),
      ],
    );

    expect(tiles.single.artworkMode, HomeArtworkMode.single);
    expect(tiles.single.paintedCovers().map((c) => c.path), ['ab/abc.jpg']);
  });

  test('the first song that has a picture lends it, when the first has none',
      () {
    final tiles = searchTiles(
      search(group: HomeQueryGroup.album),
      [
        song(1, 'Alpha', group: 'First Light'),
        song(2, 'Charlie', group: 'First Light', image: 'ab/abc.jpg'),
      ],
    );

    expect(tiles.single.imagePath, 'ab/abc.jpg');
  });

  test('an artist\'s or a year\'s tile is a mosaic of what is in it', () {
    final tiles = searchTiles(
      search(group: HomeQueryGroup.releaseYear),
      [
        song(1, 'Alpha', group: '1999', image: 'a.jpg'),
        song(2, 'Bravo', group: '1999', image: 'b.jpg'),
        song(3, 'Charlie', group: '1999', image: 'a.jpg'),
      ],
    );

    expect(tiles.single.artworkMode, HomeArtworkMode.quadrant);
    expect(tiles.single.imagePath, isNull,
        reason: 'no picture is honestly *its* picture');
    expect(tiles.single.paintedCovers().map((c) => c.path), ['a.jpg', 'b.jpg'],
        reason: 'each cover once, however many songs share it');
  });

  test('albums gathered under an artist are counted as albums', () {
    final tiles = searchTiles(
      search(group: HomeQueryGroup.artist),
      [
        const HomeItemView(
          id: -1,
          kind: HomeItemKind.album,
          title: 'One',
          refId: 1,
          group: 'Somebody',
        ),
        const HomeItemView(
          id: -2,
          kind: HomeItemKind.album,
          title: 'Two',
          refId: 2,
          group: 'Somebody',
        ),
      ],
    );

    expect(tiles.single.subtitle, '2 albums');
  });
}
