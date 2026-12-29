import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/domain/text/normalize.dart';

void main() {
  test('a name is ordered without its case, its accents or its article', () {
    expect(nameOrder(null, 'Été'), 'ete');
    expect(nameOrder(null, 'The Beatles'), 'beatles the');
    expect(nameOrder('Noriyuki Makihara', '槇原 敬之'), 'noriyuki makihara');
    expect(nameOrder('  ', 'Zoo'), 'zoo');
  });

  test('songs, albums and artists mix lowercase, uppercase and accents', () async {
    final db = MarmeladeDatabase.memory();
    addTearDown(db.close);
    // As they come out of the editors: some with a sort name typed by hand,
    // some with none.
    const names = [('Zoo', 'Zoo'), ('apple', 'apple'), ('Été', null), ('Banana', null), ('elan', 'elan')];
    for (final (name, sort) in names) {
      final album = await db.into(db.albums).insert(AlbumsCompanion.insert(
          title: name, nameKey: normalizeKey(name), sortTitle: Value(sort)));
      await db.into(db.tracks).insert(TracksCompanion.insert(
          title: name, nameKey: normalizeKey(name), sortTitle: Value(sort), albumId: Value(album)));
      await db.into(db.artists).insert(ArtistsCompanion.insert(
          name: name, nameKey: normalizeKey(name), sortName: Value(sort)));
    }
    final library = LibraryRepository(db);
    const order = ['apple', 'Banana', 'elan', 'Été', 'Zoo'];
    expect([for (final t in await library.watchTracks().first) t.title], order);
    expect([for (final a in await library.watchAlbums().first) a.title], order);
    expect([for (final a in await library.watchArtists(withTracksOnly: false).first) a.name], order);
    expect(
      [for (final t in await library.watchTracks(sort: LibrarySort.nameDescending).first) t.title],
      order.reversed,
    );
  });
}
