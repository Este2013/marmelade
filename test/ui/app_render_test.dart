import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'dart:ui' show ImageByteFormat;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/domain/models/versions.dart';
import 'package:marmelade/core/logging/app_log.dart';
import 'package:marmelade/core/os/platform_support.dart' show debugTouch;
import 'package:marmelade/data/repositories/empty_albums_repository.dart';
import 'package:marmelade/data/repositories/library_warnings.dart';
import 'package:marmelade/data/repositories/missing_files_repository.dart';
import 'package:marmelade/app/shell.dart';
import 'package:marmelade/app/window_chrome.dart';
import 'package:marmelade/features/player/now_playing_view.dart';
import 'package:marmelade/widgets/spectrum_bars.dart';
import 'package:marmelade/widgets/expandable_artwork.dart';
import 'package:marmelade/app/theme/app_theme.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/copyright_repository.dart'
    show CopyrightEdit;
import 'package:marmelade/data/repositories/edit_repository.dart' show LinkRow;
import 'package:marmelade/features/edit/copyright_editor_view.dart'
    show CopyrightEditorChrome, CopyrightEditorView;
import 'package:marmelade/features/library/copyright_detail_view.dart'
    show CopyrightDetailChrome, CopyrightDetailView;
import 'package:marmelade/features/library/copyrights_view.dart'
    show CopyrightsToolbar, CopyrightsView;
import 'package:marmelade/data/repositories/library_repository.dart';
import 'package:marmelade/data/repositories/playlist_repository.dart'
    show PlaylistInclusion;
import 'package:marmelade/data/repositories/queue_repository.dart';
import 'package:marmelade/data/repositories/review_repository.dart';
import 'package:marmelade/data/repositories/search_repository.dart';
import 'package:marmelade/features/edit/album_editor_view.dart';
import 'package:marmelade/features/library/album_detail_view.dart';
import 'package:marmelade/features/library/albums_view.dart' show AlbumsToolbar;
import 'package:marmelade/features/library/artist_detail_view.dart'
    show ArtistDetailChrome, ArtistDetailView;
import 'package:marmelade/features/library/artists_view.dart'
    show ArtistsToolbar;
import 'package:marmelade/features/library/songs_view.dart' show SongsToolbar;
import 'package:marmelade/features/player/player_bar.dart';
import 'package:marmelade/features/playlists/playlists_view.dart'
    show PlaylistsToolbar;
import 'package:marmelade/features/edit/link_icon_button.dart';
import 'package:marmelade/features/search/search_view.dart';
import 'package:marmelade/features/tags/tag_line.dart' show TagLine;
import 'package:marmelade/features/tags/tags_view.dart' show TagsToolbar;
import 'package:marmelade/widgets/title_with_actions.dart';
import 'package:marmelade/data/repositories/tag_repository.dart';
import 'package:marmelade/domain/models/home_views.dart';
import 'package:marmelade/domain/models/copyright_parts.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/l10n/tr.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/audio/playback_engine.dart';
import 'package:marmelade/services/audio/player_controller.dart';
import 'package:marmelade/services/control/control_service.dart' show changeEventsProvider, pendingChangeCountProvider;
import 'package:marmelade/widgets/collapsing_header.dart';
import 'package:marmelade/widgets/artwork.dart';
import 'package:window_manager/window_manager.dart';
import 'package:marmelade/widgets/track_list.dart';
import 'package:path/path.dart' as p;

import '../support/phone_screen.dart';

/// Renders the real app shell and checks it builds, lays out and paints.
///
/// The list providers are overridden with fixed data rather than backed by a
/// database. That is the right shape for a widget test - the repositories have
/// their own coverage - and it sidesteps a real incompatibility: cancelling a
/// drift query stream schedules a cleanup timer that the test binding's fake
/// clock never drains, tripping the "a Timer is still pending" invariant no
/// matter how many frames are pumped.
///
/// Set MARMELADE_UI_SHOTS to a directory to keep the rendered PNGs. That is
/// the only way to actually look at this UI from a headless environment: the
/// Windows engine composites through ANGLE, and every OS-level capture of the
/// real window comes back blank - including for a trivial app that cannot fail.

/// A playback engine that does nothing, so the UI runs without an audio device.
class _SilentEngine implements PlaybackEngine {
  @override
  bool get isInitialized => true;
  @override
  Object? get lastError => null;
  @override
  PlaybackStatus get status => PlaybackStatus.idle;
  @override
  String? get loadedPath => null;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => Duration.zero;
  @override
  double get volume => 0.7;
  @override
  double get speed => 1;
  @override
  EqualizerSettings get equalizer => EqualizerSettings.flat;
  @override
  bool get spectrumEnabled => false;
  @override
  AudioOutputDevice? get currentOutputDevice => null;
  @override
  Stream<void> get onCompleted => const Stream.empty();

  @override
  Future<void> initialize() async {}
  @override
  Future<void> shutdown() async {}
  @override
  Future<Duration> load(String filePath, {AudioLoadMode? mode}) async =>
      Duration.zero;
  @override
  Future<void> play() async {}
  @override
  void pause() {}
  @override
  Future<void> stop() async {}
  @override
  void seek(Duration position) {}
  @override
  void setVolume(double value) {}
  @override
  void fadeVolume(double value, Duration duration) {}
  @override
  void setSpeed(double value) {}
  @override
  void setGainOffset(double db) {}
  @override
  List<AudioOutputDevice> outputDevices() => const [];
  @override
  Future<void> setOutputDevice(AudioOutputDevice? device) async {}
  @override
  void setEqualizer(EqualizerSettings settings) {}
  @override
  void setSpectrumEnabled(bool enabled) {}
  @override
  SpectrumFrame? readSpectrum() => null;
}

/// A player stuck in its idle state, so the UI renders without storage.
class _IdlePlayer extends PlayerController {
  _IdlePlayer(MarmeladeDatabase db)
      : super(
          engine: _SilentEngine(),
          queueRepository: QueueRepository(db),
          libraryRepository: LibraryRepository(db),
          db: db,
        );

  @override
  PlayerSnapshot build() => const PlayerSnapshot();
}

/// A player with a track loaded and a queue behind it.
///
/// The now-playing view is mostly empty states until something is playing, so
/// an idle player would not exercise the part worth testing.
class _PlayingPlayer extends PlayerController {
  _PlayingPlayer(MarmeladeDatabase db)
      : super(
          engine: _SilentEngine(),
          queueRepository: QueueRepository(db),
          libraryRepository: LibraryRepository(db),
          db: db,
        );

  @override
  PlayerSnapshot build() => _playing;
}

/// A player with a long queue, positioned wherever the test asks.
///
/// For the opening scroll offset, which only matters once the queue is longer
/// than the panel.
class _LongQueuePlayer extends PlayerController {
  _LongQueuePlayer(MarmeladeDatabase db, this.index, this.length)
      : super(
          engine: _SilentEngine(),
          queueRepository: QueueRepository(db),
          libraryRepository: LibraryRepository(db),
          db: db,
        );

  final int index;
  final int length;

  @override
  PlayerSnapshot build() => PlayerSnapshot(
        status: PlaybackStatus.playing,
        currentIndex: index,
        duration: const Duration(minutes: 3),
        queue: [
          for (var i = 0; i < length; i++)
            QueueEntry(
              itemId: i + 1,
              trackId: i + 1,
              position: (i + 1) * 1000,
              title: 'Track ${i + 1}',
              artistLine: 'Someone',
              durationMs: 180000,
              source: 'album',
            ),
        ],
        current: _playing.current,
      );

  /// Moves to another row, the way finishing a track or pressing skip does.
  void moveTo(int next) => state = state.copyWith(currentIndex: next);
}

/// Something queued, nothing loaded. The "ready to play" state.
class _QueuedPlayer extends PlayerController {
  _QueuedPlayer(MarmeladeDatabase db)
      : super(
          engine: _SilentEngine(),
          queueRepository: QueueRepository(db),
          libraryRepository: LibraryRepository(db),
          db: db,
        );

  @override
  PlayerSnapshot build() => const PlayerSnapshot(queue: _queue);
}

/// A player that starts with nothing and can be handed a track mid-test.
///
/// This is how the player bar's reveal is actually triggered in the app: the
/// same notifier's state changes underneath it. Swapping the whole notifier
/// out is not a path that ever happens.
class _StageablePlayer extends PlayerController {
  _StageablePlayer(MarmeladeDatabase db)
      : super(
          engine: _SilentEngine(),
          queueRepository: QueueRepository(db),
          libraryRepository: LibraryRepository(db),
          db: db,
        );

  @override
  PlayerSnapshot build() => const PlayerSnapshot();

  void stageTrack() => state = _playing;
}

const _playing = PlayerSnapshot(
  status: PlaybackStatus.playing,
  currentIndex: 0,
  duration: Duration(minutes: 3, seconds: 22),
  queue: _queue,
  // Points at the collaboration fixture on purpose, so the credits actually
  // resolve to two artists instead of falling back to the pre-joined line the
  // player snapshot carries.
  current: PlayableTrack(
    trackId: 4,
    filePath: 'C:/nowhere/cross-separator.flac',
    title: 'Cross Separator',
    artistLine: 'Camellia x Nanahira',
    durationMs: 202000,
    albumId: 2,
    albumTitle: 'Comic and Cosmic',
  ),
);

const _queue = [
  QueueEntry(
    itemId: 1,
    trackId: 4,
    position: 1000,
    title: 'Cross Separator',
    artistLine: 'Camellia x Nanahira',
    durationMs: 202000,
    source: 'album',
    albumTitle: 'Comic and Cosmic',
  ),
  QueueEntry(
    itemId: 2,
    trackId: 11,
    position: 2000,
    title: 'Kanraku',
    artistLine: 'PinocchioP',
    durationMs: 200000,
    source: 'album',
    albumTitle: 'Antenna',
  ),
];

/// A home page with one of everything the brief asks a section to be: a grid
/// holding a nesting group, and a list that has to cut itself off at ten.
final _homeSections = <HomeSectionView>[
  HomeSectionView(
    id: 1,
    title: 'Pinned',
    layout: HomeLayout.grid,
    source: HomeSectionSource.curated,
    items: [
      const HomeItemView(
        id: 1,
        kind: HomeItemKind.album,
        title: 'Antenna',
        subtitle: 'PinocchioP',
        refId: 1,
      ),
      const HomeItemView(
        id: 2,
        kind: HomeItemKind.artist,
        title: 'Camellia',
        subtitle: '12 tracks',
        refId: 2,
      ),
      const HomeItemView(
        id: 3,
        kind: HomeItemKind.collection,
        title: 'Soundtracks',
        subtitle: '2 items',
        children: [
          HomeItemView(
            id: 4,
            kind: HomeItemKind.album,
            title: 'Rain World',
            refId: 5,
          ),
          HomeItemView(
            id: 5,
            kind: HomeItemKind.album,
            title: 'Comic and Cosmic',
            refId: 2,
          ),
        ],
      ),
      const HomeItemView(
        id: 6,
        kind: HomeItemKind.query,
        title: 'Recent hardcore',
        subtitle: 'tag:hardcore added:<30d',
        query: 'tag:hardcore added:<30d',
      ),
    ],
  ),
  HomeSectionView(
    id: 2,
    title: 'Recently played',
    layout: HomeLayout.list,
    source: HomeSectionSource.recentlyPlayed,
    items: [
      for (var i = 0; i < 12; i++)
        HomeItemView(
          id: -(i + 1),
          kind: HomeItemKind.track,
          title: 'Played $i',
          subtitle: 'PinocchioP',
          refId: i + 1,
        ),
    ],
  ),
];

/// Two parked credits: one with a split to offer, one without.
const _pending = [
  PendingCreditGroup(
    rawCredit: 'Koiflower,Bangler',
    pendingIds: [1],
    trackIds: [10, 11],
    reason: 'separator "," also occurs inside real names',
    confidence: 0.4,
    whole: [CreditOption(creditedAs: 'Koiflower,Bangler', role: 'main')],
    parts: [
      CreditOption(creditedAs: 'Koiflower', role: 'main'),
      CreditOption(creditedAs: 'Bangler', role: 'main'),
    ],
    sampleTitles: ['Feel Right'],
  ),
  PendingCreditGroup(
    rawCredit: 'Earth, Wind and Fire',
    pendingIds: [2],
    trackIds: [12],
    reason: 'the whole string recurs on its own',
    confidence: 0.4,
    whole: [CreditOption(creditedAs: 'Earth, Wind and Fire', role: 'main')],
    parts: [],
    sampleTitles: ['September'],
  ),
];

// ---------------------------------------------------------------- fixtures

const _antenna = AlbumCard(
  id: 1,
  title: 'Antenna',
  artistName: 'PinocchioP',
  artistId: 1,
  trackCount: 2,
  imagePath: null,
  releaseYear: 2023,
  totalDurationMs: 402000,
);

/// A release filed under its native title, with a romanization written down
/// so it can be found under that too.
const _weatherStation = AlbumCard(
  id: 7,
  title: 'ウェザーステーション',
  artistName: 'PinocchioP',
  artistId: 1,
  trackCount: 1,
  imagePath: null,
  aliases: ['Weather Station'],
);

const _comic = AlbumCard(
  id: 2,
  title: 'Comic and Cosmic',
  artistName: 'PinocchioP',
  artistId: 1,
  trackCount: 2,
  imagePath: null,
  releaseYear: 2020,
  totalDurationMs: 404000,
);

const _pinocchioCredit = TrackCreditRef(
  artistId: 1,
  name: 'PinocchioP',
  role: 'mainArtist',
);

/// A collaboration, so the credits UI has two separate links to render.
const _crossSeparator = TrackRow(
  id: 4,
  title: 'Cross Separator',
  credits: [
    TrackCreditRef(artistId: 2, name: 'Camellia', role: 'mainArtist'),
    TrackCreditRef(artistId: 3, name: 'Nanahira', role: 'mainArtist'),
  ],
  durationMs: 202000,
  albumId: 2,
  albumTitle: 'Comic and Cosmic',
  trackNo: 2,
);

const _antennaTracks = [
  TrackRow(
    id: 1,
    title: 'Tokyo Mannequin',
    credits: [_pinocchioCredit],
    durationMs: 201000,
    albumId: 1,
    albumTitle: 'Antenna',
    trackNo: 1,
  ),
  TrackRow(
    id: 2,
    title: 'Motivation is Dead',
    credits: [_pinocchioCredit],
    durationMs: 202000,
    albumId: 1,
    albumTitle: 'Antenna',
    trackNo: 2,
    lossless: true,
  ),
];

const _allTracks = [..._antennaTracks, _crossSeparator];

const _artists = [
  ArtistCard(
    id: 1,
    name: 'PinocchioP',
    kind: 'person',
    trackCount: 3,
    albumCount: 2,
    aliases: ['ピノキオピー'],
  ),
  ArtistCard(
    id: 2,
    name: 'Camellia',
    kind: 'person',
    trackCount: 1,
    albumCount: 1,
  ),
  ArtistCard(
    id: 4,
    name: 'Earth, Wind & Fire',
    kind: 'group',
    trackCount: 5,
    albumCount: 1,
    memberCount: 3,
  ),
];

/// A search that found something of every kind, with more behind each heading.
const _searchResults = SearchResults(
  query: 'camellia',
  artists: [
    ArtistCard(
      id: 2,
      name: 'Camellia',
      kind: 'person',
      trackCount: 12,
      albumCount: 3,
      memberCount: 0,
    ),
  ],
  albums: [_comic],
  tracks: [_crossSeparator],
  tags: [
    TagCard(id: 9, name: 'Hardcore', trackCount: 40, categoryName: 'Genre'),
  ],
  playlists: [
    PlaylistCard(
      id: 3,
      name: 'Camellia mix',
      kind: 'manual',
      trackCount: 18,
      childCount: 0,
      isPinned: false,
      depth: 0,
      totalDurationMs: 0,
    ),
  ],
  totals: {
    SearchEntity.artist: 1,
    SearchEntity.album: 1,
    SearchEntity.track: 9,
    SearchEntity.tag: 1,
    SearchEntity.playlist: 1,
  },
  truncated: false,
  best: (entity: SearchEntity.artist, id: 2),
);

void main() {
  late MarmeladeDatabase db;
  late Directory artRoot;

  /// Where to write rendered screenshots, if the caller wants them kept.
  final shotDir = Platform.environment['MARMELADE_UI_SHOTS'];

  setUpAll(() {
    // The shell asks for the app version on its first frame (to decide
    // whether to show "what is new"), and `PackageInfo.fromPlatform` waits on
    // a platform channel no widget test answers. That leaves a
    // `FutureProvider` pending forever, which is invisible in an ordinary run
    // and fatal in a screenshot run: `capture` uses `runAsync`, and the
    // binding then tears the scope down with the future still in flight --
    // "provider was disposed during loading state". Answering the channel
    // once here fixes the cause rather than the symptom, and lets every
    // version-dependent path (the changelog, the updates tile) actually run.
    PackageInfo.setMockInitialValues(
      appName: 'marmelade',
      packageName: 'dev.este2013.marmelade',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  setUp(() async {
    // A database is still needed for the few widgets that write directly - the
    // favourite toggle, the folder switches - but nothing here listens to a
    // query stream.
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    artRoot = Directory.systemTemp.createTempSync('marmelade_ui_art_');

    // The fixture tracks, as rows. The lists are fed from overridden providers,
    // but anything that *acts* on a track writes to the database -- playing
    // one queues it -- and a queue row needs a track to point at.
    for (final track in _allTracks) {
      await db.into(db.tracks).insert(
            TracksCompanion.insert(
              id: Value(track.id),
              title: track.title,
              nameKey: track.title.toLowerCase(),
            ),
          );
    }
  });

  tearDown(() async {
    await db.close();
    if (artRoot.existsSync()) artRoot.deleteSync(recursive: true);
  });

  Widget buildApp({
    List<AlbumCard> albums = const [_antenna, _comic],
    List<TrackRow> tracks = _allTracks,
    List<PendingCreditGroup> pending = const [],
    bool playing = false,
    bool stageable = false,
    List<HomeSectionView> home = const [],
    bool queuedOnly = false,
    ({int index, int length})? longQueue,
    Stream<Duration>? positions,
    SearchResults? searchResults,
    List<LinkRow> artistLinks = const [],
    List<AttachedTag> attachedTags = const [],
    List<CopyrightCard> copyrights = const [],
    LibraryWarnings warnings = LibraryWarnings.none,
  }) {
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        // Faked like the database and the player are, and for a sharper
        // reason: this one is a live drift query, and drift schedules a
        // zero-duration cleanup timer when a query stream is cancelled. The
        // scope is torn down at the end of a widget test, so that timer is
        // posted after the tree is gone and the binding fails the test with
        // "a Timer is still pending". The real app never sees it -- the scope
        // outlives everything and the timer fires during ordinary use.
        missingSummaryProvider.overrideWith((ref) => Stream.value(warnings.missing)),
        // Same reason, for the empty albums the Library tab lists; and the check
        // made once as the app opens, which is a plain read but is answered here
        // so what a test says is wrong is what it is told.
        lostSongsProvider.overrideWith((ref) => Stream.value(warnings.lost)),
        emptyAlbumsProvider.overrideWith(
          (ref) => Stream.value(EmptyAlbums(
            albums: warnings.emptyAlbums,
            ignored: warnings.ignoredEmptyAlbums,
          )),
        ),
        startupWarningsProvider.overrideWith((ref) async => warnings),
        // Same reason, and the home page is now the view that opens first, so
        // leaving this live hangs every test in the file rather than failing
        // one of them.
        homeProvider.overrideWith((ref) => Stream.value(home)),
        artStoreProvider.overrideWithValue(ArtStore(artRoot)),
        playbackEngineProvider.overrideWithValue(_SilentEngine()),
        playerProvider.overrideWith(
          () => switch ((playing, stageable, longQueue)) {
            (_, _, final q?) => _LongQueuePlayer(db, q.index, q.length),
            (_, true, _) => _StageablePlayer(db),
            (true, _, _) => _PlayingPlayer(db),
            _ => queuedOnly ? _QueuedPlayer(db) : _IdlePlayer(db),
          },
        ),
        if (positions != null)
          playbackPositionProvider.overrideWith((ref) => positions),
        pendingCreditsProvider.overrideWith((ref) => Stream.value(pending)),
        pendingCreditCountProvider
            .overrideWith((ref) => Stream.value(pending.length)),
        // The shell badges Settings with changes apps are waiting on, and
        // announces new ones: both read live drift streams otherwise.
        pendingChangeCountProvider.overrideWith((ref) => Stream.value(0)),
        changeEventsProvider.overrideWith((ref) => const Stream.empty()),
        trackRowProvider.overrideWith(
          (ref, trackId) => Stream.value(
            tracks.where((t) => t.id == trackId).firstOrNull,
          ),
        ),
        if (searchResults != null) ...[
          searchQueryProvider
              .overrideWith(() => ViewSetting(searchResults.query)),
          searchResultsProvider.overrideWith((ref) async => searchResults),
        ],
        albumsProvider.overrideWith((ref) => Stream.value(albums)),
        allTracksProvider.overrideWith((ref) => Stream.value(tracks)),
        artistsProvider.overrideWith((ref) => Stream.value(_artists)),
        // Same reason as trackRowProvider above: a single-artist lookup that
        // hit the real (here, unseeded) repository instead of this file's
        // canned fixture list found nothing and left the detail page on its
        // "Unknown artist" fallback -- not a timing issue, just the wrong
        // data source.
        artistByIdProvider.overrideWith(
          (ref, artistId) => Stream.value(
            _artists.where((a) => a.id == artistId).firstOrNull,
          ),
        ),
        taggedProvider.overrideWith((ref) => Stream.value(const <TagCard>[])),
        // Same reason as every other stream in this scope: a real one works
        // until the test tears down, then the fake clock never drains its
        // cancellation timer. Nothing had opened Playlists before the window
        // chrome tests, so this one was missing until it started tripping.
        playlistsProvider
            .overrideWith((ref) => Stream.value(const <PlaylistCard>[])),
        // Same fake-timer reason as playlistsProvider just above: Playlists
        // now nests included playlists, which means PlaylistsView watches
        // this one too as soon as that tab is opened.
        playlistInclusionsProvider
            .overrideWith((ref) => Stream.value(const <PlaylistInclusion>[])),
        tagCategoriesProvider
            .overrideWith((ref) => Stream.value(const <TagCategoryRow>[])),
        // A real drift stream here would work, but cancelling one schedules a
        // cleanup timer the test binding's fake clock never drains -- see the
        // note in smart_query_field_test.dart. TagLine on the album header
        // watches this now, so it needs the same fake treatment as every other
        // stream in this scope.
        attachedTagsProvider.overrideWith(
          (ref, key) => Stream.value(attachedTags),
        ),
        artistLinksProvider.overrideWith(
          (ref, artistId) => Stream.value(artistLinks),
        ),
        // The franchises: the grid, and what an album's and an artist's page
        // read about them. All live drift queries otherwise, for the reason
        // given above.
        copyrightsProvider.overrideWith((ref) => Stream.value(copyrights)),
        copyrightProvider.overrideWith(
          (ref, id) =>
              Stream.value(copyrights.where((c) => c.id == id).firstOrNull),
        ),
        copyrightEditProvider.overrideWith(
          (ref, id) => Stream.value(
            copyrights
                .where((c) => c.id == id)
                .map((c) => CopyrightEdit(
                      id: c.id,
                      name: c.name,
                      aliases: const [],
                      characters: const [],
                    ))
                .firstOrNull,
          ),
        ),
        copyrightTracksProvider.overrideWith(
          (ref, id) => Stream.value(const <TrackRow>[]),
        ),
        copyrightCharactersProvider.overrideWith(
          (ref, id) => Stream.value(const <CharacterRef>[]),
        ),
        copyrightPeopleProvider.overrideWith(
          (ref, id) => Stream.value(const <ArtistCard>[]),
        ),
        copyrightAlbumsProvider.overrideWith(
          (ref, id) => Stream.value(const <AlbumCard>[]),
        ),
        copyrightPartsProvider.overrideWith(
          (ref, id) => Stream.value(const <PartRow>[]),
        ),
        copyrightMembershipsProvider.overrideWith(
          (ref, id) => Stream.value(const <PartTrackRow>[]),
        ),
        copyrightChapterTracksProvider.overrideWith(
          (ref, id) => Stream.value(const <TrackRow>[]),
        ),
        copyrightVersionsProvider.overrideWith(
          (ref, id) => Stream.value(
            (const <VersionGroupRow>[], const <VersionMemberRow>[]),
          ),
        ),
        trackVersionsProvider.overrideWith(
          (ref, id) => Stream.value(
            (const <VersionGroupRow>[], const <VersionMemberRow>[]),
          ),
        ),
        trackVersionIndexProvider.overrideWith(
          (ref) => Stream.value(const <int, int>{}),
        ),
        albumCopyrightsProvider.overrideWith(
          (ref, albumId) => Stream.value(const <CopyrightRef>[]),
        ),
        artistRolesProvider.overrideWith(
          (ref, artistId) => Stream.value(const <CharacterRef>[]),
        ),
        artistThemesProvider.overrideWith(
          (ref, artistId) => Stream.value(const <TrackRow>[]),
        ),
        copyrightCastLinksProvider.overrideWith(
          (ref, id) => Stream.value((const <CastPerson>[], const <CastLink>[])),
        ),
        characterProvider.overrideWith((ref, artistId) => Stream.value(null)),
        artistMembersProvider.overrideWith(
          (ref, artistId) => Stream.value(const <MemberRef>[]),
        ),
        artistGroupsProvider.overrideWith(
          (ref, artistId) => Stream.value(const <MemberRef>[]),
        ),
        albumTracksProvider.overrideWith(
          (ref, albumId) =>
              Stream.value(tracks.where((t) => t.albumId == albumId).toList()),
        ),
        albumVersionsProvider.overrideWith((ref, albumId) => Stream.value((const <VersionGroupRow>[], const <VersionMemberRow>[]))),
        versionLooksProvider.overrideWith((ref) => Stream.value(const <String, VersionLook>{})),
        albumDetailProvider.overrideWith(
          (ref, albumId) async =>
              albums.where((a) => a.id == albumId).firstOrNull,
        ),
        artistTracksProvider.overrideWith(
          (ref, artistId) => Stream.value(
            tracks
                .where((t) => t.credits.any((c) => c.artistId == artistId))
                .toList(),
          ),
        ),
        artistAlbumsProvider
            .overrideWith((ref, artistId) => Stream.value(albums)),
        libraryFoldersProvider
            .overrideWith((ref) => Stream.value(const <LibraryFolder>[])),
        libraryCountsProvider.overrideWith(
          (ref) async => LibraryCounts(
            tracks: tracks.length,
            albums: albums.length,
            artists: _artists.length,
            tags: 0,
            playlists: 0,
            files: tracks.length,
            missingFiles: 0,
            pendingCredits: 2,
            totalDurationMs: 605000,
          ),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        theme: buildTheme(seed: marmeladeSeed, brightness: Brightness.light),
        darkTheme: buildTheme(seed: marmeladeSeed, brightness: Brightness.dark),
        home: const RepaintBoundary(child: AppShell()),
      ),
    );
  }

  /// Finds a label inside the navigation rail specifically.
  ///
  /// Section names appear twice - once in the rail, once in that section's own
  /// header - because the shell keeps every section alive in an IndexedStack so
  /// switching is instant and each keeps its scroll position.
  Finder railItem(String label) => find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(label),
      );

  /// Settings sits at the foot of the rail as an icon alone, with no label
  /// underneath -- unlike every other destination, so it needs its own
  /// lookup instead of [railItem].
  Finder settingsRailItem() => find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byIcon(Icons.settings_outlined),
      );

  /// Pumps a bounded number of frames.
  ///
  /// Not pumpAndSettle: these views show a progress indicator until their data
  /// arrives, and an indefinite animation means settle never returns.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Renders the current frame to a PNG, so the result can be looked at.
  ///
  /// Encoding has to happen inside runAsync: toImage defers to the engine, and
  /// under the test binding's fake clock that never completes.
  Future<void> capture(WidgetTester tester, String name) async {
    if (shotDir == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first,
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      image.dispose();
      if (bytes == null) return;
      final file = File(p.join(shotDir, '$name.png'));
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes.buffer.asUint8List());
    });
  }

  /// Opens the app and lands on [section].
  ///
  /// Albums by default, not because that is where the app opens -- it opens
  /// on Home now -- but because almost every test in this file is about a
  /// library view and said so by assuming Albums was the root. Tapping
  /// through once here keeps that assumption true in one place instead of in
  /// a hundred. Pass [LibrarySection.home] to stay on the real landing page.
  Future<void> open(
    WidgetTester tester, {
    Widget? app,
    Size size = const Size(1400, 900),
    LibrarySection section = LibrarySection.albums,
  }) async {
    // The screen too: which layout to use is read from it.
    usePhoneScreen(tester, size);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app ?? buildApp());
    await settle(tester);
    if (section == LibrarySection.home) return;
    // Scrolled into view first: the rail scrolls in a short window, and a tap
    // at a destination's nominal centre lands on the logo instead -- which,
    // now that the logo goes home, would silently leave the test on the wrong
    // page rather than failing.
    final destination = railItem(section.label);
    await tester.ensureVisible(destination);
    await settle(tester);
    await tester.tap(destination);
    await settle(tester);
  }

  testWidgets('the shell builds and paints the albums grid', (tester) async {
    await open(tester);
    expect(tester.takeException(), isNull);

    expect(find.text('Albums'), findsWidgets);
    expect(find.text('Antenna'), findsOneWidget);
    expect(find.text('Comic and Cosmic'), findsOneWidget);
    expect(find.text('PinocchioP'), findsWidgets);
    expect(find.text('2023'), findsOneWidget);

    // The rail is present. The player strip is not: nothing is playing and
    // nothing is queued, so there is nothing for it to control.
    expect(railItem('Songs'), findsOneWidget);
    expect(railItem('Artists'), findsOneWidget);
    expect(find.byType(PlayerBar), findsNothing);

    await capture(tester, '01-albums');
  });

  testWidgets('the songs list gives every credited artist its own link',
      (tester) async {
    await open(tester);
    await tester.tap(railItem('Songs'));
    await settle(tester);
    expect(tester.takeException(), isNull);

    expect(find.text('Cross Separator'), findsOneWidget);
    // The collaboration renders both artists separately, which is the visible
    // half of the credits model.
    expect(find.text('Camellia'), findsWidgets);
    expect(find.text('Nanahira'), findsWidgets);
    expect(find.text('FLAC'), findsOneWidget);

    await capture(tester, '02-songs');
  });

  testWidgets('the artists list marks groups differently', (tester) async {
    await open(tester);
    await tester.tap(railItem('Artists'));
    await settle(tester);
    expect(tester.takeException(), isNull);

    expect(find.text('PinocchioP'), findsWidgets);
    // A name that must never be split still reads as one artist here.
    expect(find.text('Earth, Wind & Fire'), findsOneWidget);
    expect(find.textContaining('3 members'), findsOneWidget);

    await capture(tester, '03-artists');
  });

  testWidgets('an album page opens from the grid', (tester) async {
    await open(tester);
    await tester.tap(find.text('Antenna'));
    await settle(tester);
    expect(tester.takeException(), isNull);

    expect(find.text('Tokyo Mannequin'), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Shuffle'), findsOneWidget);

    await capture(tester, '04-album');
  });

  testWidgets(
      'settings is organised into tabs, so the folder controls and the '
      'repo link are each a click away', (tester) async {
    await open(tester, app: buildApp(pending: _pending));
    await tester.tap(settingsRailItem());
    await settle(tester);
    expect(tester.takeException(), isNull);

    // Appearance is what the page opens on: it is the tab most people touch
    // first and most often.
    expect(find.text('Match Windows'), findsWidgets);
    expect(find.text('Music folders'), findsNothing);
    await capture(tester, 'settings-appearance');

    // Library is its own tab, reached by name rather than by scrolling
    // through everything else to find it -- folders, and anything waiting
    // on the user, are the most likely reason to be here.
    await tester.tap(find.text('Library'));
    await settle(tester);
    expect(find.text('Music folders'), findsWidgets);
    expect(find.text('Add folder'), findsOneWidget);
    expect(find.text('No folders yet'), findsOneWidget);
    // Same tab, further down its own scroll -- it is a lazy list, so it has
    // to be reached rather than merely looked for.
    await tester.dragUntilVisible(
      find.textContaining('to review'),
      find.text('Add folder'),
      const Offset(0, -200),
    );
    await settle(tester);
    expect(find.textContaining('to review'), findsOneWidget);

    // Nothing from another tab bleeds in -- there is only one scroll here.
    expect(find.text('Match Windows'), findsNothing);
    expect(find.text('Source code'), findsNothing);
    await capture(tester, '05-settings');

    await tester.tap(find.text('About'));
    await settle(tester);
    expect(find.text('Source code'), findsOneWidget);
    await capture(tester, 'settings-about');
  });

  testWidgets(
      "the diagnostics log colours its lines, and an info line and an "
      'error line get different colours', (tester) async {
    // Real file I/O, which -- like the screenshot encode above -- has to run
    // inside runAsync: the test zone fakes time, and awaiting a real
    // Directory/File operation directly in it never resolves.
    final logDir = Directory.systemTemp.createTempSync('marmelade_log_test_');
    addTearDown(() => logDir.deleteSync(recursive: true));
    // Registered after the delete above, so it runs first (tearDowns run
    // last-registered-first): the file has to be closed before its
    // directory can be removed, or Windows refuses the delete.
    addTearDown(() => AppLog.instance.sessionEnd('test'));
    await tester.runAsync(() async {
      await AppLog.initialize(directory: logDir, mode: 'test');
      AppLog.instance.info('an info line', tag: 'test');
      AppLog.instance.error('an error line', tag: 'test');
    });

    await open(tester);
    await tester.tap(settingsRailItem());
    await settle(tester);
    await tester.tap(find.text('Feedback'));
    await settle(tester);
    await tester.tap(find.text("This session's log"));
    await settle(tester);
    expect(tester.takeException(), isNull);

    // Every visible log line renders as a rich span, not a plain string --
    // that is what makes colouring possible at all.
    final richLines = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => t.textSpan != null)
        .toList();
    expect(richLines, isNotEmpty);

    Color? levelColourOf(String needle) {
      for (final text in richLines) {
        final span = text.textSpan!;
        if (!span.toPlainText().contains(needle)) continue;
        // children: [timestamp, "  ", level, "  ", tag?, rest] -- the level
        // is the third child, after the timestamp and one separator.
        final children = span is TextSpan ? span.children : null;
        final levelSpan =
            children != null && children.length > 2 ? children[2] : null;
        return levelSpan is TextSpan ? levelSpan.style?.color : null;
      }
      return null;
    }

    final infoColour = levelColourOf('an info line');
    final errorColour = levelColourOf('an error line');
    expect(infoColour, isNotNull);
    expect(errorColour, isNotNull);
    expect(infoColour, isNot(equals(errorColour)));

    // The date on the front is what distinguishes one day of a multi-day
    // session from the next. Asserted here because the viewer parses the
    // timestamp it is given: a format change that the regex does not follow
    // silently drops every line back to uncoloured grey.
    expect(
      richLines.any((t) => RegExp(r'^\d{2}-\d{2} \d{2}:\d{2}:\d{2}')
          .hasMatch(t.textSpan!.toPlainText())),
      isTrue,
      reason: 'log lines carry a date, and the viewer still parses them',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an empty library shows an empty state, not a blank panel',
      (tester) async {
    await open(tester, app: buildApp(albums: const [], tracks: const []));
    expect(tester.takeException(), isNull);
    expect(find.text('No music yet'), findsOneWidget);

    await capture(tester, '06-empty');
  });

  testWidgets(
      "the empty library's \"Open settings\" lands on Library, not "
      'wherever settings last opened on', (tester) async {
    // Appearance is settings' own default tab now that it opens on that
    // rather than Library -- so this button has to say which tab it means,
    // not just get you to settings somewhere.
    await open(tester, app: buildApp(albums: const [], tracks: const []));
    await tester.tap(find.text('Open settings'));
    await settle(tester);

    expect(find.text('Music folders'), findsWidgets);
    expect(find.text('Match Windows'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the review queue is offered where the damage shows',
      (tester) async {
    await open(tester, app: buildApp(pending: _pending));
    await tester.tap(railItem('Artists'));
    await settle(tester);

    // The banner belongs on the artists list: that is where an unsplit credit
    // sits among the real artists.
    expect(find.textContaining('could not be split for sure'), findsOne);
    expect(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('2'),
      ),
      findsOne,
      reason: 'the rail should badge Artists with the pending count',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the review page offers a split, an accept and a skip',
      (tester) async {
    await open(tester, app: buildApp(pending: _pending));
    await tester.tap(railItem('Artists'));
    await settle(tester);
    await tester.tap(find.text('Review'));
    await settle(tester);

    expect(find.text('Credits to review'), findsOne);
    expect(find.text('Koiflower,Bangler'), findsOne);
    // The resolver reasoning is what makes the question answerable.
    expect(find.textContaining('also occurs inside real names'), findsOne);
    // The parts are editable, not just yes or no.
    expect(find.widgetWithText(TextField, 'Koiflower'), findsOne);
    expect(find.widgetWithText(TextField, 'Bangler'), findsOne);
    expect(find.text('Keep as one artist'), findsExactly(2));
    // No alternative reading was recorded for the second one, so no split.
    expect(find.text('Split'), findsOne);
    expect(tester.takeException(), isNull);
    await capture(tester, 'review');
  });

  testWidgets('settings opens the review page, and back leads to settings',
      (tester) async {
    await open(tester, app: buildApp(pending: _pending));
    await tester.tap(settingsRailItem());
    await settle(tester);
    await tester.tap(find.text('Library'));
    await settle(tester);
    await tester.dragUntilVisible(
      find.text('Click to resolve'),
      find.text('Add folder'),
      const Offset(0, -200),
    );
    await settle(tester);
    expect(find.text('2 credits to review'), findsOneWidget);

    await tester.tap(find.text('Click to resolve'));
    await settle(tester);
    expect(find.text('Credits to review'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await settle(tester);
    expect(find.text('Credits to review'), findsNothing);
    expect(find.text('Click to resolve'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('now playing is not a rail destination', (tester) async {
    // It is the player, not a place in the library, so it opens out of the
    // player bar rather than sitting in the rail beside Albums and Artists.
    await open(tester, app: buildApp(playing: true));
    expect(railItem('Queue'), findsNothing);
    expect(find.text('Play queue'), findsNothing);
    expect(find.byTooltip('Open now playing'), findsOne);
  });

  testWidgets('settings sits at the foot of the rail, below the destinations',
      (tester) async {
    await open(tester);

    final railBox = tester.getRect(find.byType(NavigationRail));
    final settings = tester.getRect(settingsRailItem());
    final playlists = tester.getRect(railItem('Playlists'));

    expect(settings.top, greaterThan(playlists.bottom));
    // Pinned to the bottom, not merely last: the gap below it should be far
    // smaller than the gap above.
    expect(railBox.bottom - settings.bottom, lessThan(60));
    expect(settings.top - playlists.bottom, greaterThan(100));
  });

  testWidgets('the player bar draws the now-playing shade up over the content',
      (tester) async {
    await open(tester, app: buildApp(playing: true));
    expect(find.byTooltip('Close now playing'), findsNothing);

    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    // The caption names the song rather than the page -- see the group below.
    expect(find.text('Play queue'), findsOne);
    expect(find.text('Kanraku'), findsWidgets);
    // Every credited artist is its own target in the now-playing pane. The
    // snapshot's own artist line reads "Camellia x Nanahira" as one string --
    // still correct for the compact bar and the queue rows -- so finding the
    // two names standing alone is what proves the credits were resolved.
    expect(find.text('Camellia'), findsWidgets);
    expect(find.text('Nanahira'), findsWidgets);
    expect(find.byTooltip('Remove from queue'), findsExactly(_queue.length));
    expect(find.byTooltip('Drag to reorder'), findsExactly(_queue.length));
    // Two ways out, deliberately: the shade's own close button and the bar's
    // chevron. They carry different labels so each reads unambiguously.
    expect(find.byTooltip('Close now playing'), findsOne);
    expect(find.byTooltip('Hide now playing'), findsOne);
    expect(tester.takeException(), isNull);
    await capture(tester, 'now-playing');

    await tester.tap(find.byTooltip('Close now playing'));
    await settle(tester);
    expect(find.byTooltip('Close now playing'), findsNothing);
  });

  /// What the now-playing view spends its height on.
  ///
  /// The view is opened maximised on a 1080x720 prompter screen, where a
  /// headline in the middle repeating the caption, and an album on a line of
  /// its own, were costing the artwork a third of its height.
  group('the now-playing view', () {
    /// Scoped, because the views behind the shade are still in the tree: the
    /// albums grid has a "Comic and Cosmic" card of its own.
    Finder inTheView(String text) => find.descendant(
          of: find.byKey(const Key('now-playing-details')),
          matching: find.text(text),
        );

    Future<void> openShade(WidgetTester tester, {required Size size}) async {
      await open(tester, app: buildApp(playing: true), size: size);
      await tester.tap(find.byTooltip('Open now playing'));
      await settle(tester);
    }

    testWidgets('leaves the top edge draggable beside the title',
        (tester) async {
      // The regression this replaced: the title was in an Expanded, which
      // claims the whole strip -- and the drag area is a layer behind the
      // content, so the window could no longer be moved by its own title
      // bar while the shade was open.
      await openShade(tester, size: const Size(1400, 900));

      final title = tester.getRect(find.descendant(
        of: find.byType(WindowChrome),
        matching: find.text('Cross Separator'),
      ));
      final firstControl =
          tester.getRect(find.byTooltip('Hide the queue')).left;

      expect(title.width, lessThan(400),
          reason: 'the title takes the width it needs, not all of it');
      expect(firstControl - title.right, greaterThan(40),
          reason: 'bare strip left to grab the window by');
    });

    testWidgets('names the song in the caption, not the page', (tester) async {
      await openShade(tester, size: const Size(1400, 900));

      expect(find.text('Now playing'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.text('Cross Separator'),
        ),
        findsOne,
      );
    });

    testWidgets('does not repeat the title in the middle', (tester) async {
      // Where it used to sit, at headlineMedium and up to two lines.
      await openShade(tester, size: const Size(1400, 900));

      expect(inTheView('Cross Separator'), findsNothing);
    });

    testWidgets('gives the album its own line when there is room',
        (tester) async {
      await openShade(tester, size: const Size(1400, 1000));

      expect(find.byKey(const ValueKey('album-stacked')), findsOne);
      final artist = tester.getCenter(inTheView('Camellia')).dy;
      final album = tester.getCenter(inTheView('Comic and Cosmic')).dy;
      expect(album, greaterThan(artist + 10), reason: 'stacked, as before');
    });

    testWidgets('folds the album onto the artist line on a short screen',
        (tester) async {
      // The reported case, maximised on a second monitor. Asserted by which
      // shape the layout chose rather than by pixels: on a narrow window the
      // one-line block can still wrap, and that is the Wrap doing its job,
      // not the collapse failing to happen.
      await openShade(tester, size: const Size(1080, 720));

      expect(find.byKey(const ValueKey('album-inline')), findsOne);
      expect(find.byKey(const ValueKey('album-stacked')), findsNothing);
    });

    testWidgets('and the picture gets what the second line gave up',
        (tester) async {
      await openShade(tester, size: const Size(1080, 720));

      final side = tester
          .widget<ExpandableArtwork>(find.descendant(
            of: find.byKey(const Key('now-playing-details')),
            matching: find.byType(ExpandableArtwork),
          ))
          .size;

      // This pane is 434 tall at this window size. Two stacked lines reserve
      // 130 of it and would leave 304; one line reserves 90 and leaves 344.
      expect(side, greaterThan(320),
          reason: 'the collapse handed those pixels to the artwork');
    });
  });

  testWidgets('an artist credited twice on one track is only linked once',
      (tester) async {
    const doubleCredit = TrackRow(
      id: 4,
      title: 'Cross Separator',
      // Same artist, two roles -- the case that used to print their name
      // (and link it) twice.
      credits: [
        TrackCreditRef(artistId: 2, name: 'Camellia', role: 'mainArtist'),
        TrackCreditRef(artistId: 2, name: 'Camellia', role: 'composer'),
      ],
      durationMs: 202000,
      albumId: 2,
      albumTitle: 'Comic and Cosmic',
      trackNo: 2,
    );
    await open(
      tester,
      app: buildApp(
        playing: true,
        tracks: [..._antennaTracks, doubleCredit],
      ),
    );

    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    expect(find.text('Camellia'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'following an artist or album link from now playing minimises the '
      'shade', (tester) async {
    await open(tester, app: buildApp(playing: true));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    await tester.tap(find.text('Camellia').first);
    await settle(tester);

    // Landed on the artist's page, and the shade is out of the way so the
    // page pushed behind it is actually visible.
    expect(find.text('Now playing'), findsNothing);
    expect(find.byType(ArtistDetailView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the queue can be collapsed inside the shade', (tester) async {
    await open(tester, app: buildApp(playing: true));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);
    expect(find.text('Play queue'), findsOne);

    await tester.tap(find.byTooltip('Hide the queue'));
    await settle(tester);
    expect(find.text('Play queue'), findsNothing);
    // Still obviously recoverable. The count rides in the tooltip now, so
    // match the prefix rather than pinning the fixture's track count.
    expect(find.byTooltip(RegExp(r'^Show the queue')), findsOne);

    await tester.tap(find.byTooltip(RegExp(r'^Show the queue')));
    await settle(tester);
    expect(find.text('Play queue'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow shade shows one pane at a time', (tester) async {
    // Artwork and queue together in a small window leaves neither
    // usable, so below the breakpoint the queue toggle swaps between them
    // rather than adding a second column.
    await open(
      tester,
      app: buildApp(playing: true),
      size: const Size(880, 700),
    );
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    // Titles are no discriminator here: the same track name is in the player
    // bar and the queue row too. The big cover is what the artwork pane is
    // for, so its presence is what actually distinguishes the two panes.
    bool bigCoverShown() => tester
        .widgetList<Artwork>(find.byType(Artwork))
        .any((a) => (a.size ?? 0) > 300);

    // Queue visible by default, so the artwork pane stands aside.
    expect(find.text('Play queue'), findsOne);
    expect(bigCoverShown(), isFalse);

    await tester.tap(find.byTooltip('Hide the queue'));
    await settle(tester);
    expect(find.text('Play queue'), findsNothing);
    expect(bigCoverShown(), isTrue);
    expect(tester.takeException(), isNull);

    // Back to the queue, and keep a picture of it: the app's own minimum
    // window is wider than this breakpoint on a scaled display, so the test
    // surface is the only place this layout can actually be looked at.
    await tester.tap(find.byTooltip(RegExp(r'^Show the queue')));
    await settle(tester);
    await capture(tester, 'now-playing-narrow');
  });

  /// The scroll position of the queue list.
  /// The queue's own notifier, so a test can move the playing row the way
  /// finishing a track does -- the same notifier changing underneath the
  /// pane, rather than a different player being swapped in.
  _LongQueuePlayer player(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppShell)))
          .read(playerProvider.notifier) as _LongQueuePlayer;

  ScrollPosition queueScroll(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.byType(Scrollable),
        ),
      )
      .position;

  /// The same rule _QueuePaneState._whereIs applies, checked directly
  /// against the live scroll position rather than through the "jump to
  /// playing" button -- which, read on its own, cannot tell "correctly
  /// still visible" apart from "the state just never got recomputed".
  bool queueRowVisible(WidgetTester tester, int index) {
    final position = queueScroll(tester);
    const rowExtent = 56.0;
    final top = index * rowExtent;
    final viewTop = position.pixels;
    final viewBottom = viewTop + position.viewportDimension;
    if (top + rowExtent / 2 <= viewTop) return false;
    if (top + rowExtent / 2 >= viewBottom) return false;
    return true;
  }

  testWidgets('the queue opens with the current track at the top',
      (tester) async {
    // A queue of forty otherwise opens at track one, which is nowhere near
    // where you are.
    await open(
      tester,
      app: buildApp(longQueue: (index: 20, length: 40)),
    );
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    expect(
      queueScroll(tester).pixels,
      moreOrLessEquals(20 * 56, epsilon: 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the queue follows the track it is playing', (tester) async {
    // Playing row on screen, and the next one arrives: the list moves one row
    // under it, so the row you are listening to stays where you are looking.
    await open(tester, app: buildApp(longQueue: (index: 20, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);
    final before = queueScroll(tester).pixels;

    player(tester).moveTo(21);
    await settle(tester);

    expect(queueScroll(tester).pixels, moreOrLessEquals(before + 56, epsilon: 1));
  });

  testWidgets('and follows it back when you go the other way', (tester) async {
    await open(tester, app: buildApp(longQueue: (index: 20, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);
    final before = queueScroll(tester).pixels;

    player(tester).moveTo(19);
    await settle(tester);

    expect(queueScroll(tester).pixels, moreOrLessEquals(before - 56, epsilon: 1));
  });

  testWidgets('but not while you are reading somewhere else', (tester) async {
    // Yanking the list out from under whatever is being looked at is worse
    // than leaving it; that is what the button is for.
    await open(tester, app: buildApp(longQueue: (index: 20, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);
    queueScroll(tester).jumpTo(0);
    await settle(tester);

    player(tester).moveTo(21);
    await settle(tester);

    expect(queueScroll(tester).pixels, moreOrLessEquals(0, epsilon: 1));
  });

  testWidgets('offers a way back once the playing row is off screen',
      (tester) async {
    await open(tester, app: buildApp(longQueue: (index: 20, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);
    expect(find.text('Jump to playing'), findsNothing,
        reason: 'nothing to offer while it is in view');

    // Scrolled to the top, so the playing row is below.
    queueScroll(tester).jumpTo(0);
    await settle(tester);
    expect(find.text('Jump to playing'), findsOne);
    expect(find.byIcon(Icons.arrow_downward), findsOne,
        reason: 'points the way back');

    await tester.tap(find.text('Jump to playing'));
    await settle(tester);

    expect(queueScroll(tester).pixels, moreOrLessEquals(20 * 56, epsilon: 1));
    expect(find.text('Jump to playing'), findsNothing);
  });

  testWidgets('and points up when the playing row is above', (tester) async {
    await open(tester, app: buildApp(longQueue: (index: 5, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    queueScroll(tester).jumpTo(queueScroll(tester).maxScrollExtent);
    await settle(tester);

    expect(find.byIcon(Icons.arrow_upward), findsOne);
  });

  testWidgets(
      'a resize that would push a visible playing row off screen scrolls '
      'to keep it in view', (tester) async {
    // The window resizing is what this covers: the scroll offset never
    // changes, so _scroll's own listener -- everything else here relies on
    // -- has nothing to fire on. Only a viewport-aware recompute catches it.
    await open(tester, app: buildApp(longQueue: (index: 20, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    // Opening always pins the row to the very top of the viewport, which no
    // shrink could dislodge it from. Nudged down first so it sits mid-view,
    // where an actual shrink can push past it -- and the window's own
    // overhead (everything in it besides the queue list) worked out so the
    // shrink below is sized relative to the queue's own viewport rather than
    // a guess at the whole window.
    final overhead = 900 - queueScroll(tester).viewportDimension;
    final nudge = queueScroll(tester).viewportDimension / 2;
    queueScroll(tester).jumpTo(queueScroll(tester).pixels - nudge);
    await settle(tester);
    expect(find.text('Jump to playing'), findsNothing,
        reason: 'still on screen, just not pinned to the very top');

    // Shrunk to comfortably less than the nudge, so the row would fall
    // below the new viewport if nothing here corrected for it.
    await tester.binding
        .setSurfaceSize(Size(1400, overhead + nudge - 80));
    await settle(tester);

    // Checked directly against the scroll position, not the button: the
    // button staying hidden is also what the bug itself looks like when
    // _playing is simply never recomputed and is left stuck on "visible"
    // from before the resize, while the row has actually scrolled out from
    // under it unnoticed.
    expect(queueRowVisible(tester, 20), isTrue,
        reason:
            'it was visible before the resize, so it should stay that way');
    expect(find.text('Jump to playing'), findsNothing);
  });

  testWidgets(
      'a resize also corrects the button when the row was already off '
      'screen', (tester) async {
    await open(tester, app: buildApp(longQueue: (index: 20, length: 40)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);
    queueScroll(tester).jumpTo(0);
    await settle(tester);
    expect(find.text('Jump to playing'), findsOne);
    expect(find.byIcon(Icons.arrow_downward), findsOne);

    // Grown tall enough that the still-scrolled-to-the-top viewport now
    // reaches the playing row on its own -- nothing here scrolled to cause
    // that, so this only works if the resize itself is noticed.
    await tester.binding.setSurfaceSize(const Size(1400, 3000));
    await settle(tester);

    expect(find.text('Jump to playing'), findsNothing,
        reason: 'the bigger viewport now reaches the playing row unaided');
  });

  testWidgets('a track near the end scrolls only as far as the queue goes',
      (tester) async {
    // The offset for the last track is past the end of the list, and clamping
    // has to wait until the list has been laid out and knows its own extent.
    await open(
      tester,
      app: buildApp(longQueue: (index: 39, length: 40)),
    );
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    final position = queueScroll(tester);
    expect(position.pixels, position.maxScrollExtent);
    expect(position.pixels, lessThan(39 * 56));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a queue shorter than the panel does not scroll at all',
      (tester) async {
    await open(tester, app: buildApp(longQueue: (index: 2, length: 3)));
    await tester.tap(find.byTooltip('Open now playing'));
    await settle(tester);

    expect(queueScroll(tester).pixels, 0);
    expect(queueScroll(tester).maxScrollExtent, 0);
  });

  group('window chrome', () {
    testWidgets('the app draws its own caption, and the rail reaches the top',
        (tester) async {
      await open(tester);

      expect(find.byType(WindowChrome), findsOne);
      // Minimise, maximise, close.
      expect(find.byType(WindowCaptionButton), findsExactly(3));

      // The whole point of hiding the native caption: the rail runs to the
      // very top edge rather than starting below a grey bar.
      expect(tester.getRect(find.byType(NavigationRail)).top, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the whole top edge drags, and covers nothing that matters',
        (tester) async {
      await open(tester);

      final drag = tester.getRect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(DragToMoveArea),
        ),
      );
      // Runs from the left edge, over the rail's top as well.
      expect(drag.left, 0);
      // And no rail destination is underneath it, so nothing interactive is
      // swallowed. This is the invariant that matters; the rail is wider than
      // its minWidth once it has labels, so measuring it is the wrong test.
      for (final label in ['Albums', 'Songs', 'Artists']) {
        expect(
          tester.getRect(railItem(label)).top,
          greaterThanOrEqualTo(WindowChrome.height),
          reason: '$label must not sit under the caption strip',
        );
      }
    });

    testWidgets('the shade puts its own controls in the caption strip',
        (tester) async {
      // One strip of controls at the top of the window, not two stacked on
      // each other.
      await open(tester, app: buildApp(playing: true));

      Finder inChrome(Finder matching) => find.descendant(
            of: find.byType(WindowChrome),
            matching: matching,
          );

      // Closed: the strip carries nothing but the window's own buttons.
      expect(inChrome(find.byTooltip('Close now playing')), findsNothing);

      await tester.tap(find.byTooltip('Open now playing'));
      await settle(tester);

      // The song's name, which is what the strip says for this view now.
      expect(inChrome(find.text('Cross Separator')), findsOne);
      expect(inChrome(find.byTooltip('Close now playing')), findsOne);
      expect(inChrome(find.byTooltip('Hide the queue')), findsOne);
      // And nowhere else: the shade has no header of its own any more.
      expect(find.byTooltip('Close now playing'), findsOne);

      // Closing from the strip works.
      await tester.tap(inChrome(find.byTooltip('Close now playing')));
      await settle(tester);
      expect(inChrome(find.text('Cross Separator')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('content starts below the caption, not underneath it',
        (tester) async {
      await open(tester);

      // The section stack itself, rather than any text in it: "Albums" is
      // also a rail label, and the question here is purely where the content
      // area begins.
      expect(tester.getRect(find.byType(IndexedStack)).top,
          WindowChrome.height);
    });

    testWidgets(
        "an album page's blurred backdrop bleeds behind the caption "
        'strip instead of starting below it', (tester) async {
      await open(tester);

      // Still true for the grid behind it.
      expect(tester.getRect(find.byType(IndexedStack)).top,
          WindowChrome.height);

      await tester.tap(find.text('Antenna'));
      await settle(tester);

      // Zero, not WindowChrome.height: the backdrop now paints all the way
      // to the top, with only its own content (the title, Play/Shuffle row)
      // pushed down to clear the strip.
      expect(tester.getRect(find.byType(IndexedStack)).top, 0);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Back'));
      await settle(tester);

      // And restored once the bleeding page is gone.
      expect(tester.getRect(find.byType(IndexedStack)).top,
          WindowChrome.height);
    });

    testWidgets(
        'opening the shade over a bleeding page hides that page\'s own '
        'caption scrim', (tester) async {
      // The shade covers the whole window, including the strip, so a
      // bleeding page's frosted strip underneath it has nothing left to do
      // -- and no scrolling of its own can reach behind the shade's strip
      // either. Regression test: toggling the shade drives an
      // AnimationController directly, with no setState of its own, so a
      // scrim gated by a plain `if` in build() would only ever reflect
      // whatever it was the last time something else happened to rebuild
      // the shell -- stale, and still showing through once the shade opened.
      await open(tester, app: buildApp(playing: true));

      await tester.tap(find.text('Antenna'));
      await settle(tester);

      // Bleeding page, shade closed: its own backdrop plus its scrim.
      expect(find.byType(BackdropFilter), findsNWidgets(2));

      await tester.tap(find.byTooltip('Open now playing'));
      await settle(tester);

      // Shade open: the scrim is gone, leaving only the bleeding page's own
      // (now hidden behind the shade) backdrop and the shade's own.
      expect(find.byType(BackdropFilter), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        "a migrated view's own toolbar lives in the caption strip, not "
        'the view', (tester) async {
      // Albums opens by default: no need to navigate there first.
      await open(tester);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(AlbumsToolbar),
        ),
        findsOneWidget,
      );
      // Only the one copy -- the view itself no longer builds its own.
      expect(find.byType(AlbumsToolbar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.widgetWithText(TextField, 'Filter albums'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        "a migrated toolbar starts clear of the rail, not on top of it",
        (tester) async {
      await open(tester);

      final rail = tester.getRect(find.byType(NavigationRail));
      final toolbar = tester.getRect(find.byType(AlbumsToolbar));
      expect(
        toolbar.left,
        greaterThanOrEqualTo(rail.right),
        reason: "the toolbar's title must not land on the rail's own icon",
      );
    });

    testWidgets(
        'the window buttons stay pinned to the right edge with no content '
        'to push them there', (tester) async {
      // Songs has not been migrated yet, so its chrome content is null --
      // the case that used to leave the buttons stranded at the left edge.
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      final buttons = tester.getRect(find.byType(WindowCaptionButton).last);
      expect(buttons.right, moreOrLessEquals(1400, epsilon: 1));
    });

    testWidgets(
        "search's own field lives in the caption strip, not the page",
        (tester) async {
      await open(tester);
      await tester.tap(railItem('Search'));
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(SearchToolbar),
        ),
        findsOneWidget,
      );
      expect(find.byType(SearchToolbar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.widgetWithText(
            TextField,
            'An artist, a song, an album, a tag, a playlist',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'switching to search puts the caret in the field, ready to type',
        (tester) async {
      await open(tester);
      await tester.tap(railItem('Search'));
      await settle(tester);

      final field = tester.widget<SearchToolbar>(find.byType(SearchToolbar));
      expect(field.focusNode.hasFocus, isTrue);
    });

    testWidgets(
        "a detail page's back and edit controls live in the caption "
        'strip, not the page', (tester) async {
      await open(tester);
      await tester.tap(railItem('Artists'));
      await settle(tester);
      await tester.tap(find.text('PinocchioP').first);
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(ArtistDetailChrome),
        ),
        findsOneWidget,
      );
      expect(find.byType(ArtistDetailChrome), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byTooltip('Back'),
        ),
        findsOneWidget,
      );
      // Only the one copy -- the page itself no longer builds its own.
      expect(find.byTooltip('Back'), findsOneWidget);

      // Backing out from the chrome still works, and leaves the chrome
      // stack empty again rather than out of step with the page stack.
      await tester.tap(find.byTooltip('Back'));
      await settle(tester);
      expect(find.byType(ArtistDetailChrome), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        "a chrome-less page pushed on top does not desync the chrome "
        'stack from the page stack', (tester) async {
      // The credit review queue has not been migrated -- its chrome entry
      // is a null placeholder -- so popping out of it must consume exactly
      // that placeholder and land back on the section's own chrome, not
      // skip past it or double-pop.
      await open(tester, app: buildApp(pending: _pending));
      await tester.tap(railItem('Artists'));
      await settle(tester);
      expect(find.byType(ArtistsToolbar), findsOneWidget);

      await tester.tap(find.text('Review'));
      await settle(tester);
      expect(find.text('Credits to review'), findsOneWidget);
      expect(find.byType(ArtistsToolbar), findsNothing);

      await tester.tap(find.byTooltip('Back'));
      await settle(tester);

      expect(find.byType(ArtistsToolbar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        "an album page's back, add-to-playlist and sort controls live in "
        'the caption strip, not the page', (tester) async {
      await open(tester);
      await tester.tap(find.text('Antenna'));
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(AlbumDetailChrome),
        ),
        findsOneWidget,
      );
      expect(find.byType(AlbumDetailChrome), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byTooltip('Back'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byTooltip('Sort tracks'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Back'));
      await settle(tester);
      expect(find.byType(AlbumDetailChrome), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets("every migrated list view's toolbar lives in the caption "
        'strip, not the view', (tester) async {
      // One test for all four rather than four near-identical ones: same
      // shape as the Albums and Search cases above, just swept across the
      // rest of the rail.
      final cases = <String, Type>{
        'Songs': SongsToolbar,
        'Artists': ArtistsToolbar,
        'Tags': TagsToolbar,
        'Playlists': PlaylistsToolbar,
      };

      await open(tester);
      for (final MapEntry(key: label, value: toolbar) in cases.entries) {
        await tester.tap(railItem(label));
        await settle(tester);

        expect(
          find.descendant(
            of: find.byType(WindowChrome),
            matching: find.byWidgetPredicate((w) => w.runtimeType == toolbar),
          ),
          findsOneWidget,
          reason: '$label should show $toolbar in the caption strip',
        );
        expect(
          find.byWidgetPredicate((w) => w.runtimeType == toolbar),
          findsOneWidget,
          reason: '$toolbar should not also be built by the view itself',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets("settings' title is a static line in the caption strip",
        (tester) async {
      await open(tester);
      await tester.tap(settingsRailItem());
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.text('Settings'),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('the ready-to-play bar is a bare cover, and stays centred',
      (tester) async {
    // Something queued, nothing loaded. The label said "Ready to play" and the
    // row collapsed to the height of the play button, which then sat against
    // the top edge of the bar.
    await open(tester, app: buildApp(queuedOnly: true));

    expect(find.byType(PlayerBar), findsOne);
    expect(find.text('Ready to play'), findsNothing);
    expect(find.text('Nothing playing'), findsNothing);

    // A placeholder the size of a cover.
    expect(
      tester
          .widgetList<Artwork>(find.byType(Artwork))
          .where((a) => a.size == 56),
      isNotEmpty,
    );

    // Centred in the controls row, not riding its top edge. The row is the
    // bottom PlayerBar.height of the bar; the strip above it is the seek bar,
    // which is deliberately not part of this.
    final bar = tester.getRect(find.byType(PlayerBar));
    final play = tester.getRect(find.byTooltip('Play'));
    final controlsTop = bar.bottom - PlayerBar.height;
    expect(
      play.center.dy - controlsTop,
      moreOrLessEquals(bar.bottom - play.center.dy, epsilon: 2),
    );
    expect(tester.takeException(), isNull);
  });

  group('seek bar semantics', () {
    /// The seek bar's semantics value, as a screen reader would read it.
    String seekValue(WidgetTester tester) =>
        tester.getSemantics(find.bySemanticsLabel('Playback position')).value;

    testWidgets('the announced position is coarse, not per-frame',
        (tester) async {
      // The playhead moves twelve times a second and a Slider rebuilds its
      // semantics node on every value change. On Windows that outran the
      // accessibility bridge: moving the window to another monitor produced
      // around 155 "Nodes left pending by the update" errors and left the
      // bridge's tree out of step with Flutter's, which is the divergence that
      // used to end in a hard crash. It is also unlistenable.
      final handle = tester.ensureSemantics();

      // Driven through the stream the app actually reads, in one mount.
      // Swapping a provider override between pumps is not a path that happens
      // in the app, and Riverpod does not reliably pick it up.
      final positions = StreamController<Duration>.broadcast();
      addTearDown(positions.close);

      await open(tester, app: buildApp(playing: true, positions: positions.stream));

      positions.add(const Duration(seconds: 1));
      await settle(tester);
      final atOneSecond = seekValue(tester);
      expect(atOneSecond, contains('0:00'));

      // Three seconds later, the same announcement.
      positions.add(const Duration(seconds: 4));
      await settle(tester);
      expect(seekValue(tester), atOneSecond);

      // Past the step, a new one.
      positions.add(const Duration(seconds: 7));
      await settle(tester);
      expect(seekValue(tester), isNot(atOneSecond));
      expect(seekValue(tester), contains('0:05'));
      handle.dispose();
    });

    testWidgets('it is still a slider that can be seeked', (tester) async {
      // Coarsening the announcement must not cost the control itself.
      final handle = tester.ensureSemantics();

      await open(
        tester,
        app: buildApp(
          playing: true,
          positions: Stream.value(const Duration(seconds: 30)),
        ),
      );

      // hasAction lives on SemanticsData, not the node.
      final data = tester
          .getSemantics(find.bySemanticsLabel('Playback position'))
          .getSemanticsData();
      expect(data.flagsCollection.isSlider, isTrue);
      expect(data.hasAction(SemanticsAction.increase), isTrue);
      expect(data.hasAction(SemanticsAction.decrease), isTrue);
      expect(data.value, contains('3:22'), reason: 'the total should be read');
      handle.dispose();
    });
  });

  testWidgets('the player bar stays away until there is something to play',
      (tester) async {
    // Gone, not disabled: a permanent strip saying "Nothing playing" is a
    // control that does nothing, and clipping it to zero height would leave
    // every button in it as a zero-area node in the accessibility tree --
    // which is what crashed this app on the Windows accessibility bridge.
    await open(tester);
    expect(find.byType(PlayerBar), findsNothing);
    expect(find.byTooltip('Open now playing'), findsNothing);
  });

  testWidgets('the player bar rises into view when a track starts',
      (tester) async {
    await open(tester, app: buildApp(stageable: true));
    expect(find.byType(PlayerBar), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );
    (container.read(playerProvider.notifier) as _StageablePlayer).stageTrack();

    // Part-way through, the bar is present but not yet at full height: it is
    // sliding, not appearing.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final partial = tester.getSize(find.byType(PlayerBar));
    final partialVisible = tester.getRect(find.byType(SizeTransition)).height;
    expect(partialVisible, greaterThan(0));
    expect(partialVisible, lessThan(partial.height));

    await settle(tester);
    expect(find.byType(PlayerBar), findsOne);
    expect(find.byTooltip('Open now playing'), findsOne);
    expect(
      tester.getRect(find.byType(SizeTransition)).height,
      moreOrLessEquals(partial.height, epsilon: 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('an artist page groups its tracks by release', (tester) async {
    // The list is what gets queued, so scattering an album's running order
    // scatters playback with it.
    await open(tester, app: buildApp(playing: true));
    await tester.tap(railItem('Artists'));
    await settle(tester);
    await tester.tap(find.text('PinocchioP').first);
    await settle(tester);

    final list = tester.widget<TrackList>(find.byType(TrackList));
    expect(list.groupByAlbum, isTrue);
    expect(tester.takeException(), isNull);
    await capture(tester, 'artist');
  });

  testWidgets(
      'a release in the Releases strip grows on hover and offers a direct '
      'play button', (tester) async {
    await open(tester, app: buildApp());
    await tester.tap(railItem('Artists'));
    await settle(tester);
    await tester.tap(find.text('PinocchioP').first);
    await settle(tester);

    // "Antenna" appears twice on this page: once as the release tile's own
    // title, and again as the track list's per-album section header once it
    // groups by release. The tile carries its own key precisely so a test
    // can tell the two apart.
    final tileFinder = find.byKey(const ValueKey('release-1'));
    // The play button is a plain circular Material/InkWell, the same as the
    // album grid's own hover play button -- no tooltip, just the icon.
    final playIcon =
        find.descendant(of: tileFinder, matching: find.byIcon(Icons.play_arrow));
    AnimatedOpacity opacityOf(Finder finder) => tester.widget<AnimatedOpacity>(
          find.ancestor(of: finder, matching: find.byType(AnimatedOpacity)).first,
        );

    // At rest: no lift, and the button sits at zero opacity.
    expect(opacityOf(playIcon).opacity, 0);
    var scale = tester
        .widget<AnimatedScale>(
          find.descendant(of: tileFinder, matching: find.byType(AnimatedScale))
              .first,
        )
        .scale;
    expect(scale, 1);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(tileFinder));
    await tester.pumpAndSettle();

    scale = tester
        .widget<AnimatedScale>(
          find.descendant(of: tileFinder, matching: find.byType(AnimatedScale))
              .first,
        )
        .scale;
    expect(scale, greaterThan(1));
    expect(opacityOf(playIcon).opacity, 1);

    final playButton = find.ancestor(
      of: playIcon,
      matching: find.byType(InkWell),
    ).first;

    // Playing it does not open the album -- it is a shortcut around that,
    // not a way to get there.
    await tester.tap(playButton);
    await settle(tester);
    expect(find.byType(AlbumDetailView), findsNothing);
    expect(find.text('PinocchioP'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  group('an artist page keeps its actions next to the name', () {
    const bandcamp = LinkRow(
      id: 1,
      url: 'https://pinocchiop.bandcamp.com',
      kind: LinkKind.bandcamp,
    );
    const aTag = AttachedTag(
      id: 7,
      name: 'vocaloid',
      origin: TagOrigin.own,
    );

    Future<void> openArtist(WidgetTester tester, {Widget? app}) async {
      await open(tester, app: app ?? buildApp());
      await tester.tap(railItem('Artists'));
      await settle(tester);
      await tester.tap(find.text('PinocchioP').first);
      await settle(tester);
    }

    /// The opacity the hover-revealed action row is drawn at.
    double actionsOpacity(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.descendant(
            of: find.byType(TitleWithActions),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;

    testWidgets('edit and links sit by the name, not in the caption strip',
        (tester) async {
      await openArtist(tester);

      // Both are on the page, beside the artist's own name.
      expect(
        find.descendant(
          of: find.byType(TitleWithActions),
          matching: find.byTooltip('Edit this artist'),
        ),
        findsOneWidget,
      );
      // Nothing left them behind in the strip, which now holds only Back.
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byTooltip('Edit this artist'),
        ),
        findsNothing,
      );
      expect(find.byTooltip('Edit this artist'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('those actions stay out of sight until the row is hovered',
        (tester) async {
      await openArtist(tester);
      expect(actionsOpacity(tester), 0);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(TitleWithActions)));
      await tester.pumpAndSettle();

      expect(actionsOpacity(tester), 1);
    });

    testWidgets('a link is its own button in the tag line', (tester) async {
      // One icon per link rather than a menu: a glance says *where* an
      // artist can be found, and getting there is one click.
      await openArtist(
        tester,
        app: buildApp(artistLinks: const [bandcamp], attachedTags: const [aTag]),
      );

      expect(
        find.descendant(
          of: find.byType(TagLine),
          matching: find.byType(LinkIconButton),
        ),
        findsOneWidget,
      );
      // Before the tags, not after them.
      expect(
        tester.getCenter(find.byType(LinkIconButton)).dx,
        lessThan(tester.getCenter(find.text('vocaloid')).dx),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('with no links, the button by the name adds the first one',
        (tester) async {
      // Editing is always reachable from the running app, so the way in has
      // to survive having no links yet.
      await openArtist(tester);

      expect(find.byType(LinkIconButton), findsNothing);
      await tester.tap(find.byTooltip('Add a link'));
      await tester.pumpAndSettle();

      expect(find.text('Links'), findsOneWidget);
    });

    testWidgets('an untagged artist has no tag row, but a way to start one',
        (tester) async {
      await openArtist(tester);

      expect(find.byType(TagLine), findsNothing);
      expect(
        find.descendant(
          of: find.byType(TitleWithActions),
          matching: find.byTooltip('Add a tag'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a tagged artist shows the row and keeps the name button',
        (tester) async {
      // Two ways in, on purpose: the button by the name stays put so this row
      // does not rearrange itself as tags come and go.
      await openArtist(tester, app: buildApp(attachedTags: const [aTag]));

      expect(find.byType(TagLine), findsOneWidget);
      expect(find.text('vocaloid'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TitleWithActions),
          matching: find.byTooltip('Add a tag'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a link and a tag on the same line are the same height',
        (tester) async {
      // They sit side by side, so a badge two pixels short of the chip beside
      // it reads as a mistake.
      await openArtist(
        tester,
        app: buildApp(artistLinks: const [bandcamp], attachedTags: const [aTag]),
      );

      expect(
        tester.getSize(find.byType(LinkIconButton)).height,
        tester.getSize(find.byType(Chip)).height,
      );
    });

    testWidgets('rendering, for a look at the whole header', (tester) async {
      await openArtist(
        tester,
        app: buildApp(
          artistLinks: const [
            bandcamp,
            LinkRow(id: 2, url: 'https://pinocchiop.com', kind: LinkKind.website),
          ],
          attachedTags: const [aTag],
        ),
      );

      // Hovered, since the point of the shot is where the buttons land.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(TitleWithActions)));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await capture(tester, 'artist-header-actions');
    });
  });

  testWidgets('an untagged album has no tag row either', (tester) async {
    await open(tester);
    await tester.tap(find.text('Comic and Cosmic').first);
    await settle(tester);

    expect(find.byType(TagLine), findsNothing);
    expect(
      find.descendant(
        of: find.byType(TitleWithActions),
        matching: find.byTooltip('Add a tag'),
      ),
      findsOneWidget,
    );
    // And editing the album moved to the page, beside its title.
    expect(
      find.descendant(
        of: find.byType(WindowChrome),
        matching: find.byTooltip('Edit this album'),
      ),
      findsNothing,
    );
    expect(find.byTooltip('Edit this album'), findsOneWidget);
  });

  testWidgets('search groups what it found and leads with the best',
      (tester) async {
    await open(tester, app: buildApp(searchResults: _searchResults));
    await tester.tap(railItem('Search'));
    await settle(tester);

    // The one obvious answer, then everything by kind.
    expect(find.text('Top result'), findsOneWidget);
    expect(find.text('Camellia'), findsWidgets);
    expect(find.text('Artists'), findsWidgets);
    expect(find.text('Albums'), findsWidgets);
    expect(find.text('Songs'), findsWidgets);
    expect(find.text('Tags'), findsWidgets);
    expect(find.text('Playlists'), findsWidgets);
    expect(find.text('Cross Separator'), findsOneWidget);
    expect(find.text('Camellia mix'), findsOneWidget);

    // Eight more songs matched than are listed, and it says so rather than
    // letting six results read as all there is.
    expect(find.text('8 more'), findsOneWidget);

    expect(tester.takeException(), isNull);
    await capture(tester, '08-search');
  });

  testWidgets(
      "following a section's \"N more\" opens its full list with the same "
      'query already filtering it', (tester) async {
    await open(tester, app: buildApp(searchResults: _searchResults));
    await tester.tap(railItem('Search'));
    await settle(tester);

    await tester.tap(find.text('8 more'));
    await settle(tester);

    // Landed on Songs, not still on Search.
    expect(
      find.descendant(
        of: find.byType(WindowChrome),
        matching: find.byType(SongsToolbar),
      ),
      findsOneWidget,
    );
    // With the same query already in its filter field, so the "more" it
    // promised is actually there rather than an empty, unfiltered list.
    expect(find.widgetWithText(TextField, 'camellia'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening a result stays inside search', (tester) async {
    // Pushed onto the search section's own stack, so the way back is one tap
    // and the query is still there when you arrive.
    await open(tester, app: buildApp(searchResults: _searchResults));
    await tester.tap(railItem('Search'));
    await settle(tester);
    await tester.tap(find.text('Comic and Cosmic').first);
    await settle(tester);

    // Offstage, not gone: the pushed page covers it, and popping brings back
    // the results and the query rather than an empty field.
    expect(find.byType(SearchView, skipOffstage: false), findsOneWidget);
    expect(find.byType(AlbumDetailView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('copyrights', () {
    const madoka = CopyrightCard(
      id: 40,
      name: 'Puella Magi Madoka Magica',
      characterCount: 5,
      albumCount: 3,
      trackCount: 42,
    );
    const fate = CopyrightCard(id: 41, name: 'Fate/stay night', trackCount: 1);

    testWidgets('are a rail destination, between artists and tags',
        (tester) async {
      await open(tester);

      double top(IconData icon) => tester
          .getTopLeft(find.descendant(
            of: find.byType(NavigationRail),
            matching: find.byIcon(icon),
          ))
          .dy;
      expect(top(Icons.people_outline), lessThan(top(Icons.copyright_outlined)));
      expect(top(Icons.copyright_outlined), lessThan(top(Icons.label_outline)));
    });

    testWidgets('open from the rail onto a grid, with their own toolbar',
        (tester) async {
      await open(
        tester,
        app: buildApp(copyrights: const [madoka, fate]),
        section: LibrarySection.copyrights,
      );
      expect(tester.takeException(), isNull);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(CopyrightsToolbar),
        ),
        findsOneWidget,
      );
      expect(find.byType(CopyrightsView), findsOneWidget);
      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);
      expect(find.text('5 characters · 42 tracks'), findsOneWidget);
      expect(find.text('Fate/stay night'), findsOneWidget);
      expect(find.text('2 copyrights'), findsOneWidget);

      await capture(tester, '14-copyrights');
    });

    testWidgets('say what they are when there are none', (tester) async {
      await open(tester, section: LibrarySection.copyrights);

      expect(find.text('No copyrights yet'), findsOneWidget);
      expect(find.text('New copyright'), findsWidgets);
    });

    testWidgets('fit a small window with the rail, toolbar and all',
        (tester) async {
      // A title, a count, a filter, a sort menu and a button, in the least room
      // the window permits and beside the caption buttons.
      await open(
        tester,
        app: buildApp(copyrights: const [madoka, fate]),
        section: LibrarySection.copyrights,
        size: const Size(860, 620),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(CopyrightsToolbar), findsOneWidget);
      // The button is there, as an icon: the label is what the strip cannot
      // afford beside a filter, a sort menu and the caption buttons.
      expect(find.byTooltip('New copyright'), findsOneWidget);
      expect(find.text('New copyright'), findsNothing);
      expect(find.byTooltip('Sort'), findsOneWidget);
      expect(find.text('Puella Magi Madoka Magica'), findsOneWidget);

      await capture(tester, '15-copyrights-narrow');
    });

    testWidgets('open a page from a tile, and back again', (tester) async {
      await open(
        tester,
        app: buildApp(copyrights: const [madoka, fate]),
        section: LibrarySection.copyrights,
      );

      await tester.tap(find.text('Fate/stay night'));
      await settle(tester);
      expect(tester.takeException(), isNull);

      expect(find.byType(CopyrightDetailView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(CopyrightDetailChrome),
        ),
        findsOneWidget,
      );
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Edit this copyright'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await settle(tester);

      expect(find.byType(CopyrightsView), findsOneWidget);
      expect(find.byType(CopyrightDetailView), findsNothing);
    });

    testWidgets('can be edited from their page', (tester) async {
      await open(
        tester,
        app: buildApp(copyrights: const [fate]),
        section: LibrarySection.copyrights,
      );
      await tester.tap(find.text('Fate/stay night'));
      await settle(tester);

      await tester.tap(find.byTooltip('Edit this copyright'));
      await settle(tester);
      expect(tester.takeException(), isNull);

      expect(find.byType(CopyrightEditorView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(CopyrightEditorChrome),
        ),
        findsOneWidget,
      );
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('can be edited from the right-click menu on their tile',
        (tester) async {
      await open(
        tester,
        app: buildApp(copyrights: const [fate]),
        section: LibrarySection.copyrights,
      );

      await tester.tap(find.text('Fate/stay night'),
          buttons: kSecondaryMouseButton);
      await settle(tester);
      await tester.tap(find.text('Edit'));
      await settle(tester);

      expect(find.byType(CopyrightEditorView), findsOneWidget);
    });

    testWidgets("are in a search's results, and its \"N more\" opens the "
        'list with the query in its filter', (tester) async {
      await open(
        tester,
        app: buildApp(
          copyrights: const [madoka, fate],
          searchResults: const SearchResults(
            query: 'madoka',
            artists: [],
            albums: [],
            tracks: [],
            tags: [],
            playlists: [],
            copyrights: [madoka],
            totals: {SearchEntity.copyright: 4},
            truncated: false,
            best: null,
          ),
        ),
      );
      await tester.tap(railItem('Search'));
      await settle(tester);

      expect(find.text('Copyrights'), findsWidgets);
      expect(find.text('3 more'), findsOneWidget);

      await tester.tap(find.text('3 more'));
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.byType(CopyrightsToolbar),
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextField, 'madoka'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('open from a search result, staying inside search',
        (tester) async {
      await open(
        tester,
        app: buildApp(
          copyrights: const [madoka],
          searchResults: const SearchResults(
            query: 'madoka',
            artists: [],
            albums: [],
            tracks: [],
            tags: [],
            playlists: [],
            copyrights: [madoka],
            totals: {SearchEntity.copyright: 1},
            truncated: false,
            best: null,
          ),
        ),
      );
      await tester.tap(railItem('Search'));
      await settle(tester);

      await tester.tap(find.text('Puella Magi Madoka Magica').first);
      await settle(tester);

      expect(find.byType(CopyrightDetailView), findsOneWidget);
      expect(find.byType(SearchView, skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('search fits a small window with the rail', (tester) async {
    // Result rows carry art, a name, a context line and a chevron. That is a
    // lot of fixed width to fit beside a rail in 860 pixels.
    await open(
      tester,
      app: buildApp(searchResults: _searchResults),
      size: const Size(860, 620),
    );
    await tester.tap(railItem('Search'));
    await settle(tester);

    expect(find.text('Top result'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, '09-search-narrow');
  });

  testWidgets(
      'an album result offers a play button on hover, without leaving '
      'search', (tester) async {
    await open(tester, app: buildApp(searchResults: _searchResults));
    await tester.tap(railItem('Search'));
    await settle(tester);

    final rowFinder = find.ancestor(
      of: find.text('Comic and Cosmic'),
      matching: find.byType(InkWell),
    ).first;

    final playButton =
        find.descendant(of: rowFinder, matching: find.byTooltip('Play'));
    AnimatedOpacity opacityOf(Finder finder) => tester.widget<AnimatedOpacity>(
          find.ancestor(of: finder, matching: find.byType(AnimatedOpacity)).first,
        );

    // Built (so a screen reader can always reach it), but invisible at rest.
    expect(playButton, findsOneWidget);
    expect(opacityOf(playButton).opacity, 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(rowFinder));
    await tester.pumpAndSettle();

    expect(opacityOf(playButton).opacity, 1);

    await tester.tap(playButton);
    await settle(tester);

    // Still on search -- Play is a shortcut around opening the album, not a
    // way to get there.
    expect(find.byType(SearchView, skipOffstage: false), findsOneWidget);
    expect(find.byType(AlbumDetailView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('filtering a list', () {
    testWidgets('narrows the songs list and says how many are left',
        (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      expect(find.text('Tokyo Mannequin'), findsOneWidget);
      expect(find.text('Cross Separator'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter songs'),
        'cross',
      );
      await settle(tester);

      expect(find.text('Cross Separator'), findsOneWidget);
      expect(find.text('Tokyo Mannequin'), findsNothing);
      // The count follows the filter: "3 songs" above one row is a lie.
      expect(find.text('1 of 3 songs'), findsOneWidget);
    });

    testWidgets('finds an album by a title it also goes by', (tester) async {
      // The report this covers: an album filed under its Japanese title with
      // a "Weather Station" romanization alias was found by the Search view
      // and not by the albums grid's own filter box -- the same library
      // answering differently depending on which field you typed into.
      await open(tester, app: buildApp(albums: const [_antenna, _weatherStation]));

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter albums'),
        'Weather Station',
      );
      await settle(tester);

      expect(find.text('ウェザーステーション'), findsOneWidget);
      expect(find.text('Antenna'), findsNothing);
    });

    testWidgets('finds an artist by a name they also go by', (tester) async {
      // The point of aliases: somebody who types the Japanese name of an
      // artist filed under a romanised one is not making a mistake, and
      // finding nothing is not an answer.
      await open(tester);
      await tester.tap(railItem('Artists'));
      await settle(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter artists'),
        'ピノキオピー',
      );
      await settle(tester);

      expect(find.text('PinocchioP'), findsWidgets);
      expect(find.text('Camellia'), findsNothing);
    });

    testWidgets('matches an artist, not only a title', (tester) async {
      // A song is as likely to be looked for by who is on it.
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter songs'),
        'nanahira',
      );
      await settle(tester);

      expect(find.text('Cross Separator'), findsOneWidget);
      expect(find.text('Tokyo Mannequin'), findsNothing);
    });

    testWidgets('says so when it has hidden everything', (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter songs'),
        'zzzzz',
      );
      await settle(tester);

      expect(find.textContaining('No song matches'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('albums are filtered by title and by artist', (tester) async {
      await open(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter albums'),
        'comic',
      );
      await settle(tester);

      expect(find.text('Comic and Cosmic'), findsOneWidget);
      expect(find.text('Antenna'), findsNothing);
    });
  });

  group('selecting several things', () {
    /// Taps with a modifier held, the way a person does it.
    Future<void> tapWith(
      WidgetTester tester,
      LogicalKeyboardKey modifier,
      Finder target,
    ) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.tap(target);
      await tester.sendKeyUpEvent(modifier);
      await settle(tester);
    }

    testWidgets('ctrl-click selects, and the bulk actions appear',
        (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      // Nothing selected: no bar, and no interactive nodes for one either.
      expect(find.textContaining('selected'), findsNothing);

      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Tokyo Mannequin'),
      );

      expect(find.text('1 song selected'), findsOneWidget);
      expect(find.text('Tag'), findsOneWidget);
      expect(find.text('Playlist'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ctrl-click again unselects', (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Tokyo Mannequin'),
      );
      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Tokyo Mannequin'),
      );

      expect(find.textContaining('selected'), findsNothing);
    });

    testWidgets('shift-click takes everything between', (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Tokyo Mannequin'),
      );
      await tapWith(
        tester,
        LogicalKeyboardKey.shiftLeft,
        find.text('Cross Separator'),
      );

      // Three rows in the fixture, first to last.
      expect(find.text('3 songs selected'), findsOneWidget);
    });

    testWidgets('a plain click clears the selection and plays', (tester) async {
      // The rule that keeps every existing habit working: plain click does
      // what it always did.
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Tokyo Mannequin'),
      );
      expect(find.text('1 song selected'), findsOneWidget);

      await tester.tap(find.text('Motivation is Dead'));
      await settle(tester);

      expect(find.textContaining('selected'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('select all takes what the filter left', (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter songs'),
        'antenna',
      );
      await settle(tester);

      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Tokyo Mannequin'),
      );
      await tester.tap(find.text('Select all'));
      await settle(tester);

      // Two of the three fixture tracks are on Antenna.
      expect(find.text('2 songs selected'), findsOneWidget);
    });

    testWidgets('albums can be selected too', (tester) async {
      await open(tester);

      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Antenna'),
      );

      expect(find.text('1 album selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a selection belongs to its own list', (tester) async {
      // Selecting albums and switching to Songs must not leave songs
      // mysteriously selected.
      await open(tester);
      await tapWith(
        tester,
        LogicalKeyboardKey.controlLeft,
        find.text('Antenna'),
      );
      expect(find.text('1 album selected'), findsOneWidget);

      await tester.tap(railItem('Songs'));
      await settle(tester);
      expect(find.textContaining('song selected'), findsNothing);
    });
  });

  group('right-click menus', () {
    testWidgets('a song row offers the actions its buttons do', (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      final row = tester.getCenter(find.text('Tokyo Mannequin'));
      final gesture = await tester.startGesture(row, buttons: 2);
      await gesture.up();
      await settle(tester);

      expect(find.text('Play next'), findsOneWidget);
      expect(find.text('Add to the queue'), findsOneWidget);
      expect(find.text('Add to a playlist'), findsOneWidget);
      expect(find.text('Add a tag'), findsOneWidget);
      expect(find.text('Go to the album'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the hover buttons are still there', (tester) async {
      // Both, on purpose: the buttons are faster once you know them, a menu is
      // what someone tries first.
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      expect(find.byTooltip('Add to queue'), findsWidgets);
      expect(find.byTooltip('Play next'), findsWidgets);
    });

    testWidgets('right-clicking outside a selection narrows it to that row',
        (tester) async {
      await open(tester);
      await tester.tap(railItem('Songs'));
      await settle(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('Tokyo Mannequin'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Cross Separator')),
        buttons: 2,
      );
      await gesture.up();
      await settle(tester);

      // The menu acts on the row that was right-clicked, not on the one that
      // happened to be selected.
      expect(find.text('1 song selected'), findsOneWidget);
    });

    testWidgets('an album tile has a menu', (tester) async {
      await open(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Antenna')),
        buttons: 2,
      );
      await gesture.up();
      await settle(tester);

      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Add to the queue'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a search result reaches the file like any other song row',
        (tester) async {
      // Search was the one list of songs with no menu at all: finding a track
      // by name and then wanting its folder is an obvious pairing, and having
      // to go find the same row under Songs first is not an answer.
      await open(tester, app: buildApp(searchResults: _searchResults));
      await tester.tap(railItem('Search'));
      await settle(tester);

      // The song row itself, not a top-result card that could show the same
      // title above it.
      final row = find.descendant(
        of: find.byType(TrackTile),
        matching: find.text('Cross Separator'),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(row.first),
        buttons: 2,
      );
      await gesture.up();
      await settle(tester);

      expect(find.text('Open in Explorer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a queue row reaches the file too', (tester) async {
      await open(tester, app: buildApp(playing: true));
      await tester.tap(find.byTooltip('Open now playing'));
      await settle(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Kanraku').last),
        buttons: 2,
      );
      await gesture.up();
      await settle(tester);

      expect(find.text('Open in Explorer'), findsOneWidget);
      expect(find.text('Remove from the queue'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a queue row can open its track in the editor',
        (tester) async {
      // Every other list of songs offers this; the queue was the one place
      // that showed a track and had no way to fix its tags.
      await open(tester, app: buildApp(playing: true));
      await tester.tap(find.byTooltip('Open now playing'));
      await settle(tester);
      expect(find.byTooltip('Back'), findsNothing);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Kanraku').last),
        buttons: 2,
      );
      await gesture.up();
      await settle(tester);
      expect(find.text('Edit track'), findsOneWidget);

      await tester.tap(find.text('Edit track'));
      await settle(tester);

      // The shade comes down -- the editor is a page like any other, and
      // would open behind it where nobody could see it -- and the editor is
      // up, with its Back button in the caption strip.
      expect(find.text('Play queue'), findsNothing);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Unmounted while the test can still pump: the editor watches live
      // drift streams, whose cancellation leaves a timer the binding would
      // otherwise find still pending.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  });

  testWidgets(
      "an album tile's play button queues in track-number order, not "
      'alphabetical', (tester) async {
    // The report this covers: pressing the hover play button on a cover
    // queued its tracks alphabetically by title -- Motivation is Dead
    // before Tokyo Mannequin -- rather than the running order the album's
    // own page plays it in.
    await db.into(db.albums).insert(
          AlbumsCompanion.insert(
            id: const Value(1),
            title: 'Antenna',
            nameKey: 'antenna',
          ),
        );
    await (db.update(db.tracks)..where((t) => t.id.equals(1))).write(
      const TracksCompanion(
        albumId: Value(1),
        discNo: Value(1),
        trackNo: Value(1),
      ),
    );
    await (db.update(db.tracks)..where((t) => t.id.equals(2))).write(
      const TracksCompanion(
        albumId: Value(1),
        discNo: Value(1),
        trackNo: Value(2),
      ),
    );

    await open(tester);

    final tileFinder =
        find.ancestor(of: find.text('Antenna'), matching: find.byType(GestureDetector)).first;
    final playIcon =
        find.descendant(of: tileFinder, matching: find.byIcon(Icons.play_arrow));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(tileFinder));
    await tester.pumpAndSettle();

    final playButton =
        find.ancestor(of: playIcon, matching: find.byType(InkWell)).first;
    await tester.tap(playButton);
    await settle(tester);

    final container =
        ProviderScope.containerOf(tester.element(find.byType(AppShell)));
    final queued =
        container.read(playerProvider).queue.map((e) => e.trackId).toList();
    expect(queued, [1, 2]);
    expect(tester.takeException(), isNull);
  });

  group('a playback error', () {
    // Every fixture track here has no media_files row at all (see setUp),
    // so playing any of them takes the real failure path in
    // PlayerController._playAt without needing a track built specially for
    // it.
    Future<void> triggerError(WidgetTester tester) async {
      await ProviderScope.containerOf(tester.element(find.byType(AppShell)))
          .read(playerProvider.notifier)
          .playTrack(_allTracks.first.id);
      await settle(tester);
    }

    testWidgets('shows in the error colours from the theme, not the default',
        (tester) async {
      await open(tester);
      await triggerError(tester);

      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      final scheme = Theme.of(
        tester.element(find.byType(AppShell)),
      ).colorScheme;
      expect(snackBar.backgroundColor, scheme.errorContainer);

      final text = tester.widget<Text>(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('No playable file'),
        ),
      );
      expect(text.style?.color, scheme.onErrorContainer);
    });

    testWidgets('offers details, with a way to copy them', (tester) async {
      await open(tester);
      await triggerError(tester);

      await tester.tap(find.text('Details'));
      await settle(tester);

      expect(find.text('Playback error'), findsOneWidget);
      // The dialog's own content, not just the SnackBar's -- the short
      // message plus whatever the log had around it.
      expect(find.textContaining('No playable file'), findsWidgets);
      expect(find.widgetWithText(TextButton, 'Copy'), findsOneWidget);

      // Not asserting on the "Copied" confirmation that follows: it waits on
      // a real Clipboard platform-channel round trip, which -- like real
      // dart:io calls from a tap handler -- does not reliably resolve inside
      // a widget test's event loop. Tapping without a crash is what is
      // actually observable here; the copied text itself belongs in a plain,
      // non-widget test if it is ever worth pinning down further.
      await tester.tap(find.text('Copy'));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('the check on launch', () {
    const sick = LibraryWarnings(
      emptyAlbums: [
        EmptyAlbum(id: 1, title: 'Antenna'),
        EmptyAlbum(id: 2, title: 'Dream of the Wind'),
      ],
      missing: MissingSummary(tracks: 7, albums: 1, files: 7),
    );

    testWidgets('says what is wrong, without being asked', (tester) async {
      // The alternative is finding out by clicking a song and hearing
      // nothing, which is both the worst moment to learn it and the moment
      // the usual cause -- a drive not plugged in -- is least obvious.
      await open(tester, app: buildApp(warnings: sick));

      expect(
        find.text('Your library has 2 empty albums and 7 songs missing their files.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(SnackBarAction, 'Review'), findsOneWidget);
    });

    testWidgets('names only the kind of thing that is wrong', (tester) async {
      await open(
        tester,
        app: buildApp(
          warnings: const LibraryWarnings(
            missing: MissingSummary(tracks: 2, albums: 0, files: 2),
          ),
        ),
      );

      expect(find.text('Your library has 2 songs missing their files.'),
          findsOneWidget);
    });

    testWidgets('stays quiet when everything is where it should be',
        (tester) async {
      await open(tester);

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('can be closed', (tester) async {
      // Closable, because it is not urgent and a warning that cannot be put
      // away is one people learn to look past.
      await open(tester, app: buildApp(warnings: sick));
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.tap(find.descendant(
        of: find.byType(SnackBar),
        matching: find.byIcon(Icons.close),
      ));
      await settle(tester);

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('goes away by itself, so it never stands in front of the '
        'next thing the app has to say', (tester) async {
      await open(tester, app: buildApp(warnings: sick));
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.pump(const Duration(seconds: 16));
      await settle(tester);

      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a song that will not play is shown at once, not queued behind '
        'it', (tester) async {
      // The likeliest thing to do after hearing that files are missing is to
      // press play on one. Snack bars are shown one at a time, in the order they
      // were asked for, so without this the reason would wait its turn.
      await open(tester, app: buildApp(warnings: sick));
      expect(find.textContaining('Your library has'), findsOneWidget);

      await ProviderScope.containerOf(tester.element(find.byType(AppShell)))
          .read(playerProvider.notifier)
          .playTrack(_allTracks.first.id);
      await settle(tester);

      expect(find.textContaining('No playable file'), findsOneWidget);
      expect(find.textContaining('Your library has'), findsNothing);
    });

    testWidgets('Review goes to the Library tab of settings, where the '
        'warnings are handled', (tester) async {
      await open(tester, app: buildApp(warnings: sick));

      await tester.tap(find.widgetWithText(SnackBarAction, 'Review'));
      await settle(tester);

      expect(find.text('Handle warnings'), findsOneWidget);
      expect(find.text('2 empty albums'), findsOneWidget);
      expect(find.text('Music folders'), findsOneWidget,
          reason: 'the Library tab, not whichever tab settings opened on');
    });

    testWidgets('does not stay on top of the pages it appears over: no banner '
        'any more', (tester) async {
      await open(tester, app: buildApp(warnings: sick));

      expect(find.text('What to do'), findsNothing);
      expect(find.byTooltip('Not now'), findsNothing);
    });
  });

  group('home', () {
    testWidgets('the app opens on it, not on a library list', (tester) async {
      // A home page somebody has to go and find each time is one that does
      // not get curated, which is the whole point of it existing.
      await open(tester, section: LibrarySection.home);

      expect(find.text('Home'), findsWidgets);
      // Scoped to the caption strip: an empty home page offers the same
      // thing in its middle, and either alone would be a weaker claim.
      expect(
        find.descendant(
          of: find.byType(WindowChrome),
          matching: find.text('New section'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('lays out a grid, a nesting tile and a capped list',
        (tester) async {
      await open(
        tester,
        app: buildApp(home: _homeSections),
        section: LibrarySection.home,
      );

      expect(find.text('Pinned'), findsOneWidget);
      expect(find.text('Soundtracks'), findsOneWidget);
      // The list half, capped, with the rest reachable.
      expect(find.text('Played 9'), findsOneWidget);
      expect(find.text('Played 10'), findsNothing);
      expect(find.text('View all 12'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await capture(tester, '10-home');
    });

    testWidgets('a section header carries everything it needs, with no mode',
        (tester) async {
      // What replaced the arranging mode: a plus on hover, a right-click
      // menu, and a long press to move the whole section.
      await open(
        tester,
        app: buildApp(home: _homeSections),
        section: LibrarySection.home,
      );

      expect(find.byTooltip('Add items to "Pinned"'), findsOneWidget);
      expect(find.byTooltip('Collapse'), findsNWidgets(2));
      expect(find.text('Soundtracks'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await capture(tester, '11-home-sections');
    });

    testWidgets('an album can be carried to the home page from the grid',
        (tester) async {
      // The whole journey in one gesture: hold a cover in Albums, drag it to
      // the logo, which springs open onto Home, and drop it on a section.
      // It only works because every section lives in an IndexedStack and is
      // therefore still mounted -- the drag began in a view that is now
      // behind the one being dropped on.
      await open(tester, app: buildApp(home: _homeSections));
      expect(find.text('Antenna'), findsOneWidget, reason: 'starting in Albums');

      final cover = tester.getCenter(find.text('Antenna'));
      final gesture = await tester.startGesture(cover);
      await tester.pump(const Duration(milliseconds: 400));

      // Over the logo: it should switch sections without the drop.
      await gesture.moveTo(tester.getCenter(find.byKey(const Key('rail-home'))));
      await settle(tester);

      expect(find.text('Pinned'), findsOneWidget,
          reason: 'the logo sprang open onto Home mid-drag');

      await gesture.up();
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the logo does not swallow the drop itself', (tester) async {
      // It is a door, not a destination: letting go over it must not file the
      // album anywhere, because there is no section there to file it into.
      await open(tester, app: buildApp(home: _homeSections));

      final cover = tester.getCenter(find.text('Antenna'));
      final gesture = await tester.startGesture(cover);
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(tester.getCenter(find.byKey(const Key('rail-home'))));
      await settle(tester);
      await gesture.up();
      await settle(tester);

      // Four items were there before and four are there after.
      expect(find.text('Soundtracks'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    // A franchise pinned to the page, and the franchise itself in the library:
    // the page is fed a fixed list, the pages it opens are fed by the fakes.
    const fate = CopyrightCard(id: 41, name: 'Fate/stay night', trackCount: 1);
    final franchiseHome = <HomeSectionView>[
      HomeSectionView(
        id: 1,
        title: 'Pinned',
        layout: HomeLayout.grid,
        source: HomeSectionSource.curated,
        items: const [
          HomeItemView(
            id: 1,
            kind: HomeItemKind.copyright,
            title: 'Fate/stay night',
            subtitle: '1 track',
            refId: 41,
          ),
        ],
      ),
    ];

    testWidgets('a franchise tile opens its page, and Back returns to home',
        (tester) async {
      await open(
        tester,
        app: buildApp(home: franchiseHome, copyrights: const [fate]),
        section: LibrarySection.home,
      );

      await tester.tap(find.text('Fate/stay night'));
      await settle(tester);
      expect(tester.takeException(), isNull);

      expect(find.byType(CopyrightDetailView), findsOneWidget);
      expect(find.byTooltip('Edit this copyright'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await settle(tester);

      expect(find.byType(CopyrightDetailView), findsNothing);
      expect(find.text('Pinned'), findsOneWidget,
          reason: 'back on the home page it was opened from');
    });

    testWidgets('its right-click Edit opens the franchise editor',
        (tester) async {
      await open(
        tester,
        app: buildApp(home: franchiseHome, copyrights: const [fate]),
        section: LibrarySection.home,
      );

      await tester.tap(find.text('Fate/stay night'),
          buttons: kSecondaryMouseButton);
      await settle(tester);
      await tester.tap(find.text('Edit copyright'));
      await settle(tester);
      expect(tester.takeException(), isNull);

      expect(find.byType(CopyrightEditorView), findsOneWidget);
    });

    testWidgets('a franchise can be carried to the home page from its grid',
        (tester) async {
      // The same journey an album makes: hold it in Copyrights, take it to the
      // logo, which springs open onto Home mid-gesture, and let go.
      await open(
        tester,
        app: buildApp(home: franchiseHome, copyrights: const [fate]),
        section: LibrarySection.copyrights,
      );
      expect(find.byType(CopyrightsView), findsOneWidget);

      final gesture =
          await tester.startGesture(tester.getCenter(find.text('Fate/stay night')));
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.moveTo(tester.getCenter(find.byKey(const Key('rail-home'))));
      await settle(tester);

      expect(find.text('Pinned'), findsOneWidget,
          reason: 'the logo sprang open onto Home mid-drag');

      await gesture.up();
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('home is not also a rail destination', (tester) async {
      // Six labelled slots plus Settings is already a full rail; the mark
      // above them says "home" without spending a seventh.
      await open(tester, section: LibrarySection.home);

      expect(railItem('Home'), findsNothing);
      expect(railItem('Albums'), findsOneWidget);
    });
  });

  testWidgets('a small window with the rail does not overflow', (tester) async {
    // An overflow surfaces as an exception, which takeException catches.
    await open(tester, size: const Size(860, 620));
    expect(tester.takeException(), isNull);

    await capture(tester, '07-narrow');
  });

  // Near the end of the file, like the phone's: it loads a real font, and a
  // font once loaded stays for every test that comes after.
  group('in a small window on a computer', () {
    setUpAll(loadPhoneFonts);

    /// What Windows leaves inside the smallest window main() permits, either
    /// side of where the phone's layout stops, and a low wide one.
    const smallest = Size(392, 395);
    const sizes = [smallest, Size(719, 400), Size(720, 400), Size(859, 400), Size(1320, 400)];

    Future<void> openSmall(WidgetTester tester, Size size, [LibrarySection section = LibrarySection.home]) async {
      usePhoneScreen(tester, size);
      await open(
        tester,
        app: buildApp(playing: true, home: _homeSections, pending: _pending),
        size: size,
        section: LibrarySection.home,
      );
      if (section == LibrarySection.home) return;
      final sections = find.byKey(const Key('section-tabs'));
      final label = sections.evaluate().isEmpty
          ? (section == LibrarySection.settings ? settingsRailItem() : railItem(section.label))
          : find.descendant(of: sections, matching: find.text(section.label));
      await tester.ensureVisible(label.first);
      await settle(tester);
      await tester.tap(label.first);
      await settle(tester);
    }

    for (final size in sizes) {
      final name = '${size.width.toInt()}x${size.height.toInt()}';
      for (final language in const [AppLanguage.english, AppLanguage.french]) {
        testWidgets('everything fits $name in ${language.name}', (tester) async {
          appLanguage = language;
          addTearDown(() => appLanguage = AppLanguage.english);
          for (final section in LibrarySection.values) {
            await openSmall(tester, size, section);
            expect(tester.takeException(), isNull, reason: section.name);
            expect(find.byType(WindowCaptionButton), findsNWidgets(3));
            await capture(tester, 'window-$name-${language.name}-${section.name}');
            await tester.pumpWidget(const SizedBox());
          }

          await openSmall(tester, size, LibrarySection.albums);
          await tester.ensureVisible(find.text('Antenna').first);
          await settle(tester);
          await tester.tap(find.text('Antenna').first);
          await settle(tester);
          expect(find.byType(AlbumDetailView), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'an album');
          await capture(tester, 'window-$name-${language.name}-album');
          // Its name moves up into the title bar.
          await tester.drag(find.byType(AlbumDetailView), const Offset(0, -300));
          await settle(tester);
          expect(tester.takeException(), isNull, reason: 'an album, scrolled');
          final albumName = find.descendant(of: find.byType(CollapsedTitle), matching: find.text('Antenna'));
          expect(tester.getSize(albumName).width, greaterThan(70));
          await capture(tester, 'window-$name-${language.name}-album-scrolled');
          await tester.pumpWidget(const SizedBox());

          await openSmall(tester, size, LibrarySection.artists);
          await tester.ensureVisible(find.text('PinocchioP').last);
          await settle(tester);
          await tester.tap(find.text('PinocchioP').last);
          await settle(tester);
          expect(find.byType(ArtistDetailView), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'an artist');
          await capture(tester, 'window-$name-${language.name}-artist');
          // Its name moves up into the title bar.
          await tester.drag(find.byType(ArtistDetailView), const Offset(0, -300));
          await settle(tester);
          expect(tester.takeException(), isNull, reason: 'an artist, scrolled');
          final artistName = find.descendant(of: find.byType(CollapsedTitle), matching: find.text('PinocchioP'));
          expect(tester.getSize(artistName).width, greaterThan(70));
          await capture(tester, 'window-$name-${language.name}-artist-scrolled');
          await tester.pumpWidget(const SizedBox());

          await openSmall(tester, size);
          await tester.tap(find.descendant(of: find.byType(PlayerBar), matching: find.text('Cross Separator')));
          await settle(tester);
          expect(find.byType(NowPlayingView), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'now playing');
          await capture(tester, 'window-$name-${language.name}-playing');
          await tester.tap(find.byIcon(Icons.queue_music).first);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: 'the queue');
          await capture(tester, 'window-$name-${language.name}-queue');
        });
      }

      testWidgets('the volume slider has room $name', (tester) async {
        await openSmall(tester, size);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.byTooltip(tr('Mute'))));
        await settle(tester);
        final slider = find.byType(Slider).last;
        expect(tester.getSize(slider).width, greaterThan(60));
        expect(tester.takeException(), isNull);
        await capture(tester, 'window-$name-volume');
      });
    }

    testWidgets('the selected section stays in sight as the window narrows', (tester) async {
      await openSmall(tester, const Size(1000, 600), LibrarySection.settings);
      for (var width = 980.0; width >= smallest.width; width -= 21) {
        tester.view.physicalSize = Size(width, 600);
        await tester.binding.setSurfaceSize(Size(width, 600));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull, reason: '$width');
      }
      await settle(tester);
      final bar = find.byKey(const Key('section-tabs'));
      final label = find.descendant(of: bar, matching: find.text(LibrarySection.settings.label));
      expect(tester.getRect(label).right, lessThan(400));
    });

    testWidgets('crossing into the narrow layout on any section breaks nothing', (tester) async {
      await openSmall(tester, const Size(760, 600));
      // Settings first: its own tabs stay built, out of sight, after that.
      for (final section in [LibrarySection.settings, ...LibrarySection.values]) {
        final destination = section == LibrarySection.settings
            ? settingsRailItem()
            : section == LibrarySection.home
                ? find.byTooltip('Home').first
                : railItem(section.label);
        await tester.ensureVisible(destination);
        await tester.pump();
        await tester.tap(destination, warnIfMissed: false);
        await settle(tester);
        for (final width in [735.0, 721.0, 719.0, 712.0, 705.0, 698.0, 712.0, 735.0, 760.0]) {
          tester.view.physicalSize = Size(width, 600);
          await tester.binding.setSurfaceSize(Size(width, 600));
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.takeException(), isNull, reason: '${section.name} at $width');
        }
        await settle(tester);
        expect(tester.takeException(), isNull, reason: section.name);
      }
    });

    testWidgets('narrowing leaves the tabs of a section out of sight alone', (tester) async {
      await openSmall(tester, const Size(700, 600), LibrarySection.settings);
      final bar = find.byKey(const Key('section-tabs'));
      final songs = find.descendant(of: bar, matching: find.text(LibrarySection.songs.label));
      await tester.ensureVisible(songs);
      await settle(tester);
      await tester.tap(songs);
      await settle(tester);
      for (var width = 693.0; width > 600; width -= 7) {
        tester.view.physicalSize = Size(width, 600);
        await tester.binding.setSurfaceSize(Size(width, 600));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull, reason: '$width');
      }
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(tester.widget<TabBar>(bar).controller!.index, LibrarySection.tabDestinations.indexOf(LibrarySection.songs));
    });

    testWidgets('the bar of sections is as wide as the window', (tester) async {
      await openSmall(tester, const Size(719, 400));
      final bar = find.ancestor(of: find.byKey(const Key('section-tabs')), matching: find.byType(Material)).first;
      expect(tester.getSize(bar).width, 719);
    });

    testWidgets('pressing on a page\'s name moves the window', (tester) async {
      for (final section in [LibrarySection.songs, LibrarySection.settings, LibrarySection.home]) {
        await openSmall(tester, smallest, section);
        final name = find.descendant(of: find.byType(WindowChrome), matching: find.text(section.label));
        final hit = tester.hitTestOnBinding(tester.getCenter(name));
        final drag = tester.renderObject(find.byType(DragToMoveArea));
        expect(hit.path.any((entry) => entry.target == drag), isTrue, reason: section.label);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the wheel reaches the last section', (tester) async {
      await openSmall(tester, smallest);
      final bar = find.byKey(const Key('section-tabs'));
      final last = find.descendant(of: bar, matching: find.text(LibrarySection.tabDestinations.last.label));
      expect(tester.getCenter(last).dx, greaterThan(400));
      final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(tester.getCenter(bar));
      for (var i = 0; i < 12; i++) {
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
        await tester.pump();
      }
      expect(tester.getCenter(last).dx, lessThan(400));
      await tester.tap(last);
      await settle(tester);
      expect(find.byType(TabBar).evaluate().length, greaterThan(1), reason: 'settings has tabs of its own');

      // Back again by dragging, as a finger would.
      await tester.dragFrom(tester.getCenter(bar), const Offset(900, 0), kind: PointerDeviceKind.mouse);
      await settle(tester);
      expect(tester.getCenter(last).dx, greaterThan(400));
    });
  });

  // Last in the file: it loads a real font, and a font once loaded stays for
  // every test that comes after.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);
    setUp(() => debugTouch = true);
    tearDown(() => debugTouch = null);

    /// A tall phone, and the smallest one worth caring about.
    const sizes = {'phone': Size(411, 860), 'small': Size(360, 600)};

    final sectionTabs = find.byKey(const Key('section-tabs'));

    Finder barItem(String label) => find.descendant(of: sectionTabs, matching: find.text(label));

    /// Scrolls the tab into reach first, as a thumb would.
    Future<void> tapTab(WidgetTester tester, String label) async {
      await tester.ensureVisible(barItem(label));
      await settle(tester);
      await tester.tap(barItem(label));
      await settle(tester);
    }

    /// Which tab is selected, going by the bar itself.
    LibrarySection currentTab(WidgetTester tester) =>
        LibrarySection.tabDestinations[tester.widget<TabBar>(sectionTabs).controller!.index];

    /// The screen itself, not only the surface drawn on: which layout to use
    /// is read from the screen.
    void resize(WidgetTester tester, Size size) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
    }

    Future<void> openPhone(
      WidgetTester tester, {
      Widget? app,
      Size size = const Size(411, 860),
      LibrarySection section = LibrarySection.home,
    }) async {
      resize(tester, size);
      addTearDown(tester.view.reset);
      await open(tester, app: app, size: size, section: LibrarySection.home);
      if (section == LibrarySection.home) return;
      await tapTab(tester, section.label);
    }

    Widget fullApp({bool playing = true}) => buildApp(
          playing: playing,
          home: _homeSections,
          pending: _pending,
        );

    for (final MapEntry(key: name, value: size) in sizes.entries) {
      for (final section in LibrarySection.values) {
        testWidgets('${section.label} fits a $name screen', (tester) async {
          await openPhone(tester, app: fullApp(), size: size, section: section);
          expect(tester.takeException(), isNull);
          expect(find.byType(NavigationRail), findsNothing);
          expect(sectionTabs, findsOneWidget);
          await capture(tester, '$name-${section.name}');
        });
      }

      testWidgets('an album and an artist fit a $name screen', (tester) async {
        await openPhone(tester, app: fullApp(), size: size, section: LibrarySection.albums);
        await tester.tap(find.text('Antenna'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        await capture(tester, '$name-album-page');
        await tester.drag(find.byType(TrackList), const Offset(0, -260));
        await settle(tester);
        expect(tester.takeException(), isNull);
        await capture(tester, '$name-album-scrolled');

        await tapTab(tester, 'Artists');
        await tester.tap(find.text('PinocchioP').last);
        await settle(tester);
        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture(tester, '$name-artist-page');
      });

      // What a setting does is said in one line; the rest is behind its info
      // button. Paths and names are as long as they are.
      void longExplanations(WidgetTester tester, String tab) {
        for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
          final subtitle = tile.subtitle;
          if (subtitle is! Text || (subtitle.data?.contains(RegExp(r'[\\/]')) ?? false)) continue;
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: find.byWidget(subtitle), matching: find.byType(RichText)),
          );
          final line = paragraph.getFullHeightForCaret(const TextPosition(offset: 0));
          expect(paragraph.size.height, lessThan(line * 1.6), reason: '$tab: "${subtitle.data}" takes more than a line');
        }
      }

      testWidgets('every settings tab fits a $name screen', (tester) async {
        await openPhone(tester, app: fullApp(), size: size, section: LibrarySection.settings);
        for (final tab in ['Appearance', 'Library', 'Transfer', 'Feedback', 'About']) {
          final label = find.descendant(of: find.byType(TabBar), matching: find.text(tab));
          await tester.ensureVisible(label);
          await settle(tester);
          await tester.tap(label);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: tab);
          await capture(tester, '$name-settings-${tab.toLowerCase()}');
          longExplanations(tester, tab);
          for (var i = 0; i < 4; i++) {
            await tester.drag(find.byType(TabBarView).last, const Offset(0, -400));
            await settle(tester);
            expect(tester.takeException(), isNull, reason: '$tab, scrolled');
            longExplanations(tester, tab);
          }
          await capture(tester, '$name-settings-${tab.toLowerCase()}-end');
        }
      });

      testWidgets('now playing and its queue fit a $name screen', (tester) async {
        await openPhone(tester, app: fullApp(), size: size);
        await tester.tap(find.descendant(of: find.byType(PlayerBar), matching: find.text('Cross Separator')));
        await settle(tester);
        expect(tester.takeException(), isNull);
        // The bar of sections makes way, and the full transport arrives.
        expect(sectionTabs, findsNothing);
        expect(find.byTooltip('Shuffle the queue once'), findsOneWidget);
        // The cover, whatever was open beside it last time.
        expect(find.byKey(const Key('now-playing-details')), findsOneWidget);
        expect(find.descendant(of: find.byType(NowPlayingView), matching: find.byType(SpectrumBars)), findsOneWidget);
        await capture(tester, '$name-now-playing');

        await tester.tap(find.byIcon(Icons.queue_music).first);
        await settle(tester);
        expect(tester.takeException(), isNull);
        await capture(tester, '$name-queue');
      });

      testWidgets('filtering a list fits a $name screen', (tester) async {
        await openPhone(tester, app: fullApp(), size: size, section: LibrarySection.songs);
        await tester.tap(find.byTooltip('Filter songs'));
        await settle(tester);
        await tester.enterText(find.byType(TextField), 'motivation');
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Motivation is Dead'), findsOneWidget);
        expect(find.text('Tokyo Mannequin'), findsNothing);
        await capture(tester, '$name-filter');

        // Closing it gives the whole list back.
        await tester.tap(find.byTooltip('Close the filter'));
        await settle(tester);
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Songs'), findsWidgets);
      });
    }

    for (final section in LibrarySection.values) {
      testWidgets('${section.label} fits a phone held sideways', (tester) async {
        await openPhone(tester, app: fullApp(), section: section);
        resize(tester, const Size(860, 360));
        await tester.binding.setSurfaceSize(const Size(860, 360));
        await settle(tester);
        expect(tester.takeException(), isNull);
        await capture(tester, 'sideways-${section.name}');
      });
    }

    testWidgets('now playing fits a phone held sideways', (tester) async {
      await openPhone(tester, app: fullApp());
      await tester.tap(find.descendant(of: find.byType(PlayerBar), matching: find.text('Cross Separator')));
      await settle(tester);
      resize(tester, const Size(860, 360));
      await tester.binding.setSurfaceSize(const Size(860, 360));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.descendant(of: find.byType(NowPlayingView), matching: find.byType(SpectrumBars)), findsNothing);
      await capture(tester, 'sideways-now-playing');
    });

    testWidgets('held sideways it goes back to the rail, and keeps the page', (tester) async {
      await openPhone(tester, app: fullApp(), section: LibrarySection.albums);
      await tester.tap(find.text('Antenna'));
      await settle(tester);
      resize(tester, const Size(860, 411));
      await tester.binding.setSurfaceSize(const Size(860, 411));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(sectionTabs, findsNothing);
      expect(find.byType(AlbumDetailView), findsOneWidget);
      await capture(tester, 'sideways-album');
    });

    testWidgets('holding a song opens its menu, and Select starts a selection',
        (tester) async {
      await openPhone(tester, app: fullApp(playing: false), section: LibrarySection.songs);
      await tester.longPress(find.text('Tokyo Mannequin'));
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Play next'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'phone-menu');

      await tester.scrollUntilVisible(find.text('Select'), 80,
          scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)));
      await tester.tap(find.text('Select'));
      await settle(tester);
      expect(find.text('1 selected'), findsOneWidget);

      // A tap adds, for as long as something is selected.
      await tester.tap(find.text('Cross Separator'));
      await settle(tester);
      expect(find.text('2 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'phone-selection');

      // Back lets go of it, and stays where it was.
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.textContaining('selected'), findsNothing);
      expect(find.text('Tokyo Mannequin'), findsOneWidget);
    });

    testWidgets('a menu opened and dismissed leaves nothing selected', (tester) async {
      await openPhone(tester, app: fullApp(playing: false), section: LibrarySection.songs);
      await tester.tap(find.byTooltip('More').first);
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.tapAt(const Offset(200, 20));
      await settle(tester);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.textContaining('selected'), findsNothing);
    });

    testWidgets('holding something on the home page opens its menu', (tester) async {
      await openPhone(tester, app: fullApp(playing: false));
      // Pinned can be rearranged, so its tiles are picked up by a hold too.
      final press = await tester.startGesture(tester.getCenter(find.text('Antenna').first));
      await tester.pump(const Duration(milliseconds: 600));
      await press.up();
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, 'phone-home-menu');
    });

    testWidgets('a flick up opens now playing and a flick down closes it',
        (tester) async {
      await openPhone(tester, app: fullApp());
      await tester.fling(find.byType(PlayerBar), const Offset(0, -80), 900);
      await settle(tester);
      expect(find.byKey(const Key('now-playing-details')), findsOneWidget);
      await tester.fling(find.byKey(const Key('now-playing-details')), const Offset(0, 200), 900);
      await settle(tester);
      expect(find.byKey(const Key('now-playing-details')), findsNothing);
      expect(sectionTabs, findsOneWidget);
    });

    const left = Offset(-300, 0);
    const right = Offset(300, 0);
    Future<void> swipe(WidgetTester tester, Offset by, {Offset from = const Offset(205, 400)}) async {
      await tester.flingFrom(from, by, 1000);
      // A page takes its time coming to rest.
      await settle(tester);
      await settle(tester);
    }

    testWidgets('a swipe goes through every section and back', (tester) async {
      await openPhone(tester, app: fullApp());
      for (final section in LibrarySection.tabDestinations.skip(1)) {
        await swipe(tester, left);
        expect(currentTab(tester), section);
        expect(tester.takeException(), isNull, reason: section.label);
        // The tab it went to is on screen, wherever it is along the bar.
        final tab = tester.getRect(barItem(section.label));
        expect(tab.left >= 0 && tab.right <= 411, isTrue, reason: section.label);
      }
      // Settings is the last one, and has tabs of its own to swipe through:
      // they come first, and then the way back out.
      await swipe(tester, left);
      expect(find.text('Music folders'), findsWidgets);
      await swipe(tester, right);
      expect(currentTab(tester), LibrarySection.settings);
      for (final section in LibrarySection.tabDestinations.reversed.skip(1)) {
        await swipe(tester, right);
        expect(currentTab(tester), section);
      }
      await swipe(tester, right);
      expect(currentTab(tester), LibrarySection.home);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a swipe keeps what is open in a section', (tester) async {
      await openPhone(tester, app: fullApp(), section: LibrarySection.albums);
      await tester.tap(find.text('Antenna'));
      await settle(tester);
      await swipe(tester, left);
      expect(currentTab(tester), LibrarySection.songs);
      expect(find.byType(AlbumDetailView), findsNothing);
      await swipe(tester, right);
      expect(find.byType(AlbumDetailView), findsOneWidget);

      // And Back undoes the album before it leaves the section.
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(AlbumDetailView), findsNothing);
      expect(currentTab(tester), LibrarySection.albums);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(currentTab(tester), LibrarySection.home);
    });

    testWidgets('a row that scrolls sideways keeps the swipe for itself', (tester) async {
      await openPhone(tester, app: fullApp(), section: LibrarySection.settings);
      final row = tester.getCenter(find.descendant(of: find.byType(TabBar).first, matching: find.text('Transfer')));
      // To its end, past it, and back past its start.
      for (final by in [left, left, right, right, right]) {
        await swipe(tester, by, from: row);
        expect(currentTab(tester), LibrarySection.settings);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('an editor is not swiped away', (tester) async {
      await openPhone(tester, app: fullApp(), section: LibrarySection.albums);
      await tester.tap(find.text('Antenna'));
      await settle(tester);
      await tester.tap(find.byTooltip('Edit this album').first);
      await settle(tester);
      expect(find.byType(AlbumEditorView), findsOneWidget);
      await swipe(tester, left);
      expect(currentTab(tester), LibrarySection.albums);
      expect(find.byType(AlbumEditorView), findsOneWidget);

      // Unmounted while the test can still pump, as for the track editor above.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('a short drag springs back', (tester) async {
      await openPhone(tester, app: fullApp(), section: LibrarySection.albums);
      await tester.timedDragFrom(const Offset(205, 400), const Offset(-90, 0), const Duration(seconds: 1));
      await settle(tester);
      expect(currentTab(tester), LibrarySection.albums);
    });

    testWidgets('swiping to search leaves the keyboard down', (tester) async {
      await openPhone(tester, app: fullApp());
      await swipe(tester, left);
      expect(currentTab(tester), LibrarySection.search);
      expect(tester.testTextInput.isVisible, isFalse);
      // A tap means to type, and swiping away means to stop.
      await tapTab(tester, 'Songs');
      await tapTab(tester, 'Search');
      expect(tester.testTextInput.isVisible, isTrue);
      await swipe(tester, left);
      expect(currentTab(tester), LibrarySection.albums);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('the bars make way for the keyboard', (tester) async {
      await openPhone(tester, app: fullApp(), section: LibrarySection.search);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await settle(tester);
      expect(sectionTabs, findsNothing);
      expect(find.byType(PlayerBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
