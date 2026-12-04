import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/models/copyright_parts.dart';
import 'package:marmelade/domain/models/library_views.dart';

/// The Path: parts with a height, laid along a climb or a descent, with forks
/// and side branches.
void main() {
  TrackRow song(int id) => TrackRow(id: id, title: 'Song $id', credits: const [], durationMs: 1000);
  List<TrackRow> songs(Iterable<int> ids) => [for (final id in ids) song(id)];

  PartRow part(
    int id,
    String name, {
    double? height,
    int? parent,
    int? branchOf,
    int order = 0,
    String kind = 'part',
  }) =>
      PartRow(
        id: id,
        copyrightId: 1,
        name: name,
        parentId: parent,
        height: height,
        branchOf: branchOf,
        sortOrder: order,
        kind: kind,
      );

  PartTrackRow inPart(int partId, int trackId, {int order = 0, String? role}) =>
      PartTrackRow(partId: partId, trackId: trackId, sortOrder: order, role: role);

  List<String> drawn(PathTrail trail) => [
        for (final step in trail.steps)
          step.nodes.map((n) => n.name).join(' | '),
      ];
  List<int> played(PathLayout path) => [for (final t in path.tracks) t.id];

  test("a stop is found by its part, with its trail, its picture, and the "
      "songs on no stop as one more stop", () {
    final path = buildPath(
      parts: [
        part(1, 'The Breach', height: 0),
        PartRow(id: 2, copyrightId: 1, name: 'Keep', height: -1, imageId: 7, imagePath: 'places/keep.png'),
        part(3, 'Strawberry Jam'),
        part(4, 'Beginner', height: 1, parent: 3),
      ],
      memberships: [inPart(1, 10), inPart(2, 11), inPart(4, 12)],
      tracks: songs([10, 11, 12, 13]),
    );
    expect(path.node(2)!.imagePath, 'places/keep.png');
    expect(path.node(1)!.imagePath, isNull);
    expect(path.trailOf(4)!.name, 'Strawberry Jam');
    expect(path.trailOf(2)!.name, isNull, reason: "the franchise's own trail");
    expect(path.node(99), isNull);
    expect(path.nodes.map((n) => n.name), ['The Breach', 'Keep', 'Beginner']);

    final rest = path.node(PathLayout.restId)!;
    expect(rest.name, notOnPathTitle);
    expect([for (final i in rest.cells) path.tracks[i].id], [13]);
    expect(path.trailOf(PathLayout.restId), isNull);
  });

  test('no part with a height, no Path', () {
    final path = buildPath(
      parts: [part(1, 'Act I')],
      memberships: [inPart(1, 10)],
      tracks: songs([10]),
    );
    expect(path.isEmpty, isTrue);
  });

  test('a climb is drawn summit first and played from its start', () {
    final path = buildPath(
      parts: [
        part(1, 'Prologue', height: 0),
        part(3, 'Old Site', height: 2),
        part(2, 'Forsaken City', height: 1),
      ],
      memberships: [inPart(1, 10), inPart(2, 20), inPart(2, 21, order: 1), inPart(3, 30)],
      tracks: songs([10, 20, 21, 30]),
    );

    final trail = path.trails.single;
    expect(trail.goesUp, isTrue);
    expect(drawn(trail), ['Old Site', 'Forsaken City', 'Prologue']);
    expect(played(path), [10, 20, 21, 30]);
    expect([for (final i in path.drawnOrder) path.tracks[i].id], [30, 20, 21, 10]);
    expect((trail.stopCount, trail.trackCount), (3, 4));
  });

  test('a descent reads from the top down, a side branch after the stop it leaves', () {
    final path = buildPath(
      parts: [
        part(1, 'The Breach', height: 0),
        part(2, 'Keep', height: -1),
        part(3, 'Oubliette', height: -1.5, branchOf: 2, kind: 'secret floor'),
        part(4, 'Proper', height: -2),
      ],
      memberships: [inPart(1, 10), inPart(2, 20), inPart(3, 30), inPart(4, 40)],
      tracks: songs([10, 20, 30, 40]),
    );

    final trail = path.trails.single;
    expect(trail.goesUp, isFalse);
    expect(drawn(trail), ['The Breach', 'Keep', 'Oubliette', 'Proper']);
    expect(played(path), [10, 20, 30, 40]);
    final branch = trail.steps[2];
    expect(branch.isBranch, isTrue);
    expect(branch.nodes.single.branchOfName, 'Keep');
    expect(trail.steps[1].isBranch, isFalse);
  });

  test('a branch at the height of a stop comes after it', () {
    final path = buildPath(
      parts: [
        part(1, 'Hollow', height: -4, order: 1),
        part(2, 'R&G Dept.', height: -4, branchOf: 1, order: 0),
      ],
      memberships: [inPart(1, 10), inPart(2, 20)],
      tracks: songs([10, 20]),
    );
    expect(drawn(path.trails.single), ['Hollow', 'R&G Dept.']);
  });

  test('stops at one height are a fork, in their order', () {
    final path = buildPath(
      parts: [
        part(1, 'Start', height: 0),
        part(2, 'Shrine', height: -1, order: 2),
        part(3, 'Village', height: -1, order: 1),
        part(4, 'Castle', height: -2),
      ],
      memberships: [inPart(1, 10), inPart(2, 20), inPart(3, 30), inPart(4, 40)],
      tracks: songs([10, 20, 30, 40]),
    );

    final trail = path.trails.single;
    expect(drawn(trail), ['Start', 'Village | Shrine', 'Castle']);
    expect(trail.steps[1].isFork, isTrue);
    expect(played(path), [10, 30, 20, 40]);
    expect(trail.stopCount, 4);
  });

  test("a stop holds the songs of the parts inside it, each once, with each one's role", () {
    final path = buildPath(
      parts: [
        part(1, 'Golden Ridge', height: 4),
        part(2, 'Cliffside', parent: 1),
        part(3, 'Summit', height: 7),
      ],
      memberships: [
        inPart(1, 10, role: 'area'),
        inPart(2, 11, role: 'event'),
        inPart(2, 10),
        inPart(3, 30),
      ],
      tracks: songs([10, 11, 30]),
    );

    expect(played(path), [10, 11, 30]);
    expect(path.roles, ['area', 'event', null]);
  });

  test('each parent with stops is a trail of its own, in the order of the tree', () {
    final path = buildPath(
      parts: [
        part(1, 'Celeste Mountain', kind: 'game', order: 0),
        part(2, 'Strawberry Jam', kind: 'collection', order: 1),
        part(11, 'Prologue', parent: 1, height: 0),
        part(12, 'Forsaken City', parent: 1, height: 1),
        part(21, 'Beginner', parent: 2, height: 1),
        part(22, 'Intermediate', parent: 2, height: 2),
      ],
      memberships: [inPart(11, 10), inPart(12, 20), inPart(21, 30), inPart(22, 40)],
      tracks: songs([10, 20, 30, 40, 50]),
    );

    expect([for (final t in path.trails) t.name], ['Celeste Mountain', 'Strawberry Jam']);
    expect(path.trails.first.kind, 'game');
    expect(played(path), [10, 20, 30, 40, 50]);
    expect(path.restStart, 4, reason: 'song 50 is on no stop');
  });

  test("a stop's own trail inside it keeps its songs, not the stop", () {
    final path = buildPath(
      parts: [
        part(1, 'Zone 1', height: -1),
        part(11, 'Floor 1-1', parent: 1, height: -1),
        part(12, 'Floor 1-2', parent: 1, height: -2),
      ],
      memberships: [inPart(1, 10), inPart(11, 11), inPart(12, 12)],
      tracks: songs([10, 11, 12]),
    );

    expect(path.trails.length, 2);
    expect(path.trails.first.steps.single.nodes.single.cells.length, 1);
    expect(played(path), [10, 11, 12]);
  });

  test('a stop with no songs is left out, and a trail of none', () {
    final path = buildPath(
      parts: [
        part(1, 'Prologue', height: 0),
        part(2, 'Farewell', height: 9),
        part(3, 'Empty', kind: 'game'),
        part(31, 'Nowhere', parent: 3, height: 1),
      ],
      memberships: [inPart(1, 10)],
      tracks: songs([10, 11]),
    );

    expect(path.trails.length, 1);
    expect(drawn(path.trails.single), ['Prologue']);
    expect(played(path), [10, 11]);
  });

  test("songs no longer the franchise's are skipped", () {
    final path = buildPath(
      parts: [part(1, 'Keep', height: -1)],
      memberships: [inPart(1, 10), inPart(1, 99)],
      tracks: songs([10]),
    );
    expect(played(path), [10]);
  });
}
