import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/snapshot_repository.dart';

/// Capture and restore: the rows around artists, albums, playlists, tags and
/// franchises, put back exactly, ids and all. What makes merges and deletes
/// made by apps undoable.
void main() {
  late MarmeladeDatabase db;
  late SnapshotRepository snapshots;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    snapshots = SnapshotRepository(db: db, searchIndexer: SearchIndexer(db));
  });

  tearDown(() => db.close());

  Future<int> count(String table, [String where = '1']) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $table WHERE $where').getSingle()).read<int>('n');

  Future<int> track(String title) =>
      db.into(db.tracks).insert(TracksCompanion.insert(title: title, nameKey: title.toLowerCase()));

  Future<int> playlist(String name, {int? parent}) => db.into(db.playlists).insert(
      PlaylistsCompanion.insert(name: name, nameKey: name.toLowerCase(), parentId: Value(parent)));

  test('every foreign key to a captured table is in its capture', () async {
    final tables = [
      for (final row in await db.customSelect("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").get())
        row.read<String>('name'),
    ];
    var checked = 0;
    for (final kind in SnapshotKind.values) {
      final target = snapshotTable(kind);
      final covered = snapshotCoverage(kind);
      for (final table in tables) {
        for (final fk in await db.customSelect('PRAGMA foreign_key_list($table)').get()) {
          if (fk.read<String>('table') != target) continue;
          final from = fk.read<String>('from');
          // A playlist's own parent: descendants are captured as playlists.
          if (table == target && kind == SnapshotKind.playlists && from == 'parent_id') continue;
          // A part's own parent: likewise.
          if (table == target && kind == SnapshotKind.parts && from == 'parent_id') continue;
          checked++;
          expect(covered, contains((table, from)),
              reason: '$table.$from points at $target, and a ${kind.name} capture would not put it back');
        }
      }
    }
    expect(checked, greaterThan(15), reason: 'sanity: the schema was read');
  });

  test('a deleted playlist comes back with its id, rows, inclusions, tags and pin', () async {
    final a = await track('A');
    final parent = await playlist('Mix');
    final child = await playlist('Inner', parent: parent);
    final other = await playlist('Other');
    await db.customStatement('UPDATE playlists SET is_pinned = 1 WHERE id = $parent');
    await db.into(db.playlistItems).insert(PlaylistItemsCompanion.insert(
        playlistId: parent, position: 7, trackId: Value(a), note: const Value('nice')));
    await db.into(db.playlistItems).insert(PlaylistItemsCompanion.insert(
        playlistId: other, position: 0, childPlaylistId: Value(parent)));
    final tag = await db.into(db.tags).insert(TagsCompanion.insert(name: 'Chill', nameKey: 'chill'));
    await db.into(db.playlistTags).insert(PlaylistTagsCompanion.insert(playlistId: parent, tagId: tag));

    final before = await snapshots.capture(SnapshotKind.playlists, [parent]);
    expect(before.ids, unorderedEquals([parent, child]), reason: 'descendants come along');

    await db.customStatement('DELETE FROM playlists WHERE id = $parent');
    expect(await count('playlists'), 1);
    expect(await count('playlist_items'), 0, reason: 'the inclusion in Other went with it');

    await snapshots.restore(before);
    expect((await snapshots.capture(SnapshotKind.playlists, [parent])).fingerprint, before.fingerprint);
    expect(await count('playlist_items', 'playlist_id = $other AND child_playlist_id = $parent'), 1);
    expect(await count('playlist_items', "playlist_id = $parent AND note = 'nice' AND position = 7"), 1,
        reason: 'a column no repository writes, back as it was');
    expect(await count('playlists', 'id = $parent AND is_pinned = 1'), 1);
    expect(await count('playlists', 'id = $child AND parent_id = $parent'), 1);
    expect(await count('playlist_tags', 'playlist_id = $parent'), 1);
  });

  test('a deleted franchise comes back, with what was filed under it and is_verified untouched', () async {
    final franchise = await db.into(db.copyrights).insert(CopyrightsCompanion.insert(name: 'Madoka', nameKey: 'madoka'));
    await db.into(db.copyrightAliases).insert(
        CopyrightAliasesCompanion.insert(copyrightId: franchise, alias: 'まどマギ', aliasKey: 'まどまぎ'));
    final artist = await db.into(db.artists).insert(ArtistsCompanion.insert(
        name: 'Madoka', nameKey: 'madoka', kind: const Value(ArtistKind.character), copyrightId: Value(franchise)));
    final album = await db.into(db.albums).insert(
        AlbumsCompanion.insert(title: 'OST', nameKey: 'ost', copyrightId: Value(franchise)));

    final before = await snapshots.capture(SnapshotKind.copyrights, [franchise]);
    await db.customStatement('DELETE FROM copyrights WHERE id = $franchise');
    expect(await count('artists', 'copyright_id IS NULL'), 1);

    await snapshots.restore(before);
    expect((await snapshots.capture(SnapshotKind.copyrights, [franchise])).fingerprint, before.fingerprint);
    expect(await count('artists', 'id = $artist AND copyright_id = $franchise AND is_verified = 0'), 1);
    expect(await count('albums', 'id = $album AND copyright_id = $franchise AND is_verified = 0'), 1);
    expect(await count('copyright_aliases', 'copyright_id = $franchise'), 1);
  });

  test('a deleted tag comes back on everything it was on, with its sources', () async {
    final tag = await db.into(db.tags).insert(TagsCompanion.insert(name: 'Chill', nameKey: 'chill', color: const Value(255)));
    final child = await db.into(db.tags).insert(TagsCompanion.insert(name: 'Lofi', nameKey: 'lofi', parentTagId: Value(tag)));
    final a = await track('A');
    await db.into(db.trackTags).insert(TrackTagsCompanion.insert(
        trackId: a, tagId: tag, source: const Value(DataSource.fileMetadata), confidence: const Value(0.5)));

    final before = await snapshots.capture(SnapshotKind.tags, [tag]);
    await db.customStatement('DELETE FROM tags WHERE id = $tag');
    expect(await count('tags', 'id = $child AND parent_tag_id IS NULL'), 1);

    await snapshots.restore(before);
    expect((await snapshots.capture(SnapshotKind.tags, [tag])).fingerprint, before.fingerprint);
    expect(await count('tags', 'id = $child AND parent_tag_id = $tag'), 1);
    expect(await count('track_tags', "tag_id = $tag AND source = 'fileMetadata' AND confidence = 0.5"), 1);
  });

  test('the ways between places come back with a deleted place or franchise', () async {
    final franchise = await db.into(db.copyrights).insert(CopyrightsCompanion.insert(name: 'Rain World', nameKey: 'rain world'));
    Future<int> place(String name) => db.into(db.copyrightParts).insert(CopyrightPartsCompanion.insert(
        copyrightId: franchise, name: name, mapShape: const Value('{"node": [0, 0]}')));
    final outskirts = await place('Outskirts');
    final industrial = await place('Industrial Complex');
    final farm = await place('Farm Arrays');
    await db.into(db.partLinks).insert(PartLinksCompanion.insert(
        fromPartId: outskirts, toPartId: industrial, label: const Value('Gate'), oneWay: const Value(true)));
    await db.into(db.partLinks).insert(PartLinksCompanion.insert(fromPartId: farm, toPartId: outskirts));

    final part = await snapshots.capture(SnapshotKind.parts, [outskirts]);
    await db.customStatement('DELETE FROM copyright_parts WHERE id = $outskirts');
    expect(await count('part_links'), 0, reason: 'both ways went with it');
    await snapshots.restore(part);
    expect(await count('part_links', "from_part_id = $outskirts AND label = 'Gate' AND one_way = 1"), 1);
    expect(await count('part_links', 'to_part_id = $outskirts'), 1);

    final whole = await snapshots.capture(SnapshotKind.copyrights, [franchise]);
    await db.customStatement('DELETE FROM copyrights WHERE id = $franchise');
    expect(await count('part_links'), 0);
    await snapshots.restore(whole);
    expect((await snapshots.capture(SnapshotKind.copyrights, [franchise])).fingerprint, whole.fingerprint);
    expect(await count('part_links'), 2);
    expect(await count('copyright_parts', "id = $outskirts AND map_shape IS NOT NULL"), 1);
  });

  test('restoring puts back what changed and lets go of what was added since', () async {
    final keep = await db.into(db.artists).insert(ArtistsCompanion.insert(name: 'Keep', nameKey: 'keep'));
    final a = await track('A');
    await db.into(db.trackCredits).insert(
        TrackCreditsCompanion.insert(trackId: a, artistId: keep, creditedAs: const Value('KEEP')));
    final album = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'R', nameKey: 'r'));

    final before = await snapshots.capture(SnapshotKind.artists, [keep]);
    await db.customStatement("UPDATE artists SET description = 'changed', is_favorite = 1 WHERE id = $keep");
    await db.into(db.artistAliases).insert(ArtistAliasesCompanion.insert(artistId: keep, alias: 'New', aliasKey: 'new'));
    await db.customStatement('UPDATE albums SET album_artist_id = $keep WHERE id = $album');
    await db.customStatement("UPDATE track_credits SET credited_as = 'X' WHERE artist_id = $keep");
    expect((await snapshots.capture(SnapshotKind.artists, [keep])).fingerprint, isNot(before.fingerprint));

    await snapshots.restore(before);
    expect((await snapshots.capture(SnapshotKind.artists, [keep])).fingerprint, before.fingerprint);
    expect(await count('albums', 'album_artist_id IS NULL'), 1);
    expect(await count('artist_aliases'), 0);
  });

  test('a capture survives JSON; a clash with something made since is reported and changes nothing', () async {
    final franchise = await db.into(db.copyrights).insert(CopyrightsCompanion.insert(name: 'Madoka', nameKey: 'madoka'));
    final before = await snapshots.capture(SnapshotKind.copyrights, [franchise]);
    expect(Snapshot.fromJson(before.toJson()).fingerprint, before.fingerprint);

    await db.customStatement('DELETE FROM copyrights WHERE id = $franchise');
    // A franchise of the same name made since: names are unique.
    await db.into(db.copyrights).insert(CopyrightsCompanion.insert(name: 'MADOKA', nameKey: 'madoka'));
    await expectLater(snapshots.restore(before), throwsA(isA<SnapshotConflict>()));
    expect(await count('copyrights'), 1);
  });
}
