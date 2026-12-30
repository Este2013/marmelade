import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/material.dart'
    show
        Brightness,
        Color,
        ColorScheme,
        DynamicSchemeVariant,
        FileImage,
        HSLColor,
        ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../core/experimental.dart';
import '../core/os/platform_support.dart' show hasMusicAccess;
import '../core/logging/app_log.dart';
import '../data/db/database.dart';
import '../data/indexer/library_indexer.dart';
import '../data/indexer/search_indexer.dart';
import '../data/repositories/copyright_repository.dart';
import '../data/repositories/part_repository.dart';
import '../data/repositories/version_repository.dart';
import '../data/repositories/duplicates_repository.dart';
import '../data/repositories/edit_repository.dart';
import '../data/repositories/empty_albums_repository.dart';
import '../data/repositories/library_repository.dart';
import '../data/repositories/library_warnings.dart';
import '../data/repositories/missing_files_repository.dart';
import '../data/repositories/lost_songs_repository.dart';
import '../data/repositories/lyrics_repository.dart';
import '../data/repositories/queue_repository.dart';
import '../data/repositories/playlist_repository.dart';
import '../data/repositories/review_repository.dart';
import '../data/repositories/search_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/smart_playlist_resolver.dart';
import '../data/repositories/snapshot_repository.dart';
import '../data/repositories/tag_repository.dart';
import '../data/transfer/bundle_audio.dart';
import '../data/transfer/library_exporter.dart';
import '../data/transfer/library_importer.dart';
import '../data/transfer/library_sync.dart';
import '../data/transfer/transfer_bundle.dart';
import '../data/transfer/transfer_report.dart';
import '../domain/models/copyright_map.dart';
import '../domain/models/copyright_parts.dart';
import '../domain/models/versions.dart';
import '../domain/models/home_views.dart';
import '../domain/models/library_views.dart';
import '../data/repositories/home_repository.dart';
import '../features/home/home_drag.dart';
import 'theme/app_theme.dart' show marmeladeSeed;
import 'theme/theme_settings.dart';
import '../services/art/art_store.dart';
import '../widgets/artwork.dart' show ArtworkFilterQuality, ArtworkRenderSettings;
import '../services/art/embedded_picture.dart';
import '../services/art/favicon_service.dart';
import '../services/art/link_artwork_service.dart';
import '../services/art/remote_pictures.dart';
import '../core/changelog/changelog.dart';
import '../services/updates/changelog_service.dart';
import '../services/updates/update_service.dart';
import '../services/audio/playback_engine.dart';
import '../services/audio/player_controller.dart';
import '../services/audio/soloud_engine.dart';

/// The open database.
///
/// Overridden in `main` with an instance opened before the first frame, so no
/// screen has to render a loading state for something that is always available.
final databaseProvider = Provider<MarmeladeDatabase>(
  (ref) => throw StateError('databaseProvider must be overridden in main()'),
);

/// The artwork store.
final artStoreProvider = Provider<ArtStore>(
  (ref) => throw StateError('artStoreProvider must be overridden in main()'),
);

/// The audio engine.
///
/// Overridden in `main` with the same instance the player drives. Creating one
/// here and another for the player would open two output devices and leave the
/// visualiser reading a mixer nothing is playing to.
final playbackEngineProvider = Provider<PlaybackEngine>(
  (ref) => throw StateError('playbackEngineProvider must be overridden'),
);

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => LibraryRepository(ref.watch(databaseProvider)),
);

final queueRepositoryProvider = Provider<QueueRepository>(
  (ref) => QueueRepository(ref.watch(databaseProvider)),
);

final searchIndexerProvider = Provider<SearchIndexer>(
  (ref) => SearchIndexer(ref.watch(databaseProvider)),
);

final editRepositoryProvider = Provider<EditRepository>(
  (ref) => EditRepository(
    db: ref.watch(databaseProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
    artStore: ref.watch(artStoreProvider),
  ),
);

/// One artist with everything the editor shows, refreshed as it is edited.
final artistEditProvider =
    StreamProvider.family<ArtistEdit?, int>((ref, artistId) {
  return ref.watch(editRepositoryProvider).watchArtist(artistId);
});

final albumEditProvider =
    StreamProvider.family<AlbumEdit?, int>((ref, albumId) {
  return ref.watch(editRepositoryProvider).watchAlbum(albumId);
});

final trackEditProvider =
    StreamProvider.family<TrackEdit?, int>((ref, trackId) {
  return ref.watch(editRepositoryProvider).watchTrack(trackId);
});

/// Every raw stage of a track's own artwork fallback, for the picture
/// section's chain of cards.
final trackArtworkChainProvider =
    StreamProvider.family<TrackArtworkChain?, int>((ref, trackId) {
  return ref.watch(editRepositoryProvider).watchTrackArtworkChain(trackId);
});

/// Resolves smart playlists.
///
/// The type is written out rather than inferred, and so are its two neighbours:
/// search hydrates playlist results, playlists resolve through search, and Dart
/// cannot infer a type through that ring even though the runtime dependency is
/// broken by the lazy read below.
final Provider<SmartPlaylistResolver> smartPlaylistResolverProvider = Provider(
  (ref) => SmartPlaylistResolver(
    db: ref.watch(databaseProvider),
    // Read when a query runs, not when this is built: search hydrates playlist
    // results, so watching it here would close a construction cycle.
    searchTracks: (query, {int limit = 20000}) =>
        ref.read(searchRepositoryProvider).trackIdsMatching(query, limit: limit),
  ),
);

final Provider<PlaylistRepository> playlistRepositoryProvider = Provider(
  (ref) => PlaylistRepository(
    db: ref.watch(databaseProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
    smart: ref.watch(smartPlaylistResolverProvider),
  ),
);

final homeRepositoryProvider = Provider<HomeRepository>(
  (ref) => HomeRepository(
    ref.watch(databaseProvider),
    artStore: ref.watch(artStoreProvider),
  ),
);

/// The home page, as sections with their items already resolved.
final homeProvider = StreamProvider<List<HomeSectionView>>((ref) {
  return ref.watch(homeRepositoryProvider).watchHome();
});

/// Asks the home page to scroll back to the top.
///
/// A signal, not a value: what matters is that something just landed up
/// there, not what. Lives in a provider because the thing that creates a
/// section is in the window's title bar and the thing that scrolls is the
/// page, and they share no ancestor closer than the shell.
final homeScrollToTopProvider =
    NotifierProvider<HomeScrollToTop, int>(HomeScrollToTop.new);

class HomeScrollToTop extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

/// What is currently being dragged toward the home page, if anything.
///
/// Lives above the page because three unrelated parts of the tree need it:
/// the logo in the rail, which lights up and switches sections when a drag
/// comes near; the gaps between sections, which only exist while something is
/// in flight; and the tiles themselves. Passing it between those would mean
/// threading it through the whole shell.
final homeDragProvider = NotifierProvider<HomeDragState, HomeDrag?>(
  HomeDragState.new,
);

class HomeDragState extends Notifier<HomeDrag?> {
  @override
  HomeDrag? build() => null;

  void start(HomeDrag dragged) => state = dragged;
  void stop() => state = null;
}

/// Resolves a search item into the items it currently matches.
///
/// One place, used by both halves: the collection panel shows these and
/// playing the search queues whatever playing each of them would. That is
/// what keeps "what it shows" and "what it plays" the same list -- the rule
/// is applied once and both read the answer.
///
/// In three steps, each of which only ever narrows or reorders the one before:
/// what the rule finds, minus what is already beside it when the search asks
/// to leave that out, gathered under headings when it asks for those. Taking
/// them in that order is not arbitrary -- a heading made from something that
/// was then removed would be a heading over nothing.
final homeQueryItemsProvider =
    Provider<Future<List<HomeItemView>> Function(HomeItemView)>((ref) {
  /// Every item the rule implies, in the order its sort gave, and nothing
  /// else done to it. Also what the searches *above* another are asked for
  /// when it leaves out duplicates: what they find, not what they show.
  Future<List<HomeItemView>> found(HomeItemView item) async {
    final query = item.query;
    if (query == null || query.trim().isEmpty) return const [];
    final tracks =
        await ref.read(smartPlaylistResolverProvider).resolve(query);
    if (tracks.isEmpty) return const [];

    final home = ref.read(homeRepositoryProvider);
    final section = item.sectionId;
    final sort = item.querySort;
    final back = item.queryInverted;
    return switch (item.queryType) {
      HomeQueryType.track =>
        home.trackItems(tracks, section, sort: sort, inverted: back),
      HomeQueryType.album =>
        home.albumItemsFor(tracks, section, sort: sort, inverted: back),
      HomeQueryType.artist =>
        home.artistItemsFor(tracks, section, sort: sort, inverted: back),
      HomeQueryType.playlist =>
        home.playlistItemsFor(tracks, section, sort: sort, inverted: back),
      // Everything the query implies, by kind. Broad on purpose -- there are
      // four narrower options for anybody who wants one. The sort applies
      // within each kind rather than across them: there is no order that
      // interleaves an album with an artist meaningfully -- and for the same
      // reason reversing turns each run around where it stands, rather than
      // putting the songs before the albums.
      HomeQueryType.any => [
          ...await home.albumItemsFor(tracks, section,
              sort: sort, inverted: back),
          ...await home.artistItemsFor(tracks, section,
              sort: sort, inverted: back),
          ...await home.trackItems(tracks, section, sort: sort, inverted: back),
        ],
    };
  }

  /// What already sits beside [search], by identity.
  ///
  /// Everything placed by hand in the same container counts, above the search
  /// or below it, and however deep inside a collection beside it: a
  /// hand-picked album is on the page whichever side of the rule it was put.
  /// Searches are different -- only those *above* count, collections above
  /// included, and only for what they found. Counting the ones below too would
  /// have two rules each leaving out the other's answers and finding nothing at
  /// all. See [neighboursOf] for exactly who counts.
  ///
  /// The container comes from the page as it was last read, so this needs no
  /// extra parameter at any of the places a search is resolved from.
  Future<Set<String>> beside(HomeItemView search) async {
    final siblings = ref.read(homeProvider).value?.siblingsOf(search.id);
    if (siblings == null) return const {};

    final near = neighboursOf(search, siblings);
    final taken = {...near.placed};
    for (final other in near.searches) {
      for (final one in await found(other)) {
        taken.add(one.identity);
      }
    }
    return taken;
  }

  return (item) async {
    var items = await found(item);
    if (items.isEmpty) return items;

    if (item.queryExcludeDuplicates) {
      final taken = await beside(item);
      if (taken.isNotEmpty) {
        items = [
          for (final one in items)
            if (!taken.contains(one.identity)) one,
        ];
      }
    }

    // A grouping the type cannot be gathered by is ignored rather than
    // applied badly: the column may hold one from before the type changed.
    final group = HomeQueryGroup.forType(item.queryType).contains(item.queryGroup)
        ? item.queryGroup
        : HomeQueryGroup.none;
    return ref.read(homeRepositoryProvider).grouped(items, group);
  };
});

/// Resolves one home item to every track playing it would queue, in order.
///
/// Exposed as a provider returning a function rather than as a bare top-level
/// function because three of the seven kinds are answered by other repositories
/// -- a playlist by the playlist repository, a query by the smart resolver, a
/// franchise by the library's own song list -- and a repository reaching across
/// to those would be the wrong seam. It is
/// self-recursive: a collection is defined by what is inside it, and that can be
/// more collections.
final homeTracksProvider =
    Provider<Future<List<int>> Function(HomeItemView)>((ref) {
  late final Future<List<int>> Function(HomeItemView) resolve;
  resolve = (item) async {
    switch (item.kind) {
      case HomeItemKind.track:
        return item.refId == null ? const <int>[] : [item.refId!];
      case HomeItemKind.album:
        return item.refId == null
            ? const <int>[]
            : ref.read(homeRepositoryProvider).tracksOfAlbum(item.refId!);
      case HomeItemKind.artist:
        return item.refId == null
            ? const <int>[]
            : ref.read(homeRepositoryProvider).tracksOfArtist(item.refId!);
      case HomeItemKind.copyright:
        if (item.refId == null) return const <int>[];
        // The franchise page's own list, in the order its Play all uses, rather
        // than a second query that would have to be kept in step with it: a song
        // is in a franchise by three routes (its own filing, its album's, or a
        // character credited on it), and the library's list is the one place
        // that knows them all.
        final songs = await ref
            .read(libraryRepositoryProvider)
            .watchTracks(
              copyrightId: item.refId!,
              sort: LibrarySort.albumThenTrack,
            )
            .first;
        return [for (final song in songs) song.id];
      case HomeItemKind.playlist:
        return item.refId == null
            ? const <int>[]
            : ref.read(playlistRepositoryProvider).resolveTrackIds(item.refId!);
      case HomeItemKind.query:
        // Through the items it produces rather than straight to the tracks it
        // matched: "albums where X" shows whole albums, so playing it has to
        // play those albums rather than only the songs that tripped the rule.
        final seen = <int>{};
        for (final produced in await ref.read(homeQueryItemsProvider)(item)) {
          seen.addAll(await resolve(produced));
        }
        return seen.toList();
      case HomeItemKind.collection:
        // Children in the order they are shown, de-duplicated: the same album
        // sitting in two sub-collections should not play twice through.
        final seen = <int>{};
        for (final child in item.children) {
          seen.addAll(await resolve(child));
        }
        return seen.toList();
    }
  };
  return resolve;
});

/// Every playlist, flattened into tree order.
final playlistsProvider = StreamProvider<List<PlaylistCard>>((ref) {
  return _unlessIndexing(
    ref,
    () => ref.watch(playlistRepositoryProvider).watchPlaylists(),
  );
});

final playlistProvider =
    StreamProvider.family<PlaylistCard?, int>((ref, playlistId) {
  return ref.watch(playlistRepositoryProvider).watchPlaylist(playlistId);
});

/// One playlist's own rows: its tracks and the playlists it includes.
final playlistEntriesProvider =
    StreamProvider.family<List<PlaylistEntry>, int>((ref, playlistId) {
  return ref.watch(playlistRepositoryProvider).watchEntries(playlistId);
});

/// Every "included playlist" edge, for nesting them under whatever includes
/// them in the main playlists view.
final playlistInclusionsProvider =
    StreamProvider<List<PlaylistInclusion>>((ref) {
  return ref.watch(playlistRepositoryProvider).watchInclusions();
});

/// A playlist's tracks: its rows, its nested playlists, or its query.
final playlistTracksProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, playlistId) {
  final repository = ref.watch(playlistRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  // Watched, not read: a smart playlist has no rows of its own, so entries
  // alone would never fire for it. Editing its query changes the playlist row,
  // which is what this picks up. (A scan that adds matching tracks refreshes
  // through the indexing guard, not through here.)
  ref.watch(playlistProvider(playlistId));
  return repository.watchEntries(playlistId).asyncMap((_) async {
    final ids = await repository.resolveContents(playlistId);
    // Membership first, then the order the playlist asks for. Two steps because
    // ordering needs track data -- titles, years, ratings -- that the playlist
    // tables do not have.
    final ordered = await repository.applyOrder(
      playlistId,
      ids,
      sortBy: repository.sortTrackIds,
    );
    return library.tracksByIds(ordered);
  });
});

/// The tracks a queried playlist explicitly keeps out.
final playlistExclusionsProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, playlistId) {
  final repository = ref.watch(playlistRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  return repository
      .watchExclusions(playlistId)
      .asyncMap(library.tracksByIds);
});

/// How much the search index holds, for the maintenance tile.
final searchIndexCountsProvider =
    FutureProvider<({int tokens, int trigrams})>((ref) {
  return ref.watch(searchIndexerProvider).counts();
});

final Provider<SearchRepository> searchRepositoryProvider = Provider(
  (ref) => SearchRepository(
    db: ref.watch(databaseProvider),
    library: ref.watch(libraryRepositoryProvider),
    tags: ref.watch(tagRepositoryProvider),
    playlists: ref.watch(playlistRepositoryProvider),
    copyrights: ref.watch(copyrightRepositoryProvider),
    // Read when a query runs, not when this is built: the resolver's own word
    // half runs through this repository, so watching it here would close the
    // same construction cycle [smartPlaylistResolverProvider] avoids above.
    resolveAdvanced: (query, {int limit = 20000}) =>
        ref.read(smartPlaylistResolverProvider).resolve(query, limit: limit),
  ),
);

/// What is currently typed in the search field.
///
/// Held here rather than in the view so the field survives navigating away and
/// back, and so a shortcut from anywhere can put a query in it.
final searchQueryProvider =
    NotifierProvider<ViewSetting<String>, String>(() => ViewSetting(''));

/// The results for what is typed, one search per pause in typing.
///
/// Debounced here rather than in the field: every widget that can change the
/// query would otherwise need its own timer, and they would disagree.
final searchResultsProvider = FutureProvider<SearchResults>((ref) async {
  final query = ref.watch(searchQueryProvider);
  if (searchTerms(query).isEmpty) return SearchResults.empty(query);

  // A keystroke disposes this build. Waiting first, then checking, collapses a
  // burst of typing into the one search that matters.
  var superseded = false;
  ref.onDispose(() => superseded = true);
  await Future<void>.delayed(const Duration(milliseconds: 160));
  if (superseded) return SearchResults.empty(query);

  return ref.watch(searchRepositoryProvider).search(query);
});

final reviewRepositoryProvider = Provider<ReviewRepository>(
  (ref) => ReviewRepository(
    db: ref.watch(databaseProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
  ),
);

/// Credits the resolver would not decide on, grouped by the string itself.
final pendingCreditsProvider =
    StreamProvider<List<PendingCreditGroup>>((ref) {
  return _unlessIndexing(
    ref,
    () => ref.watch(reviewRepositoryProvider).watchPending(),
  );
});

/// How many credits are waiting, for the rail badge.
///
/// Deliberately not derived from [pendingCreditsProvider]: the badge is always
/// mounted, and a count is one cheap row where the full list is a join over
/// every parked credit.
final pendingCreditCountProvider = StreamProvider<int>((ref) {
  return _unlessIndexing(
    ref,
    () => ref.watch(reviewRepositoryProvider).watchPendingCount(),
  );
});

final libraryIndexerProvider = Provider<LibraryIndexer>(
  (ref) => LibraryIndexer(
    db: ref.watch(databaseProvider),
    artStore: ref.watch(artStoreProvider),
  ),
);

/// The player, with its queue.
final playerProvider =
    NotifierProvider<PlayerController, PlayerSnapshot>(() => throw StateError(
          'playerProvider must be overridden in main()',
        ));

/// Reads the picture a linked page shows for itself.
///
/// Kept as a provider so a test can hand the picker a fake instead of
/// reaching the network, and so the one HTTP client is shared.
final linkArtworkServiceProvider = Provider<LinkArtworkService>((ref) {
  final service = LinkArtworkService();
  ref.onDispose(service.dispose);
  return service;
});

/// Fetches a website link's favicon. A provider so a test can hand over an
/// icon, or none, without reaching the network.
final faviconServiceProvider = Provider<FaviconService>((ref) {
  final service = FaviconService();
  ref.onDispose(service.dispose);
  return service;
});

/// The favicon of the page at a website link's URL, or null when it has none.
///
/// Kept for the rest of the session, so a page of links asks each site once
/// rather than every time an artist page is opened. Not stored on disk: a
/// site's icon changes, and one request per site per session is cheap.
final faviconProvider = FutureProvider.family<Uint8List?, String>((ref, url) {
  return ref.watch(faviconServiceProvider).fetch(url);
});

/// Reads the cover inside an album's or a song's own music files. A provider
/// so a test can hand over a picture without a real music file to parse.
final embeddedPictureReaderProvider = Provider<EmbeddedPictureReader>(
  (ref) => EmbeddedPictureReader(ref.watch(databaseProvider)),
);

/// Fetches and squares pictures for apps' changes, guarded against local
/// addresses. A provider so tests can hand back pictures without a network.
final remotePicturesProvider = Provider<RemotePictures>((ref) {
  final pictures = RemotePictures();
  ref.onDispose(pictures.close);
  return pictures;
});

/// Resolves an artwork path from the store into a file.
///
/// Returns null for a missing path or a file that has gone, so widgets can
/// treat "no artwork" and "artwork we cannot read" the same way.
final artworkFileProvider = Provider.family<File?, String?>((ref, storedPath) {
  if (storedPath == null || storedPath.isEmpty) return null;
  final store = ref.watch(artStoreProvider);
  final file = store.fileFor(storedPath);
  return file.existsSync() ? file : null;
});

/// What the artwork-rendering settings currently say.
///
/// Same shape as [ThemeSettings]: the default is returned immediately so a
/// cover can be drawn on the first frame, and the stored values replace it a
/// moment later once they have been read back.
class ArtworkRenderSettingsNotifier extends Notifier<ArtworkRenderSettings> {
  @override
  ArtworkRenderSettings build() {
    Future.microtask(_load);
    return const ArtworkRenderSettings();
  }

  SettingsRepository get _settings => ref.read(settingsRepositoryProvider);

  Future<void> _load() async {
    try {
      final quality = await _settings.get(
        SettingKeys.artworkFilterQuality,
        ArtworkFilterQuality.medium.name,
      );
      final fullResolution =
          await _settings.get(SettingKeys.artworkFullResolution, false);
      // This provider is read from every [Artwork], including in widget
      // tests that mount one without a real database behind it -- there is
      // nothing to persist a setting to there, and the default this already
      // returned is the right answer.
      if (!ref.mounted) return;
      state = ArtworkRenderSettings(
        filterQuality: ArtworkFilterQuality.of(quality),
        decodeAtFullResolution: fullResolution,
      );
    } catch (_) {
      // Same reasoning: no database means no settings to load, not a crash.
    }
  }

  Future<void> setFilterQuality(ArtworkFilterQuality quality) async {
    state = state.copyWith(filterQuality: quality);
    await _settings.set(SettingKeys.artworkFilterQuality, quality.name);
  }

  Future<void> setFullResolution(bool value) async {
    state = state.copyWith(decodeAtFullResolution: value);
    await _settings.set(SettingKeys.artworkFullResolution, value);
  }
}

final artworkRenderSettingsProvider = NotifierProvider<
    ArtworkRenderSettingsNotifier, ArtworkRenderSettings>(
  ArtworkRenderSettingsNotifier.new,
);

/// A colour scheme drawn out of one piece of artwork.
///
/// Keyed by the picture *and* the brightness, so switching between light and
/// dark does not hand back a scheme built for the other one. Cached per
/// artwork by the family itself, which matters: quantising an image is not
/// something to redo on every rebuild of a bar that rebuilds several times a
/// second while the playhead moves.
final artworkSchemeProvider = FutureProvider.family<ColorScheme?,
    ({String path, Brightness brightness})>((ref, key) async {
  final file = ref.watch(artworkFileProvider(key.path));
  if (file == null) return null;
  return ColorScheme.fromImageProvider(
    provider: FileImage(file),
    brightness: key.brightness,
    // The same settings the rest of the app is built with. This scheme only
    // exists to have its primary read back out as a seed, so deriving it any
    // other way would hand the app a hue from a palette it is not using.
    contrastLevel: ref.watch(themeSettingsProvider).contrast.value,
    dynamicSchemeVariant: ref.watch(themeSettingsProvider).variant.variant,
  );
});

/// Whether blurred artwork turns with the palette style.
///
/// On, since it is what makes a rotated palette read as one idea rather than
/// two: the styles that turn the hue are the ones where a picture left where
/// it was fights the interface in front of it. Easy to put back, because it
/// is a taste every bit as personal as the palette itself.
final backdropFollowsPaletteProvider = NotifierProvider<StoredFlag, bool>(
  () => StoredFlag(SettingKeys.backdropFollowsPalette, initial: true),
);

/// The hue of one piece of artwork, before any palette style touches it.
///
/// Derived with the faithful variant on purpose: it keeps the source colour's
/// own hue and chroma, so this answers "what colour is this picture" rather
/// than "what colour would this picture become". Null for a picture with no
/// hue worth speaking of -- a greyscale sleeve has nothing to rotate towards
/// or away from, and a hue read off near-grey is noise.
final artworkHueProvider =
    FutureProvider.family<double?, String>((ref, path) async {
  final file = ref.watch(artworkFileProvider(path));
  if (file == null) return null;

  final scheme = await ColorScheme.fromImageProvider(
    provider: FileImage(file),
    brightness: Brightness.light,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );
  final hsl = HSLColor.fromColor(scheme.primary);
  return hsl.saturation < 0.05 ? null : hsl.hue;
});

/// A seed colour taken from the artwork of whatever is playing.
///
/// The light scheme's primary, whichever brightness the app is in: a seed is
/// a hue to build a palette from, and asking for it in one fixed brightness
/// keeps the app from re-seeding itself when somebody switches to dark.
///
/// Null with nothing loaded, or with a track that has no picture -- see
/// `ThemePreference.seed` for what happens then.
final nowPlayingSeedProvider = Provider<Color?>((ref) {
  final artwork = ref.watch(playerProvider.select((s) => s.current?.imagePath));
  if (artwork == null) return null;
  return ref
      .watch(artworkSchemeProvider(
        (path: artwork, brightness: Brightness.light),
      ))
      .value
      ?.primary;
});

/// Bumped once per seek, for [playbackPositionProvider] to watch.
///
/// A seek while paused used to be invisible to the seek bar: the position
/// stream only polls while playing, so dragging the thumb, releasing it and
/// staying paused left the bar showing wherever the last poll had caught it
/// -- often snapping right back to where the drag started, which is exactly
/// what "the slider won't let me set where to resume" looks like from the
/// outside. Watching this forces a fresh read of the engine's real position
/// the moment a seek happens, whether or not anything is playing.
final seekTickProvider = NotifierProvider<_SeekTick, int>(_SeekTick.new);

class _SeekTick extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// The playhead, ticking only while something is playing.
///
/// Separate from [playerProvider] on purpose: the position changes constantly,
/// and letting it live in the main player state would rebuild the whole player
/// chrome several times a second.
final playbackPositionProvider = StreamProvider<Duration>((ref) {
  final engine = ref.watch(playbackEngineProvider);
  // Watch the status so the timer starts and stops with playback rather than
  // running forever.
  final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
  // Rebuilding on every seek is what makes one taken while paused actually
  // show up -- see _SeekTick's own doc.
  ref.watch(seekTickProvider);

  late StreamController<Duration> controller;
  Timer? timer;

  void emit() {
    if (!controller.isClosed) controller.add(engine.position);
  }

  controller = StreamController<Duration>(
    onListen: () {
      emit();
      if (isPlaying) {
        // ~12 fps is smooth enough for a seek bar and cheap enough to ignore.
        timer = Timer.periodic(const Duration(milliseconds: 80), (_) => emit());
      }
    },
    onCancel: () {
      timer?.cancel();
      timer = null;
    },
  );
  ref.onDispose(() {
    timer?.cancel();
    controller.close();
  });
  return controller.stream;
});

/// Live visualisation frames, at animation rate.
///
/// Only ticks while a visualiser is mounted, because the FFT tap costs a
/// transform per frame.
final spectrumProvider = StreamProvider<SpectrumFrame>((ref) {
  final engine = ref.watch(playbackEngineProvider);
  engine.setSpectrumEnabled(true);
  ref.onDispose(() => engine.setSpectrumEnabled(false));

  late StreamController<SpectrumFrame> controller;
  Timer? timer;

  controller = StreamController<SpectrumFrame>(
    onListen: () {
      timer = Timer.periodic(const Duration(milliseconds: 33), (_) {
        final frame = engine.readSpectrum();
        if (frame != null && !controller.isClosed) controller.add(frame);
      });
    },
    onCancel: () {
      timer?.cancel();
      timer = null;
    },
  );
  ref.onDispose(() {
    timer?.cancel();
    controller.close();
  });
  return controller.stream;
});

// ------------------------------------------------------------------ library

/// Whether a library scan is running.
///
/// The list providers below stop listening to the database while it is true.
/// Live query streams are exactly the wrong tool during a bulk import: every
/// commit re-runs them, and a re-run means re-querying thousands of rows,
/// rebuilding the grids and decoding another wave of album art. Measured on a
/// 5,216-file library that cost three seconds and about four megabytes per
/// directory of artwork imported, climbing until the process died.
///
/// While a scan runs the UI keeps showing the data it already had, which is
/// both cheaper and less distracting than watching counts tick up. The lists
/// are refreshed once, at the end.
final isIndexingProvider = Provider<bool>(
  (ref) => ref.watch(indexProgressProvider) != null,
);

/// Wraps a library query stream so it is not subscribed during a scan.
///
/// Riverpod keeps the previous value visible while a provider is rebuilding,
/// so the UI shows stale-but-complete data rather than emptying out.
Stream<T> _unlessIndexing<T>(Ref ref, Stream<T> Function() build) =>
    ref.watch(isIndexingProvider) ? const Stream.empty() : build();


/// A single mutable view setting.
///
/// Riverpod 3 moved `StateProvider` to its legacy export; this is the same idea
/// without depending on something on the way out.
class ViewSetting<T> extends Notifier<T> {
  ViewSetting(this.initial);

  final T initial;

  @override
  T build() => initial;

  void set(T value) => state = value;
  void toggle() {
    if (state is bool) state = !(state as bool) as T;
  }
}

/// A setting that lives in the database, read once on build.
///
/// The same shape as [UpdateChannelSetting], generalised because the transfer
/// feature needs several: optimistic local state first so a toggle does not
/// wait on a write, and the stored value loaded in a microtask rather than
/// making every reader handle a loading state for something that is
/// effectively always available.
class StoredFlag extends Notifier<bool> {
  StoredFlag(this.key, {this.initial = false});

  final String key;
  final bool initial;

  @override
  bool build() {
    Future.microtask(() async {
      state = await ref.read(settingsRepositoryProvider).get(key, initial);
    });
    return initial;
  }

  Future<void> set(bool value) async {
    state = value;
    await ref.read(settingsRepositoryProvider).set(key, value);
  }
}

/// A stored string setting; empty means unset.
class StoredString extends Notifier<String> {
  StoredString(this.key, {this.initial = ''});

  final String key;
  final String initial;

  @override
  String build() {
    Future.microtask(() async {
      state = await ref.read(settingsRepositoryProvider).get(key, initial);
    });
    return initial;
  }

  Future<void> set(String value) async {
    state = value;
    await ref.read(settingsRepositoryProvider).set(key, value);
  }
}

/// How the albums grid is sorted.
final albumSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.nameAscending),
);

/// Whether the albums grid also shows tracks that belong to no album.
final showSinglesProvider =
    NotifierProvider<ViewSetting<bool>, bool>(() => ViewSetting(false));

final albumsProvider = StreamProvider<List<AlbumCard>>((ref) {
  final sort = ref.watch(albumSortProvider);
  final includeSingles = ref.watch(showSinglesProvider);
  final hideMissing = ref.watch(hideMissingProvider);
  return _unlessIndexing(
    ref,
    () => ref
        .watch(libraryRepositoryProvider)
        .watchAlbums(sort: sort, includeSingles: includeSingles)
        // An album only disappears when every track on it has gone. One
        // missing song is a gap in a record, not a record that is not there.
        .map((albums) => hideMissing
            ? [for (final album in albums) if (!album.isMissing) album]
            : albums),
  );
});

/// Whether the queue panel is showing inside the now-playing shade.
///
/// Lives outside the view so the player bar's queue button can open the shade
/// with the panel already up, and so the choice survives closing and reopening.
/// The application's settings, as a typed key/value store.
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(databaseProvider)),
);

/// What the appearance settings currently say.
///
/// Stored, so the app opens looking the way it was left rather than flashing
/// the default theme on every launch before the real one arrives. The
/// [ThemePreference] value is read once and then kept in memory: the theme is
/// consulted on every build of every screen, and a stream read per build would
/// be a query per frame.
class ThemeSettings extends Notifier<ThemePreference> {
  @override
  ThemePreference build() {
    // The stored values arrive one frame later. Starting from the default and
    // replacing it is what the loading state looks like for something that
    // cannot show a spinner.
    Future.microtask(_load);
    return const ThemePreference();
  }

  SettingsRepository get _settings => ref.read(settingsRepositoryProvider);

  Future<void> _load() async {
    final mode = await _settings.get(SettingKeys.themeMode, ThemeMode.dark.name);
    final accent =
        await _settings.get(SettingKeys.accentSource, const ThemePreference().accent.name);
    final custom = await _settings.get(
      SettingKeys.customAccent,
      marmeladeSeed.toARGB32(),
    );
    final contrast = await _settings.get(
      SettingKeys.contrast,
      ContrastLevel.normal.name,
    );
    final variant = await _settings.get(
      SettingKeys.paletteVariant,
      PaletteVariant.tonalSpot.name,
    );
    state = ThemePreference(
      mode: ThemeMode.values.where((m) => m.name == mode).firstOrNull ??
          ThemeMode.dark,
      accent: AccentSource.of(accent),
      customAccent: Color(custom),
      contrast: ContrastLevel.of(contrast),
      variant: PaletteVariant.of(variant),
    );
  }

  Future<void> setMode(ThemeMode mode) async {
    state = state.copyWith(mode: mode);
    await _settings.set(SettingKeys.themeMode, mode.name);
  }

  Future<void> setContrast(ContrastLevel contrast) async {
    state = state.copyWith(contrast: contrast);
    await _settings.set(SettingKeys.contrast, contrast.name);
  }

  Future<void> setVariant(PaletteVariant variant) async {
    state = state.copyWith(variant: variant);
    await _settings.set(SettingKeys.paletteVariant, variant.name);
  }

  Future<void> setAccent(AccentSource accent) async {
    state = state.copyWith(accent: accent);
    await _settings.set(SettingKeys.accentSource, accent.name);
  }

  /// Picking a colour also selects it, since picking one and having nothing
  /// happen because the source is still "Windows accent" is a puzzle.
  Future<void> setCustomAccent(Color color) async {
    state = state.copyWith(accent: AccentSource.custom, customAccent: color);
    await _settings.set(SettingKeys.customAccent, color.toARGB32());
    await _settings.set(SettingKeys.accentSource, AccentSource.custom.name);
  }
}

final themeSettingsProvider =
    NotifierProvider<ThemeSettings, ThemePreference>(ThemeSettings.new);

/// Whether the setup page is up instead of the app. Decided at startup, before
/// the first frame.
class SetupNeeded extends Notifier<bool> {
  SetupNeeded([this.initial = false]);

  final bool initial;

  @override
  bool build() => initial;

  Future<void> finish() async {
    state = false;
    await ref.read(settingsRepositoryProvider).set(SettingKeys.setupDone, true);
  }
}

final setupNeededProvider =
    NotifierProvider<SetupNeeded, bool>(SetupNeeded.new);

/// The version this build reports, as package_info sees it.
///
/// Overridden in tests; read once because it cannot change while running.
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return info.version;
});

/// Checks GitHub for a newer release.
final updateServiceProvider = FutureProvider<UpdateService>((ref) async {
  final version = await ref.watch(appVersionProvider.future);
  final service = UpdateService(
    repository: 'Este2013/marmelade',
    currentVersion: version,
    platform: Platform.isAndroid ? UpdatePlatform.android : UpdatePlatform.windows,
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Whether the app looks for a newer version by itself.
final automaticUpdateCheckProvider =
    NotifierProvider<AutomaticUpdateCheck, bool>(AutomaticUpdateCheck.new);

/// On unless switched off, and stored like the channel is.
class AutomaticUpdateCheck extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(() async {
      state = await ref
          .read(settingsRepositoryProvider)
          .get(SettingKeys.checkForUpdates, true);
    });
    return true;
  }

  Future<void> set(bool automatic) async {
    state = automatic;
    await ref
        .read(settingsRepositoryProvider)
        .set(SettingKeys.checkForUpdates, automatic);
  }
}

/// Where the published changelog lives.
const changelogUrl = 'https://este2013.github.io/marmelade/changelog.json';

final changelogServiceProvider = Provider<ChangelogService>((ref) {
  final service = ChangelogService(url: changelogUrl);
  ref.onDispose(service.dispose);
  return service;
});

/// The published changelog, fetched once per launch.
///
/// The result is cached in the settings table, so a launch with no network
/// still knows about versions the last successful fetch saw. A failed fetch
/// leaves the cache alone rather than emptying it.
final publishedChangelogProvider =
    FutureProvider<List<ReleaseNotes>>((ref) async {
  final settings = ref.watch(settingsRepositoryProvider);
  final fetched = await ref.watch(changelogServiceProvider).fetch();

  if (fetched != null) {
    await settings.set(
      SettingKeys.changelogCache,
      jsonEncode({'schema': 1, 'versions': [for (final r in fetched) r.toJson()]}),
    );
    return fetched;
  }

  final cached = await settings.get(SettingKeys.changelogCache, '');
  if (cached.isEmpty) return const [];
  return ChangelogService.parse(cached) ?? const [];
});

/// Every version's notes: the built-in changelog, with the published one
/// layered over it.
final changelogProvider = FutureProvider<List<ReleaseNotes>>((ref) async {
  final published = await ref.watch(publishedChangelogProvider.future);
  return ChangelogService.merge(published);
});

/// The versions newer than the one running, which is what an update brings.
final upcomingChangesProvider =
    FutureProvider<List<ReleaseNotes>>((ref) async {
  final all = await ref.watch(changelogProvider.future);
  final current = await ref.watch(appVersionProvider.future);
  return ChangelogService.newerThan(current, all);
});

/// The notes for the version that is running, if there are any.
final currentChangesProvider = FutureProvider<ReleaseNotes?>((ref) async {
  final all = await ref.watch(changelogProvider.future);
  final current = await ref.watch(appVersionProvider.future);
  return all.where((r) => r.version == current).firstOrNull;
});

/// Whether this launch is the first on a newly installed version.
///
/// Answered from the built-in changelog and a stored marker, so it needs no
/// network: the build knows its own version and what it changed.
final justUpdatedProvider = FutureProvider<ReleaseNotes?>((ref) async {
  final settings = ref.watch(settingsRepositoryProvider);
  final current = await ref.watch(appVersionProvider.future);
  final seen = await settings.get(SettingKeys.lastSeenVersion, '');
  if (seen == current) return null;

  // Mark it seen straight away. A dialog that reappears because something
  // failed downstream is worse than one that is missed once.
  await settings.set(SettingKeys.lastSeenVersion, current);

  // Nothing to show on a first install: there is no previous version whose
  // changes would be news.
  if (seen.isEmpty) return null;
  return changelog.where((r) => r.version == current).firstOrNull;
});

/// Whether the update check should include pre-releases.
final updateChannelProvider =
    NotifierProvider<UpdateChannelSetting, bool>(UpdateChannelSetting.new);

/// The beta channel, stored like the appearance settings are.
class UpdateChannelSetting extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(() async {
      state = await ref
          .read(settingsRepositoryProvider)
          .get(SettingKeys.updateChannel, false);
    });
    return false;
  }

  Future<void> set(bool includePreReleases) async {
    state = includePreReleases;
    await ref
        .read(settingsRepositoryProvider)
        .set(SettingKeys.updateChannel, includePreReleases);
  }
}

/// Reads and writes lyrics.
final lyricsRepositoryProvider = Provider<LyricsRepository>(
  (ref) => LyricsRepository(ref.watch(databaseProvider)),
);

/// Every lyrics document a track has, parsed.
final trackLyricsProvider =
    StreamProvider.family<TrackLyrics, int>((ref, trackId) {
  return ref.watch(lyricsRepositoryProvider).watch(trackId);
});

/// Which paragraph of the current track's lyrics is being sung.
///
/// Derived rather than computed in the view: the position stream ticks twelve
/// times a second and the answer changes once a verse, and a Provider only
/// notifies when its value actually changes. The pane therefore rebuilds when
/// the words move, not on every tick -- which also keeps the accessibility
/// bridge out of the flood that a per-frame rebuild would cause.
final activeLyricsBlockProvider =
    Provider.family<int?, ({int trackId, String? language})>((ref, key) {
  final position = ref.watch(playbackPositionProvider).value ?? Duration.zero;
  final entry =
      ref.watch(trackLyricsProvider(key.trackId)).value?.forLanguage(key.language);
  if (entry == null) return null;
  return entry.document.activeBlock(position, extraOffset: entry.offset);
});

/// Whether the shade's side pane is showing lyrics.
///
/// Lyrics and the queue share that pane: three columns in the app's minimum
/// window leaves none of them readable, and a toggle that means different
/// things at different widths is worse than one that always means the same.
final lyricsPaneVisibleProvider =
    NotifierProvider<ViewSetting<bool>, bool>(() => ViewSetting(false));

/// Which language the lyrics pane is showing, null being the original.
final lyricsLanguageProvider =
    NotifierProvider<ViewSetting<String?>, String?>(() => ViewSetting(null));

/// Whether to show the original beside the translation.
final lyricsBilingualProvider =
    NotifierProvider<ViewSetting<bool>, bool>(() => ViewSetting(true));

/// What is typed in each list's filter box.
///
/// One per list rather than one shared: filtering albums and then switching to
/// Songs should not hide most of the songs for reasons that are off screen.
/// They survive navigating away and back, which is what makes the box useful
/// for "keep this narrowed while I work through it".
final albumFilterProvider =
    NotifierProvider<ViewSetting<String>, String>(() => ViewSetting(''));
final songFilterProvider =
    NotifierProvider<ViewSetting<String>, String>(() => ViewSetting(''));
final artistFilterProvider =
    NotifierProvider<ViewSetting<String>, String>(() => ViewSetting(''));

/// The lists with a filter button beside their filter box.
enum FacetView { artists, albums, songs, copyrights }

/// What is chosen in each list's filter panel, as facet keys (see
/// `FacetFilterButton`). One per list, kept across navigation, for the same
/// reasons as the filter box's text.
final facetChoiceProvider =
    NotifierProvider.family<ViewSetting<Set<String>>, Set<String>, FacetView>(
  (_) => ViewSetting(const <String>{}),
);

final queuePaneVisibleProvider =
    NotifierProvider<ViewSetting<bool>, bool>(() => ViewSetting(true));

/// How an album's own track list is sorted.
///
/// Separate from [albumSortProvider], which orders the grid of albums.
final albumTrackSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.trackNumber),
);

final albumTracksProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, albumId) {
  final sort = ref.watch(albumTrackSortProvider);
  return ref
      .watch(libraryRepositoryProvider)
      .watchTracks(albumId: albumId, sort: sort);
});

/// One track with its credits as individual, tappable artists.
///
/// The player's own snapshot carries a pre-joined artist line, which is right
/// for the compact bar and wrong for the now-playing view: a name on screen
/// there has to be one click from its page.
final trackRowProvider = StreamProvider.family<TrackRow?, int>((ref, trackId) {
  return ref
      .watch(libraryRepositoryProvider)
      .watchTracks(trackId: trackId)
      .map((rows) => rows.isEmpty ? null : rows.first);
});

final albumDetailProvider =
    FutureProvider.family<AlbumCard?, int>((ref, albumId) {
  return ref.watch(libraryRepositoryProvider).album(albumId);
});

/// How the song list is sorted.
final trackSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.nameAscending),
);

final allTracksProvider = StreamProvider<List<TrackRow>>((ref) {
  final sort = ref.watch(trackSortProvider);
  final hideMissing = ref.watch(hideMissingProvider);
  return _unlessIndexing(
    ref,
    // Filtered here rather than in SQL: every list query would otherwise need
    // the same clause threading through it, and a song whose file is gone is
    // already marked as such by the row itself.
    () => ref
        .watch(libraryRepositoryProvider)
        .watchTracks(sort: sort)
        .map((tracks) => hideMissing
            ? [for (final track in tracks) if (!track.isMissing) track]
            : tracks),
  );
});

final artistSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.nameAscending),
);

final artistsProvider = StreamProvider<List<ArtistCard>>((ref) {
  final sort = ref.watch(artistSortProvider);
  return _unlessIndexing(
    ref,
    () => ref.watch(libraryRepositoryProvider).watchArtists(sort: sort),
  );
});

/// One artist by id, even one absent from [artistsProvider] -- an
/// album-artist-only label, say, never itself credited on a track. A page
/// that was opened by this id must be able to find the thing it was asked to
/// open; see [tagArtistsProvider] for the same withTracksOnly: false reasoning.
final artistByIdProvider =
    StreamProvider.family<ArtistCard?, int>((ref, artistId) {
  return ref
      .watch(libraryRepositoryProvider)
      .watchArtists(ids: [artistId], withTracksOnly: false)
      .map((artists) => artists.isEmpty ? null : artists.first);
});

/// How an artist's own track list is sorted.
final artistTrackSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.albumThenTrack),
);

final artistTracksProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, artistId) {
  final sort = ref.watch(artistTrackSortProvider);
  return ref
      .watch(libraryRepositoryProvider)
      .watchTracks(artistId: artistId, sort: sort);
});

final artistAlbumsProvider =
    StreamProvider.family<List<AlbumCard>, int>((ref, artistId) {
  return ref.watch(libraryRepositoryProvider).watchArtistAlbums(artistId);
});

/// A group's members: the Members row on its page.
final artistMembersProvider =
    StreamProvider.family<List<MemberRef>, int>((ref, groupId) {
  return ref.watch(libraryRepositoryProvider).watchMembers(groupId);
});

/// The groups an artist is in: the "Member of" chips on their page.
final artistGroupsProvider =
    StreamProvider.family<List<MemberRef>, int>((ref, memberId) {
  return ref.watch(libraryRepositoryProvider).watchGroupsOf(memberId);
});

/// An artist's external links, for the page itself rather than the editor.
final artistLinksProvider =
    StreamProvider.family<List<LinkRow>, int>((ref, artistId) {
  return ref.watch(editRepositoryProvider).watchArtistLinks(artistId);
});

// ------------------------------------------------------------- copyrights

final copyrightRepositoryProvider = Provider<CopyrightRepository>(
  (ref) => CopyrightRepository(
    db: ref.watch(databaseProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
  ),
);

final partRepositoryProvider = Provider<PartRepository>(
  (ref) => PartRepository(db: ref.watch(databaseProvider)),
);

/// Captures and restores the rows around entities, for undoing merges and
/// deletes made by apps.
final duplicatesRepositoryProvider = Provider<DuplicatesRepository>(
  (ref) => DuplicatesRepository(
    db: ref.watch(databaseProvider),
    edits: ref.watch(editRepositoryProvider),
    snapshots: ref.watch(snapshotRepositoryProvider),
  ),
);

final snapshotRepositoryProvider = Provider<SnapshotRepository>(
  (ref) => SnapshotRepository(
    db: ref.watch(databaseProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
  ),
);

/// What is typed in the copyrights list's filter box, and how it is sorted.
final copyrightFilterProvider =
    NotifierProvider<ViewSetting<String>, String>(() => ViewSetting(''));

final copyrightSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.nameAscending),
);

/// Every copyright, for the grid.
final copyrightsProvider = StreamProvider<List<CopyrightCard>>((ref) {
  final sort = ref.watch(copyrightSortProvider);
  return _unlessIndexing(
    ref,
    () => ref.watch(copyrightRepositoryProvider).watchCopyrights(sort: sort),
  );
});

/// One copyright, for its page and its title-bar chrome.
final copyrightProvider =
    StreamProvider.family<CopyrightCard?, int>((ref, copyrightId) {
  return ref.watch(copyrightRepositoryProvider).watchCopyright(copyrightId);
});

/// One copyright with everything its editor shows.
final copyrightEditProvider =
    StreamProvider.family<CopyrightEdit?, int>((ref, copyrightId) {
  return ref.watch(copyrightRepositoryProvider).watchCopyrightEdit(copyrightId);
});

/// The characters of a copyright, each with who plays them.
final copyrightCharactersProvider =
    StreamProvider.family<List<CharacterRef>, int>((ref, copyrightId) {
  return ref.watch(copyrightRepositoryProvider).watchCharacters(copyrightId);
});

/// Everyone on a copyright's "Artists & Characters" row, as cards, most tracks
/// first: its characters, and the real artists credited on its songs (see
/// [CopyrightRepository.watchPeople] for who is left out).
///
/// Hydrated through the library's own artist query, the way a tag's artists are,
/// so a tile here counts tracks the same way the artists list does.
final copyrightPeopleProvider =
    StreamProvider.family<List<ArtistCard>, int>((ref, copyrightId) {
  final copyrights = ref.watch(copyrightRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  return copyrights.watchPeople(copyrightId).asyncExpand(
        (found) => found.isEmpty
            ? Stream.value(const <ArtistCard>[])
            : library.watchArtists(
                ids: [for (final artist in found) artist.id],
                withTracksOnly: false,
                sort: LibrarySort.trackCount,
              ),
      );
});

/// The albums of a copyright: the ones filed under it, and the ones credited to
/// one of its characters.
final copyrightAlbumsProvider =
    StreamProvider.family<List<AlbumCard>, int>((ref, copyrightId) {
  return ref
      .watch(libraryRepositoryProvider)
      .watchAlbums(copyrightId: copyrightId);
});

/// How a copyright's own song list is sorted.
final copyrightTrackSortProvider =
    NotifierProvider<ViewSetting<LibrarySort>, LibrarySort>(
  () => ViewSetting(LibrarySort.albumThenTrack),
);

/// The songs of a copyright, by any of the three routes a song can belong to one.
final copyrightTracksProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, copyrightId) {
  final sort = ref.watch(copyrightTrackSortProvider);
  return ref
      .watch(libraryRepositoryProvider)
      .watchTracks(copyrightId: copyrightId, sort: sort);
});

/// How a copyright page lists its songs. Chapters when the franchise has
/// parts; a franchise without any always gets the plain list.
final copyrightTrackViewProvider =
    NotifierProvider<ViewSetting<CopyrightTrackView>, CopyrightTrackView>(
  () => ViewSetting(CopyrightTrackView.chapters),
);

/// A franchise's parts: its games, seasons, acts, regions.
final copyrightPartsProvider =
    StreamProvider.family<List<PartRow>, int>((ref, copyrightId) {
  if (!experimentalFranchises) return Stream.value(const []);
  return ref.watch(partRepositoryProvider).watchParts(copyrightId);
});

/// Which songs are in a franchise's parts.
final copyrightMembershipsProvider =
    StreamProvider.family<List<PartTrackRow>, int>((ref, copyrightId) {
  return ref.watch(partRepositoryProvider).watchMemberships(copyrightId);
});

/// A franchise's songs in release order, whatever the list's sort: what the
/// Chapters view leaves under "Not placed" keeps the order an album page has.
final copyrightChapterTracksProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, copyrightId) {
  return ref
      .watch(libraryRepositoryProvider)
      .watchTracks(copyrightId: copyrightId, sort: LibrarySort.albumThenTrack);
});

/// A franchise's songs laid out under its parts; empty when it has none.
final copyrightChaptersProvider =
    Provider.family<AsyncValue<Chapters>, int>((ref, copyrightId) {
  final parts = ref.watch(copyrightPartsProvider(copyrightId));
  if (parts.hasValue && parts.requireValue.isEmpty) {
    return const AsyncData(Chapters.empty);
  }
  final memberships = ref.watch(copyrightMembershipsProvider(copyrightId));
  final tracks = ref.watch(copyrightChapterTracksProvider(copyrightId));
  for (final value in [parts, memberships, tracks]) {
    if (value.hasError) return AsyncError(value.error!, value.stackTrace!);
  }
  if (!parts.hasValue || !memberships.hasValue || !tracks.hasValue) {
    return const AsyncLoading();
  }
  return AsyncData(buildChapters(
    parts: parts.requireValue,
    memberships: memberships.requireValue,
    tracks: tracks.requireValue,
  ));
});

/// The ways between a franchise's places on its maps.
final copyrightLinksProvider =
    StreamProvider.family<List<PartLinkRow>, int>((ref, copyrightId) {
  return ref.watch(partRepositoryProvider).watchLinks(copyrightId);
});

/// A franchise's songs on its maps; empty when no part is drawn on one.
final copyrightMapProvider =
    Provider.family<AsyncValue<MapLayout>, int>((ref, copyrightId) {
  final parts = ref.watch(copyrightPartsProvider(copyrightId));
  // The ways are only read once a part is known to be drawn: most franchises
  // have no map, and their pages need not watch a table they never use.
  if (parts.hasError) return AsyncError(parts.error!, parts.stackTrace!);
  if (!parts.hasValue) return const AsyncLoading();
  if (!parts.requireValue.any((p) => p.mapShape != null)) {
    return const AsyncData(MapLayout.empty);
  }
  final memberships = ref.watch(copyrightMembershipsProvider(copyrightId));
  final tracks = ref.watch(copyrightChapterTracksProvider(copyrightId));
  final links = ref.watch(copyrightLinksProvider(copyrightId));
  for (final value in [parts, memberships, tracks, links]) {
    if (value.hasError) return AsyncError(value.error!, value.stackTrace!);
  }
  if (!parts.hasValue || !memberships.hasValue || !tracks.hasValue || !links.hasValue) {
    return const AsyncLoading();
  }
  return AsyncData(buildMap(
    parts: parts.requireValue,
    memberships: memberships.requireValue,
    tracks: tracks.requireValue,
    links: links.requireValue,
  ));
});

/// A franchise's songs along its Path; empty when no part has a height.
final copyrightPathProvider =
    Provider.family<AsyncValue<PathLayout>, int>((ref, copyrightId) {
  final parts = ref.watch(copyrightPartsProvider(copyrightId));
  if (parts.hasValue && !parts.requireValue.any((p) => p.height != null)) {
    return const AsyncData(PathLayout.empty);
  }
  final memberships = ref.watch(copyrightMembershipsProvider(copyrightId));
  final tracks = ref.watch(copyrightChapterTracksProvider(copyrightId));
  for (final value in [parts, memberships, tracks]) {
    if (value.hasError) return AsyncError(value.error!, value.stackTrace!);
  }
  if (!parts.hasValue || !memberships.hasValue || !tracks.hasValue) {
    return const AsyncLoading();
  }
  return AsyncData(buildPath(
    parts: parts.requireValue,
    memberships: memberships.requireValue,
    tracks: tracks.requireValue,
  ));
});

/// A franchise's songs as Seasons cards; empty when none of its top-level
/// parts is broadcast (see [buildSeasons]).
final copyrightSeasonsProvider =
    Provider.family<AsyncValue<SeasonsLayout>, int>((ref, copyrightId) {
  final parts = ref.watch(copyrightPartsProvider(copyrightId));
  if (parts.hasValue &&
      !parts.requireValue.any((p) =>
          p.parentId == null &&
          broadcastKinds.contains(p.kind.trim().toLowerCase()))) {
    return const AsyncData(SeasonsLayout.empty);
  }
  final memberships = ref.watch(copyrightMembershipsProvider(copyrightId));
  final tracks = ref.watch(copyrightChapterTracksProvider(copyrightId));
  for (final value in [parts, memberships, tracks]) {
    if (value.hasError) return AsyncError(value.error!, value.stackTrace!);
  }
  if (!parts.hasValue || !memberships.hasValue || !tracks.hasValue) {
    return const AsyncLoading();
  }
  return AsyncData(buildSeasons(
    parts: parts.requireValue,
    memberships: memberships.requireValue,
    tracks: tracks.requireValue,
  ));
});

/// Who sings in a franchise and who its songs are about.
final copyrightCastLinksProvider = StreamProvider.family<
    (List<CastPerson>, List<CastLink>), int>((ref, copyrightId) {
  if (!experimentalFranchises) return Stream.value((const [], const []));
  return ref.watch(copyrightRepositoryProvider).watchCast(copyrightId);
});

/// A franchise's songs by who is in them (see [buildCast]).
final copyrightCastProvider =
    Provider.family<AsyncValue<CastLayout>, int>((ref, copyrightId) {
  final cast = ref.watch(copyrightCastLinksProvider(copyrightId));
  if (cast.hasValue && cast.requireValue.$2.isEmpty) {
    return const AsyncData(CastLayout.empty);
  }
  final parts = ref.watch(copyrightPartsProvider(copyrightId));
  final memberships = ref.watch(copyrightMembershipsProvider(copyrightId));
  final tracks = ref.watch(copyrightChapterTracksProvider(copyrightId));
  for (final value in [cast, parts, memberships, tracks]) {
    if (value.hasError) return AsyncError(value.error!, value.stackTrace!);
  }
  if (!cast.hasValue ||
      !parts.hasValue ||
      !memberships.hasValue ||
      !tracks.hasValue) {
    return const AsyncLoading();
  }
  final (people, links) = cast.requireValue;
  return AsyncData(buildCast(
    people: people,
    links: links,
    tracks: tracks.requireValue,
    parts: parts.requireValue,
    memberships: memberships.requireValue,
  ));
});

final versionRepositoryProvider = Provider<VersionRepository>(
  (ref) => VersionRepository(db: ref.watch(databaseProvider)),
);

/// The version groups holding any of a franchise's songs, with everything in
/// them.
final copyrightVersionsProvider = StreamProvider.family<
    (List<VersionGroupRow>, List<VersionMemberRow>), int>((ref, copyrightId) {
  if (!experimentalFranchises) return Stream.value((const [], const []));
  return ref.watch(versionRepositoryProvider).watchForCopyright(copyrightId);
});

/// The version groups holding any of an album's songs, with everything in
/// them.
final albumVersionsProvider = StreamProvider.family<
    (List<VersionGroupRow>, List<VersionMemberRow>), int>((ref, albumId) {
  if (!experimentalFranchises) return Stream.value((const [], const []));
  return ref.watch(versionRepositoryProvider).watchForAlbum(albumId);
});

/// How each kind of version looks when collapsed to a square, by
/// [versionLookKey].
final versionLooksProvider = StreamProvider<Map<String, VersionLook>>((ref) {
  return ref.watch(versionRepositoryProvider).watchLooks();
});

/// For every song with versions, how many there are (itself included).
final trackVersionIndexProvider = StreamProvider<Map<int, int>>((ref) {
  if (!experimentalFranchises) return Stream.value(const {});
  return ref.watch(versionRepositoryProvider).watchIndex();
});

/// The version groups one song is in, with everything in them.
final trackVersionsProvider = StreamProvider.family<
    (List<VersionGroupRow>, List<VersionMemberRow>), int>((ref, trackId) {
  if (!experimentalFranchises) return Stream.value((const [], const []));
  return ref.watch(versionRepositoryProvider).watchForTrack(trackId);
});

/// The franchises one album is in, for the chip on its page.
final albumCopyrightsProvider =
    StreamProvider.family<List<CopyrightRef>, int>((ref, albumId) {
  return ref.watch(copyrightRepositoryProvider).watchCopyrightsOfAlbum(albumId);
});

/// The songs about an artist ("theme of"): their Themes row. Not their songs:
/// see `track_subjects`.
final artistThemesProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, artistId) {
  if (!experimentalFranchises) return Stream.value(const []);
  final library = ref.watch(libraryRepositoryProvider);
  return ref
      .watch(editRepositoryProvider)
      .watchThemeIds(artistId)
      .asyncMap((ids) async {
    final rows = await library.tracksByIds(ids);
    final byId = {for (final r in rows) r.id: r};
    return [for (final id in ids) ?byId[id]];
  });
});

/// The characters an artist plays: their Roles row.
final artistRolesProvider =
    StreamProvider.family<List<CharacterRef>, int>((ref, artistId) {
  return ref.watch(copyrightRepositoryProvider).watchRoles(artistId);
});

/// An artist as a character -- its franchise and who plays it -- or null for an
/// artist that is not one.
final characterProvider =
    StreamProvider.family<CharacterRef?, int>((ref, artistId) {
  return ref.watch(copyrightRepositoryProvider).watchCharacter(artistId);
});

final tagRepositoryProvider = Provider<TagRepository>(
  (ref) => TagRepository(
    db: ref.watch(databaseProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
  ),
);

/// The tags attached to one thing, cascade included for a track.
final attachedTagsProvider = StreamProvider.family<List<AttachedTag>,
    ({TagTarget target, int id})>((ref, key) {
  return ref.watch(tagRepositoryProvider).watchTagsOf(key.target, key.id);
});

/// Every tag, with the number of tracks that carry it once the cascade from
/// albums and playlists is taken into account.
final taggedProvider = StreamProvider<List<TagCard>>((ref) {
  return _unlessIndexing(
    ref,
    () => ref.watch(tagRepositoryProvider).watchTags(),
  );
});

final tagCategoriesProvider = StreamProvider<List<TagCategoryRow>>((ref) {
  return _unlessIndexing(
    ref,
    () => ref.watch(tagRepositoryProvider).watchCategories(),
  );
});

/// The tracks carrying a tag, cascade included.
final tagTrackListProvider =
    StreamProvider.family<List<TrackRow>, int>((ref, tagId) {
  final repository = ref.watch(tagRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  // Watched rather than fetched once: tagging an album, or adding a track to a
  // tagged playlist, moves tracks into this set without touching them.
  return repository
      .watchTrackIdsWithTag(tagId)
      .asyncMap(library.tracksByIds);
});

/// The artists directly wearing a tag, for the row on the tag's own page.
///
/// Sorted by track count, most first: that row is ordered as a whole --
/// these artists, then [tagArtistsByTracksProvider]'s -- and within each
/// collection the same "most reached first" rule applies.
final tagArtistsProvider =
    StreamProvider.family<List<ArtistCard>, int>((ref, tagId) {
  final tags = ref.watch(tagRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  return tags.watchArtistIdsWithTag(tagId).asyncExpand(
        (ids) => ids.isEmpty
            ? Stream.value(const <ArtistCard>[])
            // withTracksOnly off: an artist can be tagged before anything of
            // theirs has been scanned, and hiding them from the page that
            // says who wears this tag would be its own puzzle.
            : library.watchArtists(
                ids: ids,
                withTracksOnly: false,
                sort: LibrarySort.trackCount,
              ),
      );
});

/// Artists nobody tagged directly, but whose every track carries the tag
/// anyway. See [tagArtistsProvider]: shown after it, in the same row.
final tagArtistsByTracksProvider =
    StreamProvider.family<List<ArtistCard>, int>((ref, tagId) {
  final tags = ref.watch(tagRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  return tags.watchArtistIdsWhollyTaggedByTracks(tagId).asyncExpand(
        (ids) => ids.isEmpty
            ? Stream.value(const <ArtistCard>[])
            : library.watchArtists(
                ids: ids,
                withTracksOnly: false,
                sort: LibrarySort.trackCount,
              ),
      );
});

/// Whether a detail page has been scrolled past its own title row.
///
/// Lives outside both widgets because they are siblings: the page owns the
/// scroll, the caption strip is built by the shell, and the strip is where
/// the title has to reappear. One flag rather than one per page -- only one
/// detail page is ever on screen -- and the page clears it on the way out so
/// the next one does not open already collapsed.
final detailHeaderCollapsedProvider =
    NotifierProvider<ViewSetting<bool>, bool>(() => ViewSetting(false));

/// The albums a tag reaches, for the row above its track list.
final tagAlbumsProvider =
    StreamProvider.family<List<AlbumCard>, int>((ref, tagId) {
  final tags = ref.watch(tagRepositoryProvider);
  final library = ref.watch(libraryRepositoryProvider);
  return tags.watchAlbumIdsWithTag(tagId).asyncExpand(
        (ids) => ids.isEmpty
            ? Stream.value(const <AlbumCard>[])
            : library.watchAlbums(ids: ids),
      );
});

/// Headline library counts, refreshed when the catalog changes.
final libraryCountsProvider = FutureProvider<LibraryCounts>((ref) async {
  // Depend on the tracks stream so the counts refresh after an index run.
  ref.watch(allTracksProvider);
  return ref.watch(libraryRepositoryProvider).counts();
});

/// Watched folders, for settings.
final libraryFoldersProvider = StreamProvider<List<LibraryFolder>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.libraryFolders)
        ..orderBy([(t) => OrderingTerm(expression: t.sortOrder)]))
      .watch();
});

// ------------------------------------------------------------- missing files

final missingFilesRepositoryProvider = Provider<MissingFilesRepository>(
  (ref) => MissingFilesRepository(ref.watch(databaseProvider)),
);

/// How much of the library has lost its files, watched so a warning can come
/// and go on its own as drives are plugged in and out.
final missingSummaryProvider = StreamProvider<MissingSummary>(
  (ref) => ref.watch(missingFilesRepositoryProvider).watch(),
);

/// Whether to keep what cannot be played out of the lists.
final hideMissingProvider = NotifierProvider<StoredFlag, bool>(
  () => StoredFlag(SettingKeys.hideMissing),
);

// ---------------------------------------------------------------- lost songs

final lostSongsRepositoryProvider = Provider<LostSongsRepository>(
  (ref) => LostSongsRepository(
    db: ref.watch(databaseProvider),
    edits: ref.watch(editRepositoryProvider),
    snapshots: ref.watch(snapshotRepositoryProvider),
  ),
);

/// Songs whose file is here under a second copy. Not listening while a scan
/// runs, for the reason [emptyAlbumsProvider] is not.
final lostSongsProvider = StreamProvider<List<LostSong>>(
  (ref) => _unlessIndexing(ref, () => ref.watch(lostSongsRepositoryProvider).watch()),
);

// ---------------------------------------------------------- library warnings

final emptyAlbumsRepositoryProvider = Provider<EmptyAlbumsRepository>(
  (ref) => EmptyAlbumsRepository(ref.watch(databaseProvider)),
);

/// The albums with nothing in them, watched so the list shortens as each one is
/// dealt with.
///
/// Not listening while a scan runs, like every other list that reads the
/// library: the page that shows this is where "Refresh library" lives, so it is
/// on screen during exactly the bulk writes that would otherwise re-run it on
/// every commit. It reads once more when the scan ends.
final emptyAlbumsProvider = StreamProvider<EmptyAlbums>(
  (ref) => _unlessIndexing(
    ref,
    () => ref.watch(emptyAlbumsRepositoryProvider).watch(),
  ),
);

/// Everything the library has to say for itself, as it is right now and kept up
/// to date -- what the page that handles warnings is drawn from.
///
/// Whatever has not arrived yet reads as "nothing wrong": a warning that flashes
/// up for the instant before a query answers is worse than one that is a moment
/// late.
final libraryWarningsProvider = Provider<LibraryWarnings>((ref) {
  final empty = ref.watch(emptyAlbumsProvider).value ?? EmptyAlbums.none;
  final missing = ref.watch(missingSummaryProvider).value ?? MissingSummary.none;
  return LibraryWarnings(
    emptyAlbums: empty.albums,
    ignoredEmptyAlbums: empty.ignored,
    missing: missing,
    lost: ref.watch(lostSongsProvider).value ?? const [],
  );
});

/// The check made once, when the app starts.
///
/// A plain read rather than a stream: what it decides is whether to say
/// something now, and a query held open to keep an answer current is exactly
/// what that does not need. Never fails -- a library health check that could
/// stop the app starting would be worse than the problems it looks for -- and
/// answers "nothing" if it cannot tell.
final startupWarningsProvider = FutureProvider<LibraryWarnings>((ref) async {
  try {
    final albums = ref.read(emptyAlbumsRepositoryProvider);
    // Forgets the albums somebody ignored that have since been filled or
    // deleted, so one that empties again is a warning again.
    await albums.pruneIgnored();
    await ref.read(missingFilesRepositoryProvider).pruneIgnored();
    final empty = await albums.load();
    final missing = await ref.read(missingFilesRepositoryProvider).summary();
    return LibraryWarnings(
      emptyAlbums: empty.albums,
      ignoredEmptyAlbums: empty.ignored,
      missing: missing,
      lost: await ref.read(lostSongsRepositoryProvider).find(),
    );
  } catch (error, stack) {
    AppLog.instance.error(
      'the library check at startup failed',
      tag: 'library',
      error: error,
      stack: stack,
    );
    return LibraryWarnings.none;
  }
});

/// The session log's minimum level, as [LogLevel.name].
///
/// Backs the "Session log" setting: a general user does not need every trace
/// line, but the level has to be changeable without a rebuild for anyone
/// diagnosing something the moment it happens.
final logLevelProvider = NotifierProvider<StoredString, String>(
  () => StoredString(SettingKeys.logLevel, initial: LogLevel.debug.name),
);

// ------------------------------------------------------------------ transfer

final libraryExporterProvider = Provider<LibraryExporter>(
  (ref) => LibraryExporter(
    db: ref.watch(databaseProvider),
    artStore: ref.watch(artStoreProvider),
  ),
);

final libraryImporterProvider = Provider<LibraryImporter>(
  (ref) => LibraryImporter(
    db: ref.watch(databaseProvider),
    artStore: ref.watch(artStoreProvider),
    searchIndexer: ref.watch(searchIndexerProvider),
  ),
);

final librarySyncProvider = Provider<LibrarySync>(
  (ref) => LibrarySync(
    exporter: ref.watch(libraryExporterProvider),
    importer: ref.watch(libraryImporterProvider),
    settings: ref.watch(settingsRepositoryProvider),
  ),
);

/// This installation's identity in a shared folder, created on first read.
final machineIdentityProvider = FutureProvider<TransferOrigin>((ref) async {
  final version = await ref.watch(appVersionProvider.future);
  return ref.watch(librarySyncProvider).identity(appVersion: version);
});

/// The folder this library is shared through, or empty for none.
final syncFolderProvider =
    NotifierProvider<StoredString, String>(() => StoredString(SettingKeys.syncFolder));

/// Whether artwork travels with a bundle. On: it is a few megabytes, and a
/// picture chosen by hand is exactly the sort of work worth carrying.
final syncArtworkProvider = NotifierProvider<StoredFlag, bool>(
  () => StoredFlag(SettingKeys.syncIncludeArtwork, initial: true),
);

/// Whether the home page travels with a bundle. On: it is a few kilobytes of
/// JSON, and an arrangement nobody can rebuild from the library itself is
/// exactly the sort of work worth carrying.
final syncHomeProvider = NotifierProvider<StoredFlag, bool>(
  () => StoredFlag(SettingKeys.syncIncludeHome, initial: true),
);

/// Whether the audio files travel too. Off: that turns a bundle of megabytes
/// into one the size of the music, and a shared folder is often metered.
final syncAudioProvider = NotifierProvider<StoredFlag, bool>(
  () => StoredFlag(SettingKeys.syncIncludeAudio, initial: false),
);

/// When this computer last shared, for the settings page.
///
/// Read back from storage rather than held in a notifier because
/// [LibrarySync] writes it itself, deep inside a job -- and the one thing
/// worse than no timestamp is one that says the share worked when it did
/// not.
final lastSharedAtProvider = FutureProvider<String>((ref) async {
  ref.watch(transferProgressProvider);
  return ref.watch(settingsRepositoryProvider).get(SettingKeys.lastSyncAt, '');
});

/// The other computers sharing this library's folder.
final syncPeersProvider = FutureProvider<List<SyncPeer>>((ref) async {
  final path = ref.watch(syncFolderProvider);
  if (path.isEmpty) return const [];
  // Re-read after every transfer, so the list is not stale the moment it
  // matters most.
  ref.watch(transferProgressProvider);
  final origin = await ref.watch(machineIdentityProvider.future);
  return ref.watch(librarySyncProvider).peers(Directory(path), origin: origin);
});

/// Progress of a running export, import or share, or null when idle.
final transferProgressProvider =
    NotifierProvider<TransferJobController, TransferProgress?>(
  TransferJobController.new,
);

/// Runs the transfer jobs, one at a time.
///
/// Shaped like [IndexJobController]: null state means idle, a bool guards
/// re-entry, and progress arrives through the same callback the data layer
/// already reports on. Two of these running at once would have both writing
/// the same rows.
class TransferJobController extends Notifier<TransferProgress?> {
  @override
  TransferProgress? build() => null;

  var _running = false;
  bool get isRunning => _running;

  /// Writes a bundle into [path].
  Future<TransferExportReport?> exportTo(String path) => _guard(() async {
        final origin = await ref.read(machineIdentityProvider.future);
        return ref.read(libraryExporterProvider).exportTo(
              Directory(path),
              origin: origin,
              options: _exportOptions,
              onProgress: (progress) => state = progress,
            );
      });

  /// Reads the bundle in [path]. With [preview] nothing is written.
  Future<TransferReport?> importFrom(
    String path, {
    required TransferImportOptions options,
    bool preview = false,
  }) =>
      _guard(() async {
        final directory = Directory(path);
        final file = File(p.join(directory.path, transferBundleFileName));
        state = const TransferProgress(phase: TransferPhase.readingBundle);
        final bundle = TransferBundle.decode(await file.readAsString());

        // The music comes first, and outside the merge. Metadata can only
        // attach to files this machine actually has, so copying afterwards
        // would leave every new track reported missing until somebody ran
        // the import a second time. A preview copies nothing: a file on disk
        // is not something a rolled-back transaction can take back.
        var installed = const BundleAudioInstalled(
          copied: 0,
          alreadyHere: 0,
          bytes: 0,
        );
        if (options.importAudio && !preview) {
          final destination = await _audioDestination(options.audioDestination);
          if (destination != null) {
            installed = await BundleAudio.installInto(
              directory,
              Directory(destination.path),
              onProgress: (progress) => state = progress,
            );
            if (installed.copied > 0) {
              await ref
                  .read(indexProgressProvider.notifier)
                  .refreshFolder(destination.id);
            }
          }
        }

        final report = await ref.read(libraryImporterProvider).import(
              bundle,
              bundleDirectory: directory,
              options: options,
              preview: preview,
              onProgress: (progress) => state = progress,
            );
        return report
          ..audioCopied = installed.copied
          ..audioAlreadyHere = installed.alreadyHere;
      });

  /// The library folder a bundle's music should land in.
  ///
  /// A named one wins. Failing that, the only folder there is -- which is the
  /// ordinary case and not worth asking about. With several and no choice
  /// made, or with none at all, this answers nothing and the music stays in
  /// the bundle: guessing which of someone's folders should grow by several
  /// gigabytes is not a guess worth making.
  Future<LibraryFolder?> _audioDestination(String? wanted) async {
    final db = ref.read(databaseProvider);
    final folders = await db.select(db.libraryFolders).get();
    if (folders.isEmpty) return null;
    if (wanted != null) {
      for (final folder in folders) {
        if (p.equals(folder.path, wanted)) return folder;
      }
      return null;
    }
    return folders.length == 1 ? folders.single : null;
  }

  /// Publishes to the shared folder and folds in every other machine.
  Future<SyncOutcome?> shareNow({
    TransferImportOptions options = const TransferImportOptions(),
  }) =>
      _guard(() async {
        final path = ref.read(syncFolderProvider);
        if (path.isEmpty) return null;
        final origin = await ref.read(machineIdentityProvider.future);
        return ref.read(librarySyncProvider).syncNow(
              folder: Directory(path),
              origin: origin,
              export: _exportOptions,
              import: options,
              onProgress: (progress) => state = progress,
            );
      });

  TransferExportOptions get _exportOptions => TransferExportOptions(
        includeArtwork: ref.read(syncArtworkProvider),
        includeAudio: ref.read(syncAudioProvider),
        includeHome: ref.read(syncHomeProvider),
      );

  Future<T?> _guard<T>(Future<T?> Function() body) async {
    if (_running) return null;
    _running = true;
    state = const TransferProgress(phase: TransferPhase.readingLibrary);
    try {
      return await body();
    } catch (error, stack) {
      // The dialog shows the message, but a message with no stack behind it
      // is not something anyone can act on later -- an import that failed
      // left a red line under a dialog title and a log with nothing in it,
      // which is how a one-line bug became an evening.
      AppLog.instance.error(
        'a transfer failed',
        tag: 'transfer',
        error: error,
        stack: stack,
      );
      rethrow;
    } finally {
      _running = false;
      state = null;
    }
  }
}

// ------------------------------------------------------------------ indexing

/// Progress of the running index job, or null when idle.
final indexProgressProvider =
    NotifierProvider<IndexJobController, IndexProgress?>(
  IndexJobController.new,
);

/// Runs library scans and reports progress.
///
/// Kept as a notifier rather than a fire-and-forget call so the UI can show a
/// progress bar, and so a second scan cannot be started on top of a running
/// one.
class IndexJobController extends Notifier<IndexProgress?> {
  @override
  IndexProgress? build() => null;

  var _running = false;
  bool get isRunning => _running;

  /// The outcomes of the last completed run.
  List<IndexOutcome> lastOutcomes = const [];

  /// Scans every enabled folder.
  Future<List<IndexOutcome>> refreshAll({
    ScanTrigger trigger = ScanTrigger.manual,
  }) async {
    // Without access, every file would look like it was gone.
    if (_running || !await hasMusicAccess() || _running) return const [];
    _running = true;
    state = const IndexProgress(phase: IndexPhase.scanning);
    try {
      final outcomes = await ref.read(libraryIndexerProvider).indexAll(
            trigger: trigger,
            onProgress: (progress) => state = progress,
          );
      lastOutcomes = outcomes;
      return outcomes;
    } finally {
      _running = false;
      // Clearing the progress state flips isIndexingProvider, which is what
      // makes the gated list providers resubscribe and pick up the new data.
      // Invalidating them by hand here would be a circular dependency: they
      // watch this notifier.
      state = null;
    }
  }

  /// Rescans one folder that is already in the library.
  ///
  /// Used after an import copies music in: the files are on disk but nothing
  /// in the database knows them yet, and until they are indexed the metadata
  /// arriving in the same run has nothing to attach to.
  Future<IndexOutcome?> refreshFolder(int folderId) async {
    if (_running || !await hasMusicAccess() || _running) return null;
    _running = true;
    state = const IndexProgress(phase: IndexPhase.scanning);
    try {
      return await ref.read(libraryIndexerProvider).indexFolder(
            folderId,
            trigger: ScanTrigger.manual,
            onProgress: (progress) => state = progress,
          );
    } finally {
      _running = false;
      state = null;
    }
  }

  /// Registers a folder and scans it.
  Future<IndexOutcome?> addFolder(String path) async {
    if (_running) return null;
    final indexer = ref.read(libraryIndexerProvider);
    final folderId = await indexer.addFolder(path);
    _running = true;
    state = const IndexProgress(phase: IndexPhase.scanning);
    try {
      return await indexer.indexFolder(
        folderId,
        trigger: ScanTrigger.folderAdded,
        onProgress: (progress) => state = progress,
      );
    } finally {
      _running = false;
      state = null;
    }
  }
}

/// The long-lived services the app is built on.
///
/// Constructed before the first frame so no screen has to render a loading
/// state for something that is always available, and so the audio engine is a
/// single shared instance.
/// How long any one shutdown step gets before it is abandoned.
///
/// Long enough for a real close under load -- a checkpoint of a large log is
/// not instant -- and short enough that three of them in a row still feel
/// like closing a window rather than waiting on one.
const shutdownStepTimeout = Duration(seconds: 4);

/// The database gets longer, because it is the only step whose abandonment
/// costs anything.
///
/// One session in four has taken more than four seconds over this, and the
/// one that did was also the one whose memory had grown to 1.98 GB -- so the
/// likeliest reading is a machine under pressure being slow, not a deadlock,
/// and giving up on a slow close is the wrong answer to that. The log is
/// already folded back by the step before, so even the worst case leaves a
/// whole file behind.
const databaseCloseTimeout = Duration(seconds: 20);

/// Runs one shutdown step, and gives up rather than hanging the app.
///
/// Reports which step it was, since "the app would not close" is otherwise
/// unattributable: the failure leaves no window, no dialog and, before this,
/// no line in the log either.
Future<void> closeQuietly(
  String what,
  Future<void> Function() step, {
  Duration within = shutdownStepTimeout,
}) async {
  final started = DateTime.now();
  try {
    await step().timeout(within);
    final took = DateTime.now().difference(started);
    // Timed even when it works. A close that takes three seconds is on its
    // way to taking five, and without the number there is nothing to notice
    // that with -- the one time this went wrong, all it left behind was a
    // single line saying it had.
    AppLog.instance.info(
      'closed $what',
      tag: 'shutdown',
      fields: {'ms': took.inMilliseconds, 'rss': AppLog.formatBytes(AppLog.residentBytes())},
    );
  } on TimeoutException {
    AppLog.instance.error(
      'closing $what did not finish in ${within.inMilliseconds}ms, moving on',
      tag: 'shutdown',
      fields: {
        'rss': AppLog.formatBytes(AppLog.residentBytes()),
        // Recorded because it is the leading suspect and the cheapest thing
        // to check: every occurrence so far has been a debug build, where
        // the debugger is known to mishandle the database's second isolate.
        'debug': kDebugMode,
      },
    );
  } catch (error, stack) {
    AppLog.instance.error(
      'closing $what failed',
      tag: 'shutdown',
      error: error,
      stack: stack,
    );
  }
}

class AppServices {
  AppServices({
    required this.db,
    required this.artStore,
    required this.engine,
  });

  final MarmeladeDatabase db;
  final ArtStore artStore;

  /// A [SoLoudEngine] in the app; typed as the interface so a test can build
  /// the services around a silent one and check how they shut down.
  final PlaybackEngine engine;

  static Future<AppServices> start({
    required String databasePath,
    required Directory artworkDirectory,
  }) async {
    // Debug-only, and a guess rather than a verified fix: opening the database
    // spawns a second isolate (drift's background worker) around 600ms after
    // main() starts. On this beta-channel SDK, VS Code has been seen to pause
    // *both* isolates on entry and never auto-resume either -- not just the
    // usual momentary pause every debug launch has, but one that sits there
    // until a person clicks Resume on each. That shape (the debugger's own
    // auto-resume failing, not merely being slow) matches a known class of
    // Dart-Code/DAP bug where a second isolate starting while the adapter is
    // still attaching to the first confuses its isolate bookkeeping for both.
    // Giving the debugger more working room before the second isolate exists
    // is the only lever app code has on that timing. If this still happens
    // after this change, the theory is wrong and the cause is upstream --
    // see docs/ARCHITECTURE.md.
    if (kDebugMode) {
      AppLog.instance.info('debug isolate-spawn delay');
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    }
    final db = await MarmeladeDatabase.open(databasePath);
    debugPrint('marmelade: database open');
    final artStore = await ArtStore.open(artworkDirectory);
    debugPrint('marmelade: artwork store open');

    final engine = SoLoudEngine();
    // Failing to open an audio device must not stop the library from loading;
    // the player surfaces the error instead. A device that hangs must not
    // either, hence the timeout.
    try {
      await engine.initialize().timeout(const Duration(seconds: 5));
      debugPrint('marmelade: audio engine ready');
    } catch (e) {
      debugPrint('marmelade: audio engine unavailable: $e');
    }
    return AppServices(db: db, artStore: artStore, engine: engine);
  }

  /// Closes everything down, and cannot be prevented from finishing.
  ///
  /// Every step is bounded and independent, because the last one is the one
  /// that matters: this used to be two plain awaits, so an audio device that
  /// never finished deinitialising meant `db.close()` was never reached at
  /// all. The window then stayed open forever -- the app "would not close"
  /// -- and the only way out was to kill it, leaving the write-ahead log
  /// unfolded. That is the exact corruption this shutdown path exists to
  /// prevent, arrived at by way of the shutdown path itself.
  ///
  /// So nothing here is allowed to hold the app open. A step that hangs or
  /// throws is logged and abandoned, and the next one still runs.
  ///
  /// [first] runs before any of it, in order, each bounded the same way:
  /// whatever still reads the database from outside the app's own screens --
  /// the control API -- has to be gone before the database closes, or a late
  /// request lands on a closed connection.
  Future<void> dispose({
    List<(String, Future<void> Function())> first = const [],
  }) async {
    for (final (what, step) in first) {
      await closeQuietly(what, step);
    }
    await closeQuietly('the audio engine', engine.shutdown);
    await closeQuietly('the write-ahead log', () async {
      final result = await db.checkpoint();
      // Said out loud because it decides how to read a slow close: a busy
      // checkpoint means a reader was still holding the log, and the close
      // then has that work in front of it.
      AppLog.instance.info(
        'folded the write-ahead log back',
        tag: 'shutdown',
        fields: {'result': '$result'},
      );
    });
    await closeQuietly('the database', db.close, within: databaseCloseTimeout);
  }

  /// Builds the player the app runs on.
  PlayerController createPlayer() => PlayerController(
        engine: engine,
        queueRepository: QueueRepository(db),
        libraryRepository: LibraryRepository(db),
        db: db,
      );
}
