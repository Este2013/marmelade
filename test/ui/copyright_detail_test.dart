import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/copyright_detail_view.dart';
import 'package:marmelade/widgets/track_list.dart';

import '../support/silent_player.dart';

/// One franchise's page: its picture and name, who and what is in it, and every
/// song that belongs to it.
///
/// Every stream is faked, as on the other detail pages -- see
/// detail_collapse_test.dart for why -- and what the repository answers is
/// covered against a real schema in test/data/copyright_repository_test.dart.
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

  const card = CopyrightCard(
    id: 40,
    name: 'Puella Magi Madoka Magica',
    characterCount: 2,
    albumCount: 1,
    trackCount: 3,
    aliases: ['Mahou Shoujo Madoka Magica'],
  );

  const characters = [
    CharacterRef(
      id: 7,
      name: 'Madoka Kaname',
      copyrightId: 40,
      copyrightName: 'Puella Magi Madoka Magica',
      voices: [ArtistRef(id: 2, name: 'Aoi Yuki')],
    ),
    CharacterRef(
      id: 8,
      name: 'Homura Akemi',
      copyrightId: 40,
      copyrightName: 'Puella Magi Madoka Magica',
    ),
  ];

  const artists = [
    ArtistCard(
      id: 2,
      name: 'Aoi Yuki',
      kind: 'person',
      trackCount: 9,
      albumCount: 2,
    ),
  ];

  const albums = [
    AlbumCard(
      id: 3,
      title: 'Soundtrack',
      artistName: 'Yuki Kajiura',
      artistId: 5,
      trackCount: 3,
      imagePath: null,
    ),
  ];

  Future<void> open(
    WidgetTester tester, {
    CopyrightCard? copyright = card,
    List<CharacterRef> characterRows = characters,
    List<ArtistCard> artistRows = artists,
    List<AlbumCard> albumRows = albums,
    String? notes,
    Widget? chrome,
    int songs = 3,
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
          copyrightProvider(40).overrideWith((ref) => Stream.value(copyright)),
          copyrightTracksProvider(40).overrideWith(
            (ref) => Stream.value([for (var i = 1; i <= songs; i++) track(i)]),
          ),
          copyrightCharactersProvider(40)
              .overrideWith((ref) => Stream.value(characterRows)),
          copyrightArtistsProvider(40)
              .overrideWith((ref) => Stream.value(artistRows)),
          copyrightAlbumsProvider(40)
              .overrideWith((ref) => Stream.value(albumRows)),
          copyrightEditProvider(40).overrideWith(
            (ref) => Stream.value(
              CopyrightEdit(
                id: 40,
                name: card.name,
                description: notes,
                aliases: const [],
                characters: characterRows,
              ),
            ),
          ),
          ...more,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ?chrome,
                Expanded(
                  child: CopyrightDetailView(
                    copyrightId: 40,
                    onBack: () => opened.add('back'),
                    onOpenArtist: (id) => opened.add('artist $id'),
                    onOpenAlbum: (id) => opened.add('album $id'),
                    onEditCopyright: (id) => opened.add('edit $id'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('the header', () {
    testWidgets('names it, and counts what is in it', (tester) async {
      await open(tester);

      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('2 characters  ·  1 album  ·  3 tracks'), findsOneWidget);
      expect(find.text('Also known as Mahou Shoujo Madoka Magica'),
          findsOneWidget);
    });

    testWidgets('shows the notes, when it has some', (tester) async {
      await open(tester, notes: 'Four girls, one wish each.');

      expect(find.text('Four girls, one wish each.'), findsOneWidget);
    });

    testWidgets('says nothing of other titles or notes when it has none',
        (tester) async {
      await open(
        tester,
        copyright: const CopyrightCard(id: 40, name: 'Bare', trackCount: 3),
        characterRows: const [],
        artistRows: const [],
        albumRows: const [],
      );

      expect(find.textContaining('Also known as'), findsNothing);
    });

    testWidgets('plays and shuffles, and can be edited', (tester) async {
      await open(tester);

      expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Shuffle'), findsOneWidget);

      await tester.tap(find.byTooltip('Edit this copyright'));
      await tester.pumpAndSettle();
      expect(opened, ['edit 40']);
    });
  });

  group('the rows', () {
    testWidgets('list its characters with who plays each', (tester) async {
      await open(tester);

      expect(find.text('Characters'), findsOneWidget);
      expect(find.text('Madoka Kaname'), findsOneWidget);
      expect(find.text('Homura Akemi'), findsOneWidget);
      expect(find.text('Aoi Yuki'), findsWidgets);
      // And says so for one that nobody is recorded for.
      expect(find.text('No voice recorded'), findsOneWidget);
    });

    testWidgets('list the real artists in it, and its albums', (tester) async {
      await open(tester);

      expect(find.text('Artists'), findsOneWidget);
      expect(find.text('9 tracks'), findsOneWidget);
      expect(find.text('Albums'), findsOneWidget);
      expect(find.text('Soundtrack'), findsOneWidget);
    });

    testWidgets('open what is tapped', (tester) async {
      await open(tester);

      // Each scrolled to first: three rows and a header are taller than a window.
      for (final text in ['Homura Akemi', 'Soundtrack', '9 tracks']) {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      expect(opened, ['artist 8', 'album 3', 'artist 2']);
    });

    testWidgets('are left out when there is nothing to put in them',
        (tester) async {
      await open(
        tester,
        characterRows: const [],
        artistRows: const [],
        albumRows: const [],
      );

      expect(find.text('Characters'), findsNothing);
      expect(find.text('Artists'), findsNothing);
      expect(find.text('Albums'), findsNothing);
      // The songs are the page's substance, and are always headed.
      expect(find.text('All tracks'), findsOneWidget);
    });

    testWidgets('come before the songs', (tester) async {
      await open(tester);

      final characterRow = tester.getTopLeft(find.text('Characters')).dy;
      final albumRow = tester.getTopLeft(find.text('Albums')).dy;
      final songs = tester.getTopLeft(find.text('All tracks')).dy;
      expect(characterRow, lessThan(albumRow));
      expect(albumRow, lessThan(songs));
    });
  });

  testWidgets('lists every song that belongs to it, and queues them as its own',
      (tester) async {
    await open(tester);

    // The list is lazy and the songs sit below the header, so what is checked is
    // what the list was given rather than which rows happen to be on screen.
    final list = tester.widget<TrackList>(find.byType(TrackList));
    expect([for (final t in list.tracks) t.id], [1, 2, 3]);
    expect(list.queueSource, QueueSource.copyright);
    expect(list.queueSourceId, 40);
  });

  testWidgets('a copyright that is gone says so, with a way back',
      (tester) async {
    await open(tester, copyright: null);

    expect(find.text('That copyright is gone'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Back'));
    await tester.pumpAndSettle();
    expect(opened, ['back']);
  });

  group('the title bar', () {
    testWidgets('hands its name and controls over once the header has gone',
        (tester) async {
      await open(
        tester,
        chrome: CopyrightDetailChrome(
          copyrightId: 40,
          onBack: () => opened.add('back'),
        ),
        // Long enough to scroll: three songs would not outgrow the window.
        songs: 40,
      );
      expect(
        find.descendant(
          of: find.byType(CopyrightDetailChrome),
          matching: find.text(card.name),
        ),
        findsNothing,
      );

      // Far enough to scroll the header away: the songs are a long list, but
      // the header is the first thing in it.
      //
      // The page's own list, not one of the horizontal rows in its header.
      final page = find
          .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
          .first;
      await tester.drag(page, const Offset(0, -700));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(CopyrightDetailChrome),
          matching: find.text(card.name),
        ),
        findsOne,
      );
    });
  });
}
