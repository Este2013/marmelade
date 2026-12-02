import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/models/copyright_parts.dart';
import 'package:marmelade/domain/models/library_views.dart';

/// How a franchise's songs are laid out under its parts: the Chapters view.
void main() {
  TrackRow song(int id) =>
      TrackRow(id: id, title: 'Song $id', credits: const [], durationMs: 1000);

  final songs = [for (var i = 1; i <= 6; i++) song(i)];

  List<String> titles(Chapters c) => [for (final h in c.headings) h.title];

  test('no parts, nothing to lay out', () {
    final chapters = buildChapters(
      parts: const [],
      memberships: const [],
      tracks: songs,
    );

    expect(chapters.isEmpty, isTrue);
  });

  test('parts in their order, each with its songs in theirs, then what is in '
      'none of them', () {
    final chapters = buildChapters(
      parts: const [
        PartRow(
          id: 2,
          copyrightId: 1,
          name: 'Act II',
          kind: 'act',
          sortOrder: 1,
        ),
        PartRow(
          id: 1,
          copyrightId: 1,
          name: 'Act I',
          kind: 'act',
          sortOrder: 0,
        ),
      ],
      memberships: const [
        PartTrackRow(partId: 1, trackId: 3, sortOrder: 1),
        PartTrackRow(partId: 1, trackId: 1, sortOrder: 0, role: 'opening'),
        PartTrackRow(partId: 2, trackId: 2),
      ],
      tracks: songs,
    );

    expect(titles(chapters), ['Act I', 'Act II', notPlacedTitle]);
    expect([for (final t in chapters.tracks) t.id], [1, 3, 2, 4, 5, 6]);
    expect(chapters.roles, ['opening', null, null, null, null, null]);
    expect([for (final h in chapters.headings) h.start], [0, 2, 3]);
    expect([for (final h in chapters.headings) h.trackCount], [2, 1, 3]);
    expect(chapters.headings.last.partId, isNull);
  });

  test('a part inside another comes under it, one level in, and its songs '
      "count towards its parent's", () {
    final chapters = buildChapters(
      parts: const [
        PartRow(id: 1, copyrightId: 1, name: 'Hollow Knight', kind: 'game'),
        PartRow(
          id: 2,
          copyrightId: 1,
          name: 'Greenpath',
          kind: 'area',
          parentId: 1,
        ),
        PartRow(
          id: 3,
          copyrightId: 1,
          name: 'Silksong',
          kind: 'game',
          sortOrder: 1,
        ),
      ],
      memberships: const [
        PartTrackRow(partId: 1, trackId: 1),
        PartTrackRow(partId: 2, trackId: 2),
        PartTrackRow(partId: 2, trackId: 3),
        PartTrackRow(partId: 3, trackId: 4),
      ],
      tracks: songs.sublist(0, 4),
    );

    expect(titles(chapters), ['Hollow Knight', 'Greenpath', 'Silksong']);
    expect([for (final h in chapters.headings) h.depth], [0, 1, 0]);
    expect([for (final h in chapters.headings) h.trackCount], [3, 2, 1]);
    expect([for (final t in chapters.tracks) t.id], [1, 2, 3, 4]);
  });

  test('a song in two parts is listed in both, in its role in each', () {
    final chapters = buildChapters(
      parts: const [
        PartRow(id: 1, copyrightId: 1, name: 'Hollow Knight'),
        PartRow(id: 2, copyrightId: 1, name: 'Silksong', sortOrder: 1),
      ],
      memberships: const [
        PartTrackRow(partId: 1, trackId: 1, role: 'boss'),
        PartTrackRow(partId: 2, trackId: 1, role: 'theme'),
      ],
      tracks: [song(1)],
    );

    expect([for (final t in chapters.tracks) t.id], [1, 1]);
    expect(chapters.roles, ['boss', 'theme']);
    expect(titles(chapters), [
      'Hollow Knight',
      'Silksong',
    ], reason: 'nothing is left over');
  });

  test('a part with nothing in it, however deep, is left out; so are songs '
      'that are no longer the franchise\'s', () {
    final chapters = buildChapters(
      parts: const [
        PartRow(id: 1, copyrightId: 1, name: 'Empty'),
        PartRow(id: 2, copyrightId: 1, name: 'Empty inside', parentId: 1),
        PartRow(id: 3, copyrightId: 1, name: 'Refiled away'),
        PartRow(id: 4, copyrightId: 1, name: 'Kept'),
      ],
      memberships: const [
        PartTrackRow(partId: 3, trackId: 99),
        PartTrackRow(partId: 4, trackId: 1),
      ],
      tracks: [song(1)],
    );

    expect(titles(chapters), ['Kept']);
  });

  test('kinds and roles read as words', () {
    expect(partKindLabel('final boss'), 'Final boss');
    expect(partKindLabel('secret-floor'), 'Secret floor');
    expect(partKindLabel('character_song'), 'Character song');
    expect(partKindLabel('dlc'), 'DLC');
    expect(partKindLabel('ost bonus'), 'OST bonus');
  });
}
