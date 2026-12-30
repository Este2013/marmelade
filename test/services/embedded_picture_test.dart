import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/metadata/track_metadata.dart';
import 'package:marmelade/services/art/embedded_picture.dart';
import 'package:path/path.dart' as p;

/// Finding the cover inside an album's or a song's own music files, with the
/// files' contents faked: what is tested is which file is asked and which of
/// its pictures is taken.
void main() {
  late MarmeladeDatabase db;
  late int folder;
  const root = r'C:\Music';

  /// The pictures each file "holds", by its path; a path not here throws, as
  /// a file that cannot be read would.
  late Map<String, List<EmbeddedPicture>> files;
  late List<String> opened;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    folder = await db.into(db.libraryFolders).insert(LibraryFoldersCompanion.insert(path: root));
    files = {};
    opened = [];
  });

  tearDown(() => db.close());

  EmbeddedPictureReader reader() => EmbeddedPictureReader(db, read: (path) async {
        opened.add(p.basename(path));
        final pictures = files[path];
        if (pictures == null) throw StateError('cannot read $path');
        return pictures;
      });

  EmbeddedPicture picture(int marker, ImageRole role) =>
      EmbeddedPicture(bytes: Uint8List.fromList([marker]), mimeType: 'image/png', role: role);

  Future<int> album() => db.into(db.albums).insert(AlbumsCompanion.insert(title: 'REN', nameKey: 'ren'));

  /// A song on [albumId] at [trackNo], with one file, holding [pictures].
  Future<int> song(
    String fileName, {
    int? albumId,
    int? trackNo,
    List<EmbeddedPicture>? pictures,
    FileStatus status = FileStatus.present,
  }) async {
    final trackId = await db.into(db.tracks).insert(TracksCompanion.insert(
          title: fileName,
          nameKey: fileName.toLowerCase(),
          albumId: Value(albumId),
          trackNo: Value(trackNo),
        ));
    await db.into(db.mediaFiles).insert(MediaFilesCompanion.insert(
          folderId: folder,
          relativePath: 'Geoxor/$fileName',
          fileName: fileName,
          extension: 'mp3',
          sizeBytes: 1,
          modifiedAt: DateTime.utc(2026),
          trackId: Value(trackId),
          status: Value(status),
        ));
    if (pictures != null) files[p.join(root, 'Geoxor/$fileName')] = pictures;
    return trackId;
  }

  test("an album's cover is the first one in running order", () async {
    final id = await album();
    await song('02.mp3', albumId: id, trackNo: 2, pictures: [picture(2, ImageRole.front)]);
    await song('01.mp3', albumId: id, trackNo: 1, pictures: [picture(1, ImageRole.front)]);

    final found = await reader().forAlbum(id);

    expect(found?.bytes, [1]);
    expect(found?.fileName, '01.mp3');
    expect(opened, ['01.mp3'], reason: 'one file is enough when it has one');
  });

  test('a file with no picture, or one that cannot be read, is passed over', () async {
    final id = await album();
    await song('01.mp3', albumId: id, trackNo: 1, pictures: const []);
    await song('02.mp3', albumId: id, trackNo: 2); // unreadable
    await song('03.mp3', albumId: id, trackNo: 3, pictures: [picture(3, ImageRole.front)]);

    expect((await reader().forAlbum(id))?.fileName, '03.mp3');
  });

  test('a declared front cover beats a picture of the artist that comes first', () async {
    final id = await album();
    await song('01.mp3', albumId: id, trackNo: 1, pictures: [
      picture(8, ImageRole.artist),
      picture(1, ImageRole.front),
    ]);

    expect((await reader().forAlbum(id))?.bytes, [1]);
  });

  test("a missing file is not opened", () async {
    final id = await album();
    await song('01.mp3', albumId: id, trackNo: 1, status: FileStatus.missing, pictures: [picture(1, ImageRole.front)]);

    await expectLater(reader().forAlbum(id), throwsA(isA<MusicFilesUnreadable>()));
    expect(opened, isEmpty);
  });

  test('files that cannot be read are not files without a picture', () async {
    final id = await album();
    await song('01.mp3', albumId: id, trackNo: 1); // unreadable
    await expectLater(reader().forAlbum(id), throwsA(isA<MusicFilesUnreadable>()));

    await song('02.mp3', albumId: id, trackNo: 2, pictures: const []);
    expect(await reader().forAlbum(id), isNull);
  });

  test('gives up after a few files rather than reading a whole box set', () async {
    final id = await album();
    for (var i = 1; i <= 20; i++) {
      await song('$i.mp3', albumId: id, trackNo: i, pictures: const []);
    }

    expect(await reader().forAlbum(id), isNull);
    expect(opened, hasLength(EmbeddedPictureReader.maxFilesTried));
  });

  test("a song's cover is read from its own file", () async {
    final id = await album();
    await song('01.mp3', albumId: id, trackNo: 1, pictures: [picture(1, ImageRole.front)]);
    final ren = await song('REN.mp3', pictures: [picture(5, ImageRole.other)]);

    final found = await reader().forTrack(ren);

    expect(found?.bytes, [5]);
    expect(found?.fileName, 'REN.mp3');
    expect(opened, ['REN.mp3']);
  });
}
