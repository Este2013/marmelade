import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/domain/models/versions.dart';
import 'package:marmelade/widgets/track_list.dart';

import '../support/silent_player.dart';

/// A song and its versions share one line of a [TrackList] while there is
/// room, and fold into squares beside the original when there is not.
void main() {
  late MarmeladeDatabase db;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() => db.close());

  TrackRow song(int id, String title) => TrackRow(
        id: id,
        title: title,
        credits: const [TrackCreditRef(artistId: 9, name: 'Kubbi', role: 'mainArtist')],
        durationMs: 180000,
      );

  final tracks = [
    song(1, 'Pikselhjerte'),
    song(2, 'Pikselhjerte (Music Box)'),
    song(3, 'Pikselhjerte (Instrumental)'),
    song(4, 'Jingle'),
  ];
  const groups = [VersionGroupRow(id: 1, name: 'Pikselhjerte')];
  const members = [
    VersionMemberRow(groupId: 1, trackId: 1),
    VersionMemberRow(groupId: 1, trackId: 2, variant: 'Music Box', sortOrder: 1),
    VersionMemberRow(groupId: 1, trackId: 3, variant: 'Instrumental', sortOrder: 2),
  ];
  final layout = layOutVersions(tracks: tracks, groups: groups, members: members);

  Future<void> show(
    WidgetTester tester, {
    required double width,
    Map<String, VersionLook> looks = const {},
  }) async {
    _Recorder.played.clear();
    await tester.binding.setSurfaceSize(const Size(1200, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          playbackEngineProvider.overrideWithValue(SilentEngine()),
          playerProvider.overrideWith(() => _Recorder(db)),
          versionLooksProvider.overrideWith((ref) => Stream.value(looks)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: 400,
                child: TrackList(
                  tracks: tracks,
                  versionRows: layout,
                  versionLooks: looks,
                  showArtwork: false,
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('with room, the line is shared equally, the original first', (tester) async {
    await show(tester, width: 1000);

    expect(find.byType(VersionSquare), findsNothing);
    final original = tester.getRect(find.text('Pikselhjerte'));
    final box = tester.getRect(find.text('Pikselhjerte (Music Box)'));
    final instrumental = tester.getRect(find.text('Pikselhjerte (Instrumental)'));
    expect(original.top, box.top);
    expect(box.top, instrumental.top);
    expect(original.left, lessThan(box.left));
    expect(box.left, lessThan(instrumental.left));
    expect(box.left - original.left, closeTo(instrumental.left - box.left, 1));
    expect(tester.getRect(find.text('Jingle')).top, greaterThan(original.top),
        reason: 'a song with no versions has its line to itself');
  });

  testWidgets('without, the versions fold into squares and the original keeps '
      'its room', (tester) async {
    await show(tester, width: 500);

    expect(find.byType(VersionSquare), findsNWidgets(2));
    expect(find.text('Pikselhjerte (Music Box)'), findsNothing);
    expect(find.text('MB'), findsOneWidget, reason: 'initials with no look chosen');
    expect(find.text('I'), findsOneWidget);
    expect(find.byTooltip('Music Box: Pikselhjerte (Music Box)'), findsOneWidget);
    expect(
      tester.getSize(find.ancestor(of: find.text('Pikselhjerte'), matching: find.byType(TrackTile))).width,
      greaterThanOrEqualTo(VersionLine.minOriginal),
    );
  });

  testWidgets('narrower still, what does not fit is one square away', (tester) async {
    await show(tester, width: 380);

    expect(find.byType(VersionSquare), findsNothing);
    expect(find.text('+2'), findsOneWidget);
    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Instrumental: Pikselhjerte (Instrumental)'));
    await tester.pumpAndSettle();
    expect('${_Recorder.played.last}', '([1, 2, 3, 4], 2)');
  });

  testWidgets('a square shows its look, and plays the list from itself', (tester) async {
    await show(tester, width: 500, looks: const {
      'music box': VersionLook(icon: 'music_box'),
    });

    expect(find.byIcon(Icons.toys_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.toys_outlined));
    await tester.pumpAndSettle();
    expect('${_Recorder.played.last}', '([1, 2, 3, 4], 1)', reason: 'the page order, from the music box');
  });

  testWidgets("a version's menu chooses how it looks, once for every song", (tester) async {
    await show(tester, width: 500);

    await tester.tap(find.text('MB'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('How "Music Box" looks when folded'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('look-music_box')));
    await tester.pumpAndSettle();

    final row = await db.select(db.versionLooks).getSingle();
    expect((row.labelKey, row.label, row.icon, row.picture), ('music box', 'Music Box', 'music_box', null));
  });
}

/// Remembers what it was asked to play, and from where.
class _Recorder extends IdlePlayer {
  _Recorder(super.db);

  static final played = <(List<int>, int)>[];

  @override
  Future<void> playAll(
    List<int> trackIds, {
    int startIndex = 0,
    QueueSource source = QueueSource.user,
    int? sourceRefId,
    bool shuffled = false,
  }) async {
    played.add((trackIds, startIndex));
  }
}
