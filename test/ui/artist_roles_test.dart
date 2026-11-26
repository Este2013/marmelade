import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/edit_repository.dart' show LinkRow;
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/artist_detail_view.dart';

import '../support/silent_player.dart';

/// What an artist's page says about characters.
///
/// Someone who voices characters has a row of them above their songs -- each a
/// card with the character and the franchise it is from, which is a link -- and
/// a character's page says who plays it and where it is from, in the line the
/// tags are in. An artist who is neither has none of it.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  final opened = <String>[];

  TrackRow track(int id) => TrackRow(
        id: id,
        title: 'Track $id',
        credits: const [],
        durationMs: 200000,
      );

  const aoi = ArtistCard(
    id: 2,
    name: 'Aoi Yuki',
    kind: 'person',
    trackCount: 3,
    albumCount: 0,
  );

  const kaname = ArtistCard(
    id: 7,
    name: 'Madoka Kaname',
    kind: 'character',
    trackCount: 3,
    albumCount: 0,
  );

  /// Stands the page up with its own overrides, the way the other detail pages
  /// are tested: every stream faked, so no real query is left running when the
  /// scope is torn down.
  Future<void> open(
    WidgetTester tester, {
    required ArtistCard artist,
    List<CharacterRef> roles = const [],
    CharacterRef? character,
    List<AlbumCard> albums = const [],
    List<Override> more = const [],
  }) async {
    opened.clear();
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => IdlePlayer(db)),
          taggedProvider.overrideWith((ref) => Stream.value(const <TagCard>[])),
          tagCategoriesProvider
              .overrideWith((ref) => Stream.value(const <TagCategoryRow>[])),
          attachedTagsProvider
              .overrideWith((ref, key) => Stream.value(const <AttachedTag>[])),
          artistByIdProvider(artist.id)
              .overrideWith((ref) => Stream.value(artist)),
          artistTracksProvider(artist.id).overrideWith(
              (ref) => Stream.value([track(1), track(2), track(3)])),
          artistAlbumsProvider(artist.id)
              .overrideWith((ref) => Stream.value(albums)),
          artistLinksProvider(artist.id)
              .overrideWith((ref) => Stream.value(const <LinkRow>[])),
          artistRolesProvider(artist.id).overrideWith((ref) => Stream.value(roles)),
          characterProvider(artist.id)
              .overrideWith((ref) => Stream.value(character)),
          ...more,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ArtistDetailView(
              artistId: artist.id,
              onOpenAlbum: (id) => opened.add('album $id'),
              onOpenArtist: (id) => opened.add('artist $id'),
              onOpenCopyright: (id) => opened.add('copyright $id'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const madoka = CharacterRef(
    id: 7,
    name: 'Madoka Kaname',
    copyrightId: 40,
    copyrightName: 'Puella Magi Madoka Magica',
  );
  const haruka = CharacterRef(
    id: 8,
    name: 'Haruka Amami',
    copyrightId: 41,
    copyrightName: 'The Idolmaster',
  );
  const loose = CharacterRef(id: 9, name: 'Nobody From Anywhere');

  group('an artist who plays characters', () {
    testWidgets('has a Roles row, a card for each', (tester) async {
      await open(tester, artist: aoi, roles: const [madoka, haruka]);

      expect(find.text('Roles'), findsOneWidget);
      expect(find.text('Madoka Kaname'), findsOneWidget);
      expect(find.text('Haruka Amami'), findsOneWidget);
      // The franchise, named under the character.
      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('The Idolmaster'), findsOneWidget);
    });

    testWidgets('puts the row above their songs, under a heading of its own',
        (tester) async {
      // No releases at all: the heading used to come only with the releases, so
      // an artist with roles and no albums would have had the row run straight
      // into the first song.
      await open(tester, artist: aoi, roles: const [madoka]);

      expect(find.text('All tracks'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Roles')).dy,
        lessThan(tester.getTopLeft(find.text('All tracks')).dy),
      );
    });

    testWidgets('puts it between their releases and their songs',
        (tester) async {
      await open(
        tester,
        artist: aoi,
        roles: const [madoka],
        albums: const [
          AlbumCard(
            id: 3,
            title: 'Her Own Album',
            artistName: 'Aoi Yuki',
            artistId: 2,
            trackCount: 3,
            imagePath: null,
          ),
        ],
      );

      final releases = tester.getTopLeft(find.text('Releases')).dy;
      final roles = tester.getTopLeft(find.text('Roles')).dy;
      final tracks = tester.getTopLeft(find.text('All tracks')).dy;
      expect(releases, lessThan(roles));
      expect(roles, lessThan(tracks));
    });

    testWidgets('opens the character from its card', (tester) async {
      await open(tester, artist: aoi, roles: const [madoka, haruka]);

      await tester.tap(find.text('Haruka Amami'));
      await tester.pumpAndSettle();

      expect(opened, ['artist 8']);
    });

    testWidgets('opens the franchise from its name, and only that',
        (tester) async {
      await open(tester, artist: aoi, roles: const [madoka, haruka]);

      await tester.tap(find.text('Puella Magi Madoka Magica'));
      await tester.pumpAndSettle();

      // Not also the character: the link is its own target inside the card.
      expect(opened, ['copyright 40']);
    });

    testWidgets('says so when a role has no franchise, and links nothing',
        (tester) async {
      await open(tester, artist: aoi, roles: const [loose]);

      expect(find.text('No franchise set'), findsOneWidget);
      await tester.tap(find.text('No franchise set'));
      await tester.pumpAndSettle();
      // The tap fell through to the card: the character, not a franchise.
      expect(opened, ['artist 9']);
    });
  });

  group('an artist who plays nobody', () {
    testWidgets('has no Roles row, and no heading of its own either',
        (tester) async {
      await open(tester, artist: aoi);

      expect(find.text('Roles'), findsNothing);
      // As before: no releases, no heading.
      expect(find.text('All tracks'), findsNothing);
      expect(find.textContaining('Voiced by', findRichText: true), findsNothing);
    });
  });

  group('a character', () {
    const withVoices = CharacterRef(
      id: 7,
      name: 'Madoka Kaname',
      copyrightId: 40,
      copyrightName: 'Puella Magi Madoka Magica',
      voices: [
        ArtistRef(id: 2, name: 'Aoi Yuki'),
        ArtistRef(id: 5, name: 'Another Voice'),
      ],
    );

    testWidgets('says who plays it, a chip each, linking to their page',
        (tester) async {
      await open(tester, artist: kaname, character: withVoices);

      expect(find.text('CHARACTER'), findsOneWidget);
      expect(find.text('Voiced by: Aoi Yuki', findRichText: true), findsOneWidget);
      expect(
        find.text('Voiced by: Another Voice', findRichText: true),
        findsOneWidget,
      );

      await tester.tap(find.text('Voiced by: Another Voice', findRichText: true));
      await tester.pumpAndSettle();
      expect(opened, ['artist 5']);
    });

    testWidgets('says where it is from, linking to the franchise',
        (tester) async {
      await open(tester, artist: kaname, character: withVoices);

      expect(
        find.text('From: Puella Magi Madoka Magica', findRichText: true),
        findsOneWidget,
      );

      await tester.tap(
        find.text('From: Puella Magi Madoka Magica', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(opened, ['copyright 40']);
    });

    testWidgets('has no line of chips when nobody is recorded and it is from '
        'nowhere', (tester) async {
      await open(
        tester,
        artist: kaname,
        character: const CharacterRef(id: 7, name: 'Madoka Kaname'),
      );

      expect(find.text('CHARACTER'), findsOneWidget);
      expect(find.textContaining('Voiced by', findRichText: true), findsNothing);
      expect(find.textContaining('From:', findRichText: true), findsNothing);
    });
  });

  testWidgets('a person has none of that', (tester) async {
    await open(tester, artist: aoi);

    expect(find.text('CHARACTER'), findsNothing);
    expect(find.textContaining('From:', findRichText: true), findsNothing);
  });
}
