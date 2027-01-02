import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/domain/models/versions.dart';
import 'package:marmelade/features/library/album_detail_view.dart';
import 'package:marmelade/widgets/track_list.dart';

import '../support/silent_player.dart';

/// An album with instrumentals of some of its songs -- Arcadia, say -- shows
/// each beside its song, with nothing to switch; Play still plays the album
/// as it runs, and its chevron plays one version.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  const album = AlbumCard(
    id: 3,
    title: 'Arcadia',
    artistName: 'atoroeato',
    artistId: 5,
    trackCount: 5,
    imagePath: null,
  );

  TrackRow song(int id, String title) => TrackRow(
        id: id,
        title: title,
        credits: const [TrackCreditRef(artistId: 5, name: 'atoroeato', role: 'mainArtist')],
        durationMs: 200000,
        albumId: 3,
        albumTitle: 'Arcadia',
        trackNo: id,
      );

  final tracks = [
    song(1, 'Orgen'),
    song(2, 'E-yela-te'),
    song(3, 'Lyre'),
    song(4, 'Orgen Instrumental'),
    song(5, 'E-yela-te Instrumental'),
  ];

  Future<void> open(
    WidgetTester tester, {
    List<VersionGroupRow> groups = const [],
    List<VersionMemberRow> members = const [],
  }) async {
    _Recorder.played.clear();
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => _Recorder(db)),
          taggedProvider.overrideWith((ref) => Stream.value(const <TagCard>[])),
          tagCategoriesProvider
              .overrideWith((ref) => Stream.value(const <TagCategoryRow>[])),
          attachedTagsProvider
              .overrideWith((ref, key) => Stream.value(const <AttachedTag>[])),
          albumDetailProvider(3).overrideWith((ref) async => album),
          albumTracksProvider(3).overrideWith((ref) => Stream.value(tracks)),
          albumCopyrightsProvider
              .overrideWith((ref, id) => Stream.value(const <CopyrightRef>[])),
          albumVersionsProvider(3).overrideWith((ref) => Stream.value((groups, members))),
          versionLooksProvider.overrideWith(
            (ref) => Stream.value(const <String, VersionLook>{}),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AlbumDetailView(albumId: 3, onOpenArtist: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const groups = [
    VersionGroupRow(id: 1, name: 'Orgen'),
    VersionGroupRow(id: 2, name: 'E-yela-te'),
  ];
  const members = [
    VersionMemberRow(groupId: 1, trackId: 1),
    VersionMemberRow(groupId: 1, trackId: 4, variant: 'Instrumental', sortOrder: 1),
    VersionMemberRow(groupId: 2, trackId: 2),
    VersionMemberRow(groupId: 2, trackId: 5, variant: 'Instrumental', sortOrder: 1),
  ];

  testWidgets('each instrumental beside its song, with nothing to switch', (tester) async {
    await open(tester, groups: groups, members: members);

    expect(find.byType(VersionLine), findsNWidgets(2));
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Orgen'), top('Orgen Instrumental'));
    expect(top('E-yela-te'), top('E-yela-te Instrumental'));
    expect(top('Orgen'), lessThan(top('E-yela-te')));
    expect(top('E-yela-te'), lessThan(top('Lyre')));
    expect(find.byKey(const Key('track-view')), findsNothing);
  });

  testWidgets('Play plays the album as it runs; the chevron, one version', (tester) async {
    await open(tester, groups: groups, members: members);

    await tester.tap(find.widgetWithText(FilledButton, 'Play'));
    await tester.pumpAndSettle();
    expect(_Recorder.played.last, [1, 2, 3, 4, 5]);

    await tester.tap(find.byKey(const Key('play-version')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every Instrumental version'));
    await tester.pumpAndSettle();
    expect(_Recorder.played.last, [4, 5]);

    await tester.tap(find.byKey(const Key('play-version')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The originals'));
    await tester.pumpAndSettle();
    expect(_Recorder.played.last, [1, 2, 3], reason: 'a song with no versions is an original');
  });

  testWidgets('an album without versions is the plain list, Play plain too', (tester) async {
    await open(tester);

    expect(find.byType(VersionLine), findsNothing);
    expect(tester.widget<TrackList>(find.byType(TrackList)).versionRows, isNull);
    expect(find.byKey(const Key('play-version')), findsNothing);
  });
}

class _Recorder extends IdlePlayer {
  _Recorder(super.db);

  static final played = <List<int>>[];

  @override
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) async {
    played.add(trackIds);
  }
}
