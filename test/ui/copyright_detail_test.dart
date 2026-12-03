import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/models/copyright_parts.dart';
import 'package:marmelade/domain/models/versions.dart';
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

  /// The row as the provider hands it over: characters and artists together,
  /// most tracks first. Aoi Yuki, Madoka's voice, is not on it -- she is
  /// reached from Madoka's card.
  const people = [
    ArtistCard(
      id: 5,
      name: 'Kalafina',
      kind: 'person',
      trackCount: 9,
      albumCount: 2,
    ),
    ArtistCard(
      id: 7,
      name: 'Madoka Kaname',
      kind: 'character',
      trackCount: 4,
      albumCount: 1,
    ),
    ArtistCard(
      id: 8,
      name: 'Homura Akemi',
      kind: 'character',
      trackCount: 2,
      albumCount: 1,
    ),
  ];

  const artistsOnly = [
    ArtistCard(
      id: 5,
      name: 'Kalafina',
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
    List<ArtistCard> peopleRows = people,
    List<AlbumCard> albumRows = albums,
    String? notes,
    Widget? chrome,
    int songs = 3,
    List<PartRow> partRows = const [],
    List<PartTrackRow> memberRows = const [],
    List<VersionGroupRow> versionGroups = const [],
    List<VersionMemberRow> versionMembers = const [],
    List<Override> more = const [],
    double width = 1100,
  }) async {
    opened.clear();
    _RecordingPlayer.played.clear();
    _RecordingPlayer.startedAt.clear();
    await tester.binding.setSurfaceSize(Size(width, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => _RecordingPlayer(db)),
          versionLooksProvider.overrideWith(
            (ref) => Stream.value(const <String, VersionLook>{}),
          ),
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
          copyrightPartsProvider(40)
              .overrideWith((ref) => Stream.value(partRows)),
          copyrightMembershipsProvider(40)
              .overrideWith((ref) => Stream.value(memberRows)),
          copyrightChapterTracksProvider(40).overrideWith(
            (ref) => Stream.value([for (var i = 1; i <= songs; i++) track(i)]),
          ),
          copyrightVersionsProvider(40).overrideWith(
            (ref) => Stream.value((versionGroups, versionMembers)),
          ),
          copyrightPeopleProvider(40)
              .overrideWith((ref) => Stream.value(peopleRows)),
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
        peopleRows: const [],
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
    /// The row's cards, by the name on each, left to right.
    List<String> cardNames(WidgetTester tester) {
      final names = [
        for (final p in people)
          if (find.text(p.name).evaluate().isNotEmpty) p.name,
      ];
      names.sort((a, b) => tester
          .getTopLeft(find.text(a))
          .dx
          .compareTo(tester.getTopLeft(find.text(b)).dx));
      return names;
    }

    testWidgets('characters and artists share one row, in the order given: '
        'most tracks first', (tester) async {
      await open(tester);

      expect(find.text('Artists'), findsOneWidget);
      expect(find.text(' & '), findsOneWidget);
      expect(find.text('Characters'), findsOneWidget);
      expect(cardNames(tester),
          ['Kalafina', 'Madoka Kaname', 'Homura Akemi']);
      expect(find.text('9 tracks'), findsOneWidget);
    });

    testWidgets('a character names who plays them, and says so when nobody is '
        'recorded', (tester) async {
      await open(tester);

      expect(find.text('Aoi Yuki', findRichText: true), findsOneWidget);
      expect(find.text('No voice recorded', findRichText: true), findsOneWidget);
    });

    testWidgets('a voice is a link to them, apart from the character',
        (tester) async {
      await open(tester);

      await tester.tapOnText(find.textRange.ofSubstring('Aoi Yuki'));
      await tester.pumpAndSettle();
      expect(opened, ['artist 2']);

      await tester.tap(find.text('Madoka Kaname'));
      await tester.pumpAndSettle();
      expect(opened, ['artist 2', 'artist 7']);
    });

    testWidgets('a heading word narrows the row, and a second click undoes it',
        (tester) async {
      await open(tester);
      final characters = find.byKey(const Key('people-characters'));
      final artists = find.byKey(const Key('people-artists'));

      await tester.tap(characters);
      await tester.pumpAndSettle();
      expect(cardNames(tester), ['Madoka Kaname', 'Homura Akemi']);

      // Straight to the other one, without going back through everyone.
      await tester.tap(artists);
      await tester.pumpAndSettle();
      expect(cardNames(tester), ['Kalafina']);

      await tester.tap(artists);
      await tester.pumpAndSettle();
      expect(cardNames(tester),
          ['Kalafina', 'Madoka Kaname', 'Homura Akemi']);
    });

    testWidgets('the word in force is coloured, and only that one',
        (tester) async {
      await open(tester);
      final primary =
          Theme.of(tester.element(find.text('Artists'))).colorScheme.primary;
      Color? colourOf(String word) =>
          tester.widget<Text>(find.text(word)).style?.color;

      expect(colourOf('Characters'), isNot(primary));
      await tester.tap(find.byKey(const Key('people-characters')));
      await tester.pumpAndSettle();

      expect(colourOf('Characters'), primary);
      expect(colourOf('Artists'), isNot(primary));
    });

    testWidgets('with only artists, the heading is a plain "Artists"',
        (tester) async {
      await open(tester, peopleRows: artistsOnly, characterRows: const []);

      expect(find.text('Artists'), findsOneWidget);
      expect(find.text('Characters'), findsNothing);
      expect(find.byKey(const Key('people-artists')), findsNothing);
    });

    testWidgets('with only characters, the heading is a plain "Characters"',
        (tester) async {
      await open(
        tester,
        peopleRows: [for (final p in people) if (p.isCharacter) p],
      );

      expect(find.text('Characters'), findsOneWidget);
      expect(find.text('Artists'), findsNothing);
      expect(find.byKey(const Key('people-characters')), findsNothing);
    });

    testWidgets('list its albums', (tester) async {
      await open(tester);

      expect(find.text('Albums'), findsOneWidget);
      expect(find.text('Soundtrack'), findsOneWidget);
    });

    testWidgets('open what is tapped', (tester) async {
      await open(tester);

      // Each scrolled to first: the rows and a header are taller than a window.
      for (final text in ['Homura Akemi', 'Soundtrack', '9 tracks']) {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      expect(opened, ['artist 8', 'album 3', 'artist 5']);
    });

    testWidgets('are left out when there is nothing to put in them',
        (tester) async {
      await open(
        tester,
        characterRows: const [],
        peopleRows: const [],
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

      final peopleRow = tester.getTopLeft(find.text('Characters')).dy;
      final albumRow = tester.getTopLeft(find.text('Albums')).dy;
      final songs = tester.getTopLeft(find.text('All tracks')).dy;
      expect(peopleRow, lessThan(albumRow));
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

  group('chapters', () {
    const acts = [
      PartRow(id: 1, copyrightId: 40, name: 'Act I', kind: 'act'),
      PartRow(id: 2, copyrightId: 40, name: 'Act II', kind: 'act', sortOrder: 1),
    ];
    const placed = [
      PartTrackRow(partId: 1, trackId: 2, role: 'opening'),
      PartTrackRow(partId: 2, trackId: 1),
    ];
    // The rows above are left out, so the songs are on screen.
    Future<void> chaptered(WidgetTester tester) => open(
          tester,
          partRows: acts,
          memberRows: placed,
          characterRows: const [],
          peopleRows: const [],
          albumRows: const [],
        );
    final sort = find.byTooltip('Sort tracks');
    final views = find.byKey(const Key('track-view'));

    testWidgets('without parts there is only the list, and nothing to switch',
        (tester) async {
      await open(tester);

      expect(views, findsNothing);
      expect(sort, findsOneWidget);
      expect(find.text(notPlacedTitle), findsNothing);
    });

    testWidgets('with parts, its songs are under them in their order, saying '
        'what each is, and the rest last', (tester) async {
      await chaptered(tester);

      expect(views, findsOneWidget);
      expect(sort, findsNothing, reason: 'chapters keep their own order');
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Act I'), lessThan(top('Track 2')));
      expect(top('Track 2'), lessThan(top('Act II')));
      expect(top('Act II'), lessThan(top('Track 1')));
      expect(top('Track 1'), lessThan(top(notPlacedTitle)));
      expect(top(notPlacedTitle), lessThan(top('Track 3')));
      expect(find.text('Opening'), findsOneWidget);
      expect(find.textContaining('Act · 1 track'), findsNWidgets(2));
    });

    testWidgets('what is queued is the list as the chapters lay it out',
        (tester) async {
      await chaptered(tester);

      final list = tester.widget<TrackList>(find.byType(TrackList));
      expect([for (final t in list.tracks) t.id], [2, 1, 3]);
      expect(list.roles, ['Opening', null, null]);
      expect(list.groupByAlbum, isFalse);
    });

    testWidgets('the switch goes to the plain list and back', (tester) async {
      await chaptered(tester);

      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(find.text('Act I'), findsNothing);
      expect(sort, findsOneWidget);

      await tester.tap(find.text('Chapters'));
      await tester.pumpAndSettle();
      expect(find.text('Act I'), findsOneWidget);
    });
  });

  group('versions', () {
    const groups = [
      VersionGroupRow(id: 7, name: 'First song'),
      VersionGroupRow(id: 8, name: 'Second song'),
    ];
    const members = [
      VersionMemberRow(groupId: 7, trackId: 1),
      VersionMemberRow(groupId: 7, trackId: 3, variant: 'Music Box', sortOrder: 1),
      VersionMemberRow(groupId: 8, trackId: 4, variant: 'Music Box'),
      VersionMemberRow(groupId: 8, trackId: 2, sortOrder: 1),
      // From outside the franchise: on its own page, not here.
      VersionMemberRow(groupId: 8, trackId: 99, variant: 'Remix', sortOrder: 2),
    ];
    Future<void> versioned(WidgetTester tester) async {
      await open(
        tester,
        songs: 5,
        versionGroups: groups,
        versionMembers: members,
        characterRows: const [],
        peopleRows: const [],
        albumRows: const [],
      );
      await tester.tap(find.text('Versions'));
      await tester.pumpAndSettle();
    }

    testWidgets('a line per song, its versions beside it and the original '
        'first; the songs keep their order, which is what plays', (tester) async {
      await versioned(tester);

      final list = tester.widget<TrackList>(find.byType(TrackList));
      expect([for (final t in list.tracks) t.id], [1, 2, 3, 4, 5]);
      expect(list.versionRows!.rows, [
        [0, 2],
        [1, 3],
        [4],
      ]);
      expect(list.roles, [null, null, 'Music Box', 'Music Box', null]);
      expect(find.byTooltip('Sort tracks'), findsNothing);
      expect(find.byType(VersionLine), findsNWidgets(2));

      // Side by side, with room for both.
      double left(String text) => tester.getTopLeft(find.text(text)).dx;
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Track 1'), top('Track 3'));
      expect(left('Track 1'), lessThan(left('Track 3')));
      expect(top('Track 1'), lessThan(top('Track 2')));
      expect(top('Track 2'), top('Track 4'));
      expect(find.text('Music Box'), findsNWidgets(2));
      expect(find.text('Track 99'), findsNothing);
    });

    testWidgets('Play plays everything; its chevron plays one version', (tester) async {
      await versioned(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Play'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.played.last, [1, 2, 3, 4, 5]);

      await tester.tap(find.byKey(const Key('play-version')));
      await tester.pumpAndSettle();
      expect(find.text('The originals'), findsOneWidget);
      await tester.tap(find.text('Every Music Box version'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.played.last, [3, 4]);
    });

    testWidgets('without versions there is no Versions to switch to, and no '
        'chevron', (tester) async {
      await open(tester);

      expect(find.text('Versions'), findsNothing);
      expect(find.byKey(const Key('play-version')), findsNothing);
    });
  });

  group('threads', () {
    const groups = [
      VersionGroupRow(id: 9, name: 'Une vie à …', kind: threadKind),
    ];
    const members = [
      VersionMemberRow(groupId: 9, trackId: 3, variant: 'I'),
      VersionMemberRow(groupId: 9, trackId: 1, variant: 'II', sortOrder: 1),
    ];

    testWidgets('each thread with its songs in its order, then the rest', (tester) async {
      await open(
        tester,
        versionGroups: groups,
        versionMembers: members,
        characterRows: const [],
        peopleRows: const [],
        albumRows: const [],
      );
      expect(find.text('Versions'), findsNothing, reason: 'a thread is not versions');
      await tester.tap(find.text('Threads'));
      await tester.pumpAndSettle();

      final list = tester.widget<TrackList>(find.byType(TrackList));
      expect([for (final t in list.tracks) t.id], [3, 1, 2]);
      expect(list.roles, ['I', 'II', null]);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Une vie à …'), lessThan(top('Track 3')));
      expect(top('Track 1'), lessThan(top(noThreadTitle)));
      expect(top(noThreadTitle), lessThan(top('Track 2')));

      await tester.tap(find.widgetWithText(FilledButton, 'Play'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.played.last, [3, 1, 2], reason: 'the threads in their order');
    });
  });

  group('path', () {
    Future<void> onPath(
      WidgetTester tester,
      List<PartRow> parts,
      List<PartTrackRow> members, {
      int songs = 3,
      double width = 1100,
    }) async {
      await open(
        tester,
        partRows: parts,
        memberRows: members,
        songs: songs,
        width: width,
        characterRows: const [],
        peopleRows: const [],
        albumRows: const [],
      );
      await tester.tap(find.byTooltip(
        width < 800
            ? 'Path: Along its climb or descent, its forks and side paths'
            : 'Along its climb or descent, its forks and side paths',
      ));
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;
    double left(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dx;

    const climb = [
      PartRow(id: 1, copyrightId: 40, name: 'Prologue', height: 0),
      PartRow(id: 2, copyrightId: 40, name: 'Forsaken City', kind: 'chapter', height: 1),
      PartRow(id: 3, copyrightId: 40, name: 'Old Site', kind: 'chapter', height: 2),
    ];
    const climbed = [
      PartTrackRow(partId: 1, trackId: 3),
      PartTrackRow(partId: 2, trackId: 1, role: 'area'),
      PartTrackRow(partId: 3, trackId: 2),
    ];

    testWidgets('only parts with a height make a Path', (tester) async {
      await open(
        tester,
        partRows: const [PartRow(id: 1, copyrightId: 40, name: 'Act I')],
        memberRows: const [PartTrackRow(partId: 1, trackId: 1)],
      );
      expect(find.text('Chapters'), findsOneWidget);
      expect(find.text('Path'), findsNothing);
    });

    testWidgets('a climb is drawn summit first, its start at the bottom, and '
        'played from the start', (tester) async {
      await onPath(tester, climb, climbed, songs: 4);

      expect(find.text('The climb'), findsOneWidget);
      expect(find.textContaining('Climbs · 3 stops · 3 tracks'), findsOneWidget);
      expect(top(tester, 'Old Site'), lessThan(top(tester, 'Forsaken City')));
      expect(top(tester, 'Forsaken City'), lessThan(top(tester, 'Prologue')));
      expect(top(tester, 'Prologue'), lessThan(top(tester, notOnPathTitle)));
      expect(top(tester, notOnPathTitle), lessThan(top(tester, 'Track 4')));
      expect(find.text('Area'), findsOneWidget, reason: 'roles as on Chapters');

      await tester.tap(find.widgetWithText(FilledButton, 'Play'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.played.last, [3, 1, 2, 4]);
    });

    testWidgets("a stop's name plays from it", (tester) async {
      await onPath(tester, climb, climbed);

      await tester.tap(find.text('Forsaken City'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.played.last, [3, 1, 2]);
      expect(_RecordingPlayer.startedAt.last, 1);

      await tester.tap(find.text('Track 2'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.startedAt.last, 2, reason: 'a song plays from where it is in travel');
    });

    const descent = [
      PartRow(id: 1, copyrightId: 40, name: 'The Breach', kind: 'hub', height: 0),
      PartRow(id: 2, copyrightId: 40, name: 'Keep', kind: 'chamber', height: -1),
      PartRow(id: 3, copyrightId: 40, name: 'Oubliette', kind: 'secret floor', height: -1.5, branchOf: 2),
      PartRow(id: 4, copyrightId: 40, name: 'Village', height: -2, sortOrder: 1),
      PartRow(id: 5, copyrightId: 40, name: 'Shrine', height: -2, sortOrder: 2),
    ];
    const descended = [
      PartTrackRow(partId: 1, trackId: 1),
      PartTrackRow(partId: 2, trackId: 2),
      PartTrackRow(partId: 3, trackId: 3),
      PartTrackRow(partId: 4, trackId: 4),
      PartTrackRow(partId: 5, trackId: 5),
    ];

    testWidgets('a descent reads down, its side branch set off the rail, its '
        'fork side by side', (tester) async {
      await onPath(tester, descent, descended, songs: 5);

      expect(find.text('The descent'), findsOneWidget);
      expect(top(tester, 'The Breach'), lessThan(top(tester, 'Keep')));
      expect(top(tester, 'Keep'), lessThan(top(tester, 'Oubliette')));
      expect(top(tester, 'Oubliette'), lessThan(top(tester, 'Village')));
      expect(find.textContaining('Secret floor · off Keep'), findsOneWidget);
      expect(left(tester, 'Oubliette'), greaterThan(left(tester, 'Keep')), reason: 'a lane of its own');
      expect(top(tester, 'Village'), top(tester, 'Shrine'));
      expect(left(tester, 'Village'), lessThan(left(tester, 'Shrine')));
      expect(find.textContaining('or · 1 track'), findsNWidgets(2));
      expect(find.text(notOnPathTitle), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Play'));
      await tester.pumpAndSettle();
      expect(_RecordingPlayer.played.last, [1, 2, 3, 4, 5]);
    });

    testWidgets('a fork too wide for the window stacks its stops', (tester) async {
      await onPath(tester, descent, descended, songs: 5, width: 600);

      expect(top(tester, 'Village'), lessThan(top(tester, 'Shrine')));
      expect(left(tester, 'Village'), left(tester, 'Shrine'));
      expect(tester.takeException(), isNull);
      expect(find.text('Chapters'), findsNothing, reason: 'the switch is icons only here');
    });

    testWidgets('what is queued is the trail in travel order, on its own layout', (tester) async {
      await onPath(tester, climb, climbed);
      final list = tester.widget<TrackList>(find.byType(TrackList));
      expect(list.path, isNotNull);
      expect(list.headings, isNull);
      expect([for (final t in list.tracks) t.id], [3, 1, 2]);
    });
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

/// Remembers what it was asked to play.
class _RecordingPlayer extends IdlePlayer {
  _RecordingPlayer(super.db);

  static final played = <List<int>>[];

  /// Where in each of [played] it started.
  static final startedAt = <int>[];

  @override
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
  }) async {
    played.add(trackIds);
    startedAt.add(startIndex);
  }
}
