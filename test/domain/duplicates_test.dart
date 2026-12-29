import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/domain/duplicates.dart';

void main() {
  var next = 0;
  setUp(() => next = 0);
  DuplicateCandidate song(String title, String artist,
          {int seconds = 200, int? album, int? track, bool lossless = false}) =>
      DuplicateCandidate(
        id: ++next,
        title: title,
        artists: [if (artist.isNotEmpty) artist],
        albumId: album,
        trackNo: track,
        durationMs: seconds * 1000,
        lossless: lossless,
      );

  List<List<int>> find(List<DuplicateCandidate> songs, {Set<String> apart = const {}}) =>
      [for (final g in findDuplicates(songs, apart: apart)) g.ids];

  for (final (title, artist) in const [
    ('Daft Punk - One More Time (Official Video)', 'Daft Punk'),
    ('Daft Punk - One More Time [HD]', 'Some Uploader'),
    ('One More Time', 'Daft Punk - Topic'),
    ('One More Time (Lyrics)', 'DaftPunkVEVO'),
    ('One More Time - Daft Punk', ''),
    ('Daft Punk - One More Time Official Music Video', 'uploads'),
    ('ONE MORE TIME (feat. Romanthony)', 'Daft Punk'),
    ('One More Time (Remastered 2011)', 'Daft Punk'),
    ('Daft Punk「One More Time」MV', 'uploads'),
  ]) {
    test('"$title" by "$artist" is the song from the album', () {
      final rip = song(title, artist, seconds: 202);
      final release = song('One More Time', 'Daft Punk', album: 1, track: 1);
      expect(find([rip, release]), [
        [2, 1]
      ], reason: 'and the one from the album is the one to keep');
    });
  }

  for (final (title, artist, seconds) in const [
    ('One More Time (Live)', 'Daft Punk', 200),
    ('One More Time - Live at Alexandra Palace', 'Daft Punk', 200),
    ('Daft Punk - One More Time (Some Remix) [Official Video]', 'uploads', 200),
    ('One More Time (Instrumental)', 'Daft Punk', 200),
    ('Daft Punk - One More Time (Cover)', 'Somebody', 200),
    ('One More Time', 'Somebody Else', 200),
    ('One More Time', 'Daft Punk', 320),
    ('One More', 'Daft Punk', 200),
    ('Aerodynamic', 'Daft Punk', 200),
  ]) {
    test('"$title" by "$artist" ($seconds s) is another song', () {
      expect(find([song(title, artist, seconds: seconds), song('One More Time', 'Daft Punk', album: 1)]), isEmpty);
    });
  }

  test('the same version twice is a duplicate', () {
    expect(find([song('Song (Live)', 'A band'), song('A band - Song [Live] (Official Audio)', 'x')]), hasLength(1));
  });

  test('a song is not taken for a version by the words in its name', () {
    expect(find([song('Oasis - Live Forever', 'x'), song('Live Forever', 'Oasis')]), hasLength(1));
    expect(find([song('Oasis - Live Forever', 'Oasis'), song('Oasis - Music Lessons', 'Oasis')]), isEmpty);
  });

  test('two numbered songs of one album stay two', () {
    expect(find([song('Interlude', 'A band', album: 1, track: 2), song('Interlude', 'A band', album: 1, track: 9)]), isEmpty);
  });

  test('songs on two albums come last, and say so', () {
    final groups = findDuplicates([
      song('Alpha', 'A band', album: 1),
      song('Alpha', 'A band', album: 2),
      song('Zulu', 'A band'),
      song('Zulu', 'A band', lossless: true),
    ]);
    expect([for (final g in groups) g.acrossAlbums], [false, true]);
    expect(groups.first.ids, [4, 3]);
  });

  test('a pair somebody told apart is not found again', () {
    final songs = [song('Alpha', 'A band'), song('Alpha', 'A band')];
    expect(find(songs), hasLength(1));
    expect(find(songs, apart: {duplicatePair(2, 1)}), isEmpty);
  });
}
