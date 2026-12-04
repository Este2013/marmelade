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
    List<TrackRow> themes = const [],
    CharacterRef? character,
    List<AlbumCard> albums = const [],
    List<MemberRef> members = const [],
    List<MemberRef> groups = const [],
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
          artistThemesProvider(artist.id)
              .overrideWith((ref) => Stream.value(themes)),
          characterProvider(artist.id)
              .overrideWith((ref) => Stream.value(character)),
          artistMembersProvider(artist.id)
              .overrideWith((ref) => Stream.value(members)),
          artistGroupsProvider(artist.id)
              .overrideWith((ref) => Stream.value(groups)),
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

    testWidgets('has a Themes row of the songs about them, apart from '
        'their own songs', (tester) async {
      await open(tester, artist: kaname, character: madoka, themes: [track(11), track(12)]);

      expect(find.text('Themes'), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-12')), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Themes')).dy,
        lessThan(tester.getTopLeft(find.text('All tracks')).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('has no Themes row when no song is about them', (tester) async {
      await open(tester, artist: kaname, character: madoka);
      expect(find.text('Themes'), findsNothing);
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

  group('a group', () {
    const sweetArms = ArtistCard(
      id: 20,
      name: 'sweet ARMS',
      kind: 'group',
      trackCount: 11,
      albumCount: 5,
      memberCount: 2,
    );
    const iori = MemberRef(
      id: 21,
      name: '野水伊織',
      kind: 'person',
      role: 'Vocals',
    );
    const misuzu = MemberRef(
      id: 22,
      name: '富樫美鈴',
      kind: 'person',
      trackCount: 4,
    );

    testWidgets('has a Members row, a card each, the way a voice has Roles',
        (tester) async {
      await open(tester, artist: sweetArms, members: const [iori, misuzu]);

      expect(find.text('Members'), findsOneWidget);
      expect(find.byKey(const ValueKey('member-21')), findsOneWidget);
      expect(find.byKey(const ValueKey('member-22')), findsOneWidget);
      // Under the name: their part in the group, or else their songs.
      expect(find.text('Vocals'), findsOneWidget);
      expect(find.text('4 tracks'), findsOneWidget);
      // Counted in the line under the name, and the songs get their heading.
      expect(find.textContaining('2 members'), findsOneWidget);
      expect(find.text('All tracks'), findsOneWidget);
    });

    testWidgets('opens a member from their card', (tester) async {
      await open(tester, artist: sweetArms, members: const [iori]);

      await tester.tap(find.byKey(const ValueKey('member-21')));
      expect(opened, ['artist 21']);
    });

    testWidgets('with nobody recorded in it has no Members row',
        (tester) async {
      await open(tester, artist: sweetArms);

      expect(find.text('Members'), findsNothing);
      expect(find.textContaining('member'), findsNothing);
    });
  });

  group('a member of a group', () {
    const iori = ArtistCard(
      id: 21,
      name: '野水伊織',
      kind: 'person',
      trackCount: 6,
      albumCount: 0,
    );
    const sweetArms = MemberRef(id: 20, name: 'sweet ARMS', kind: 'group');

    testWidgets('says which group, as a chip by the tags, the way a character '
        'says who plays it', (tester) async {
      await open(tester, artist: iori, groups: const [sweetArms]);

      final chip = find.textContaining('Member of: ');
      expect(chip, findsOneWidget);
      expect(find.textContaining('sweet ARMS'), findsOneWidget);

      await tester.tap(chip);
      expect(opened, ['artist 20']);
    });

    testWidgets('names their part in it when one is written down',
        (tester) async {
      await open(
        tester,
        artist: iori,
        groups: const [
          MemberRef(id: 20, name: 'sweet ARMS', kind: 'group', role: 'Vocals'),
        ],
      );

      expect(find.textContaining('Vocals'), findsOneWidget);
    });

    testWidgets('has no Members row of their own', (tester) async {
      await open(tester, artist: iori, groups: const [sweetArms]);

      expect(find.text('Members'), findsNothing);
    });
  });
}
