import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// Notes, other names, links and lyrics: done by an app, undone by the person.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late ChangeService service;
  late Directory folder;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    folder = await Directory.systemTemp.createTemp('marmelade-notes-');
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(ArtStore(folder)),
      playbackEngineProvider.overrideWithValue(SilentEngine()),
    ]);
    service = ChangeService(
      container: container,
      registry: OperationRegistry.standard(),
      policy: (_) => TierPolicy.apply,
    );
  });

  tearDown(() async {
    await service.dispose();
    container.dispose();
    await db.close();
    await folder.delete(recursive: true);
  });

  Future<ChangeDto> apply(List<Map<String, Object?>> ops) =>
      service.submit(ChangeRequest(ops: ops), client: 'Claude');

  Future<int> artist(String name) => db.into(db.artists).insert(ArtistsCompanion.insert(
        name: name,
        nameKey: name.toLowerCase(),
        sortName: const Value('Camellia, The'),
        disambiguation: const Value('producer'),
        kind: const Value(ArtistKind.person),
      ));

  Future<int> track(String title) =>
      db.into(db.tracks).insert(TracksCompanion.insert(title: title, nameKey: title.toLowerCase()));

  test('notes are written without touching the artist\'s other fields, and undone', () async {
    final id = await artist('Camellia');
    final change = await apply([
      {'op': 'artist.setNotes', 'artist': 'artist:$id', 'notes': 'Speedcore and more.'},
    ]);
    var a = (await container.read(editRepositoryProvider).watchArtist(id).first)!;
    expect(a.description, 'Speedcore and more.');
    expect(a.sortName, 'Camellia, The');
    expect(a.disambiguation, 'producer');
    expect(a.kind, ArtistKind.person);

    await service.undo(change.id);
    a = (await container.read(editRepositoryProvider).watchArtist(id).first)!;
    expect(a.description, isNull);
    expect(a.disambiguation, 'producer');
  });

  test('a franchise\'s notes', () async {
    final id = (await container.read(copyrightRepositoryProvider).create('Touhou'))!;
    final change = await apply([
      {'op': 'copyright.setNotes', 'copyright': 'copyright:$id', 'notes': 'Bullet hell.'},
    ]);
    expect((await container.read(copyrightRepositoryProvider).watchCopyrightEdit(id).first)!.description, 'Bullet hell.');
    await service.undo(change.id);
    expect((await container.read(copyrightRepositoryProvider).watchCopyrightEdit(id).first)!.description, isNull);
  });

  test('other names on albums, tracks and franchises, added and taken back', () async {
    final album = await db.into(db.albums).insert(AlbumsCompanion.insert(title: 'Record', nameKey: 'record'));
    final song = await track('Song');
    final franchise = (await container.read(copyrightRepositoryProvider).create('Madoka'))!;
    final change = await apply([
      {'op': 'album.addOtherName', 'album': 'album:$album', 'name': 'レコード', 'kind': 'nativeScript'},
      {'op': 'track.addOtherName', 'track': 'track:$song', 'name': 'Uta', 'kind': 'romanization'},
      {'op': 'copyright.addOtherName', 'copyright': 'copyright:$franchise', 'name': 'まどマギ'},
    ]);
    expect(change.ops.map((o) => o.description), [
      'Added "レコード" (native script) to Record\'s other names',
      'Added "Uta" (romanisation) to Song\'s other names',
      'Added "まどマギ" to Madoka\'s other names',
    ]);
    final edits = container.read(editRepositoryProvider);
    expect((await edits.watchAlbum(album).first)!.aliases.single.alias, 'レコード');
    expect((await edits.watchTrack(song).first)!.aliases.single.kind, AliasKind.romanization);

    await service.undo(change.id);
    expect((await edits.watchAlbum(album).first)!.aliases, isEmpty);
    expect((await edits.watchTrack(song).first)!.aliases, isEmpty);
    expect((await container.read(copyrightRepositoryProvider).watchCopyrightEdit(franchise).first)!.aliases, isEmpty);
  });

  test('a removed name comes back with its kind and language', () async {
    final id = await artist('Camellia');
    await container.read(editRepositoryProvider)
        .addArtistAlias(id, 'かめりあ', kind: AliasKind.nativeScript, locale: 'ja');
    final change = await apply([
      {'op': 'artist.removeOtherName', 'artist': 'artist:$id', 'name': 'かめりあ'},
    ]);
    expect((await container.read(editRepositoryProvider).watchArtist(id).first)!.aliases, isEmpty);
    await service.undo(change.id);
    final back = (await container.read(editRepositoryProvider).watchArtist(id).first)!.aliases.single;
    expect((back.alias, back.kind, back.locale), ('かめりあ', AliasKind.nativeScript, 'ja'));
  });

  group('links', () {
    test('the kind is worked out from the address; the same link is not added twice', () async {
      final id = await artist('Camellia');
      final change = await apply([
        {'op': 'artist.addLink', 'artist': 'artist:$id', 'url': 'https://www.youtube.com/@camellia'},
      ]);
      final links = await container.read(editRepositoryProvider).watchArtistLinks(id).first;
      expect(links.single.kind, LinkKind.youtube);

      final again = await apply([
        {'op': 'artist.addLink', 'artist': 'artist:$id', 'url': 'http://youtube.com/@camellia/'},
      ]);
      expect(again.ops.single.noop, isTrue, reason: 'scheme, www and a trailing slash aside');

      await service.undo(change.id);
      expect(await container.read(editRepositoryProvider).watchArtistLinks(id).first, isEmpty);
    });

    test('a removed link comes back with its kind and label; nonsense is refused', () async {
      final id = await artist('Camellia');
      await container.read(editRepositoryProvider)
          .addArtistLink(id, 'https://camellia.example', kind: LinkKind.website, label: 'Official');
      final change = await apply([
        {'op': 'artist.removeLink', 'artist': 'artist:$id', 'url': 'https://camellia.example/'},
      ]);
      await service.undo(change.id);
      final link = (await container.read(editRepositoryProvider).watchArtistLinks(id).first).single;
      expect((link.url, link.kind, link.label), ('https://camellia.example', LinkKind.website, 'Official'));

      await expectLater(
        apply([{'op': 'artist.addLink', 'artist': 'artist:$id', 'url': 'javascript:alert(1)'}]),
        throwsA(isA<ChangeProblems>()),
      );
    });
  });

  group('lyrics', () {
    test('written, replaced, and put back as they were', () async {
      final song = await track('Song');
      final lyrics = container.read(lyricsRepositoryProvider);
      await lyrics.save(song, content: 'Old words');
      final entry = (await lyrics.watch(song).first).original!;
      await lyrics.setOffset(entry.id, const Duration(milliseconds: 300));

      final change = await apply([
        {'op': 'track.setLyrics', 'track': 'track:$song', 'text': 'New words'},
        {'op': 'track.setLyrics', 'track': 'track:$song', 'language': 'en', 'text': 'A translation'},
      ]);
      expect(change.ops.map((o) => o.description), ['Replace the lyrics of "Song"', 'Add en lyrics to "Song"']);
      var now = await lyrics.watch(song).first;
      expect(now.original!.raw, 'New words');
      expect(now.translations.single.raw, 'A translation');

      await service.undo(change.id);
      now = await lyrics.watch(song).first;
      expect(now.original!.raw, 'Old words');
      expect(now.original!.offset, const Duration(milliseconds: 300), reason: 'the timing comes back too');
      expect(now.translations, isEmpty);
    });

    test('a document read from a file is linked to the file again on undo', () async {
      final song = await track('Song');
      final file = File('${folder.path}/song.md')..writeAsStringSync('From the file');
      final lyrics = container.read(lyricsRepositoryProvider);
      expect(await lyrics.link(song, path: file.path), isTrue);

      final change = await apply([{'op': 'track.removeLyrics', 'track': 'track:$song'}]);
      expect((await lyrics.watch(song).first).original, isNull);
      await service.undo(change.id);
      final back = (await lyrics.watch(song).first).original!;
      expect(back.filePath, file.path);
      expect(back.raw, 'From the file');
    });

    test('removing what is not there says so', () async {
      final song = await track('Song');
      await expectLater(
        apply([{'op': 'track.removeLyrics', 'track': 'track:$song', 'language': 'fr'}]),
        throwsA(isA<ChangeProblems>().having((e) => e.problems.single.message, 'message', '"Song" has no fr lyrics.')),
      );
    });
  });
}
