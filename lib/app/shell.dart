import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show Drag, PointerDeviceKind, VelocityTracker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/nearby/nearby_banner.dart';
import '../features/library/album_detail_view.dart';
import '../features/home/home_drag.dart';
import '../features/home/home_view.dart';
import '../features/library/albums_view.dart';
import '../features/library/artist_detail_view.dart';
import '../features/library/artists_view.dart';
import '../features/library/copyright_detail_view.dart';
import '../features/library/copyrights_view.dart';
import '../features/library/credit_review_view.dart';
import '../features/edit/album_editor_view.dart';
import '../features/edit/artist_editor_view.dart';
import '../features/edit/copyright_editor_view.dart';
import '../features/edit/editor_save_state.dart';
import '../features/edit/track_editor_view.dart';
import '../features/library/songs_view.dart';
import '../features/library/music_access.dart';
import '../features/player/now_playing_view.dart';
import '../features/playlists/playlist_detail_view.dart';
import '../features/playlists/playlists_view.dart';
import '../features/tags/tag_detail_view.dart';
import '../features/tags/tags_view.dart';
import '../features/player/player_bar.dart';
import '../features/search/search_view.dart';
import '../core/os/platform_support.dart';
import '../features/settings/changelog_dialog.dart';
import '../features/settings/handle_warnings_section.dart' show describeWarnings;
import '../features/settings/settings_view.dart';
import '../features/settings/connections_activity.dart' show undoChange;
import '../features/settings/updates_tile.dart' show showUpdateDialog;
import '../services/control/control_service.dart';
import '../services/updates/update_controller.dart';
import '../services/updates/windows_update_installer.dart' show UpdateAftermath;
import 'storage_paths.dart';
import 'package:marmelade_control/marmelade_control.dart' show ChangeDto, ChangeStatus;
import '../core/debug/screenshotter.dart';
import '../core/logging/app_log.dart';
import '../data/db/database.dart' show SearchEntity;
import '../data/db/enums.dart' show ScanTrigger;
import '../services/audio/playback_engine.dart' show PlaybackStatus;
import '../widgets/mouse_scrolls_sideways.dart';
import '../widgets/section_title.dart';
import '../widgets/time_text.dart';
import 'providers.dart';
import 'screen_size.dart';
import 'window_chrome.dart';
import '../l10n/tr.dart';

/// Top-level sections.
///
/// Now playing is deliberately absent. It is not a place in the library, it is
/// the player itself, so it opens by drawing the player bar up over the content
/// rather than by taking a rail slot alongside Albums and Artists.
enum LibrarySection {
  /// Reached from the logo rather than from a rail slot -- see the comment on
  /// [railDestinations].
  home('Home', Icons.home_outlined, Icons.home),
  search('Search', Icons.search_outlined, Icons.search),
  albums('Albums', Icons.album_outlined, Icons.album),
  songs('Songs', Icons.music_note_outlined, Icons.music_note),
  artists('Artists', Icons.people_outline, Icons.people),
  copyrights('Copyrights', Icons.copyright_outlined, Icons.copyright),
  tags('Tags', Icons.label_outline, Icons.label),
  playlists('Playlists', Icons.playlist_play_outlined, Icons.playlist_play),
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const LibrarySection(this._label, this.icon, this.selectedIcon);

  final String _label;
  String get label => tr(_label);
  final IconData icon;
  final IconData selectedIcon;

  /// The sections offered as rail destinations, in order.
  ///
  /// Settings is excluded and pinned to the foot of the rail instead: it is
  /// where the app gets configured, not another way to browse music.
  ///
  /// Home is excluded too, and for a different reason: the logo at the top of
  /// the rail *is* its destination. A logo that goes home is a convention old
  /// enough to need no label, and spending a seventh labelled slot on it
  /// would crowd the rail to say something the mark above it already says.
  static const railDestinations = [search, albums, songs, artists, copyrights, tags, playlists];

  /// Every section, in the order of the tabs along the bottom of a phone. Also
  /// the order a swipe goes through them.
  static const tabDestinations = [home, search, albums, songs, artists, playlists, copyrights, tags, settings];
}

/// The application frame: navigation rail, content, and the player strip.
///
/// Each section keeps its own navigation stack, so switching to Settings and
/// back does not lose the album you had opened.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with TickerProviderStateMixin {
  var _section = LibrarySection.home;

  /// Drives the now-playing shade, drawn up out of the player bar.
  late final AnimationController _shade = AnimationController(duration: const Duration(milliseconds: 320), reverseDuration: const Duration(milliseconds: 240), vsync: this);

  /// Drives the player bar itself, which slides up the first time there is
  /// something to play and stays out of the way until then.
  late final AnimationController _bar = AnimationController(duration: const Duration(milliseconds: 340), reverseDuration: const Duration(milliseconds: 240), vsync: this);

  /// The tabs along the bottom of a phone, and the pages a swipe moves between.
  ///
  /// Follows [_section] in a wide window too, where nothing shows it, so that a
  /// phone turned upright again opens on the right tab.
  late final TabController _tabs = TabController(length: LibrarySection.tabDestinations.length, vsync: this);

  late final Animation<double> _barCurve = CurvedAnimation(parent: _bar, curve: Curves.easeOutCubic);

  /// Closes the current playback-error SnackBar once its own time is up.
  ///
  /// Kept as a real [Timer] rather than a bare `Future.delayed`, and
  /// cancelled in [dispose], because ScaffoldMessenger's own auto-dismiss
  /// only runs while this route is the current one -- opening the error's
  /// own "Details" dialog interrupts that, and nothing afterwards prompts it
  /// to notice the route is current again, so the SnackBar would otherwise
  /// sit there until something unrelated happens to rebuild the messenger.
  Timer? _errorSnackBarTimer;

  Timer? _updateTimer;

  /// Hardware media keys (Fn+play/pause, next, previous).
  ///
  /// Registered as global hotkeys on the Windows side (see
  /// flutter_window.cpp), not read here from Flutter's own keyboard events,
  /// so they work no matter which window has focus -- the same as a
  /// dedicated hardware player's buttons would.
  static const _mediaKeysChannel = MethodChannel('marmelade/media_keys');

  void _bindMediaKeys() {
    if (!Platform.isWindows) return;
    _mediaKeysChannel.setMethodCallHandler((call) async {
      final controller = ref.read(playerProvider.notifier);
      switch (call.method) {
        case 'playPause':
          await controller.togglePlayPause();
        case 'next':
          await controller.next();
        case 'previous':
          await controller.previous();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    Screenshotter.scheduleIfRequested();
    _bindMediaKeys();
    _tabs.animation!.addListener(_followSwipe);
    // The query outlives the field itself, so coming back shows what was
    // typed.
    _searchController.text = ref.read(searchQueryProvider);

    // Debug affordance: start playback without driving the mouse.
    if (Platform.environment['MARMELADE_PLAY'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        AppLog.instance.warn('play requested by MARMELADE_PLAY');
        await ref.read(playerProvider.notifier).togglePlayPause();
        final player = ref.read(playerProvider);
        AppLog.instance.info('play requested', fields: {'status': player.status.name, 'track': player.current?.title ?? '(none)', 'error': player.errorMessage ?? '(none)'});
      });
    }

    // Debug affordance: open a section, the credit review page, or the
    // now-playing shade without driving the mouse. Pixel-hunting a navigation
    // rail from a script is fragile; naming the destination is not.
    final section = Platform.environment['MARMELADE_SECTION'];
    if (section != null && section.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = LibrarySection.values.where((s) => s.name == section).firstOrNull;
        if (target == null) {
          AppLog.instance.warn('unknown MARMELADE_SECTION', fields: {'value': section, 'known': LibrarySection.values.map((s) => s.name).join(',')});
          return;
        }
        _select(target);
        if (Platform.environment['MARMELADE_OPEN_REVIEW'] == '1') {
          _openCreditReview();
        }
        final artist = int.tryParse(Platform.environment['MARMELADE_ARTIST'] ?? '');
        if (artist != null) _openArtist(artist);
        final album = int.tryParse(Platform.environment['MARMELADE_ALBUM'] ?? '');
        if (album != null) _openAlbum(album);
        final editArtist = int.tryParse(Platform.environment['MARMELADE_EDIT_ARTIST'] ?? '');
        if (editArtist != null) _editArtist(editArtist);
        final editAlbum = int.tryParse(Platform.environment['MARMELADE_EDIT_ALBUM'] ?? '');
        if (editAlbum != null) _editAlbum(editAlbum);
        final editTrack = int.tryParse(Platform.environment['MARMELADE_EDIT_TRACK'] ?? '');
        if (editTrack != null) _editTrack(editTrack);
        final playlist = int.tryParse(Platform.environment['MARMELADE_PLAYLIST'] ?? '');
        if (playlist != null) _openPlaylist(playlist);
        final tag = int.tryParse(Platform.environment['MARMELADE_TAG'] ?? '');
        if (tag != null) _openTag(tag);
        if (Platform.environment['MARMELADE_REINDEX'] == '1') {
          ref.read(searchIndexerProvider).rebuildAll().then((_) => AppLog.instance.info('search index rebuilt on request'));
        }
        // Debug affordance: pre-fill a list's filter box, so a filtered view
        // can be photographed without driving the keyboard.
        final listFilter = Platform.environment['MARMELADE_FILTER'];
        if (listFilter != null && listFilter.isNotEmpty) {
          switch (target) {
            case LibrarySection.albums:
              ref.read(albumFilterProvider.notifier).set(listFilter);
            case LibrarySection.songs:
              ref.read(songFilterProvider.notifier).set(listFilter);
            case LibrarySection.artists:
              ref.read(artistFilterProvider.notifier).set(listFilter);
            case LibrarySection.copyrights:
              ref.read(copyrightFilterProvider.notifier).set(listFilter);
            default:
              AppLog.instance.warn('MARMELADE_FILTER does not apply to this section', fields: {'section': target.name});
          }
        }
        final query = Platform.environment['MARMELADE_SEARCH'];
        if (query != null && query.isNotEmpty) {
          _searchController.text = query;
          ref.read(searchQueryProvider.notifier).set(query);
        }
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final player = ref.read(playerProvider);
      if (player.hasTrack || player.hasQueue) _bar.value = 1;
    });

    // Dialogs, so one after the other.
    WidgetsBinding.instance.addPostFrameCallback((_) => _greet());

    // And whether the library has anything in it worth a look.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkLibrary());

    // The app is left open for days, so a newer version is looked for now and
    // then; the check itself keeps to once a day.
    _updateTimer = Timer.periodic(const Duration(hours: 3), (_) => _checkForUpdate());

    if (Platform.environment['MARMELADE_NOW_PLAYING'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _toggleShade(open: true);
        if (Platform.environment['MARMELADE_LYRICS'] == '1') {
          _showSidePane(lyrics: true);
        }
      });
    }

    // Debug affordance: reproduce a library refresh without driving the UI.
    // Indexing is where the app does its heaviest work, and being able to
    // trigger it from a script is the difference between reading a crash log
    // and guessing.
    if (Platform.environment['MARMELADE_AUTOSCAN'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        AppLog.instance.warn('autoscan requested by MARMELADE_AUTOSCAN');
        _select(LibrarySection.settings);
        await ref.read(indexProgressProvider.notifier).refreshAll(trigger: ScanTrigger.startup);
        AppLog.instance.info('autoscan complete');
        if (Platform.environment['MARMELADE_AUTOSCAN_EXIT'] == '1') {
          AppLog.instance.sessionEnd('autoscan finished');
          exit(0);
        }
      });
    }
  }

  @override
  void dispose() {
    _errorSnackBarTimer?.cancel();
    _updateTimer?.cancel();
    _mediaKeysChannel.setMethodCallHandler(null);
    _shade.dispose();
    _bar.dispose();
    _tabs.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Shows or hides the player bar to match whether anything is playable.
  void _syncBar(bool canPlay) {
    if (canPlay) {
      _bar.forward();
      return;
    }
    _bar.reverse();
    // Nothing to look at, so nothing to look at it in.
    _toggleShade(open: false);
  }

  /// The search field, owned here rather than by the search page: it now
  /// lives in the title bar (see [SearchToolbar]), and a keystroke from
  /// anywhere (Ctrl+F, Ctrl+K) needs to reach it regardless of which section's
  /// page happens to be mounted.
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  /// Puts the caret in the search field and selects what is there.
  ///
  /// Selecting rather than appending: arriving at search with something
  /// already typed almost always means a new search, and typing replaces it.
  void _focusSearchField() {
    if (!mounted) return;
    _searchFocus.requestFocus();
    _searchController.selection = TextSelection(baseOffset: 0, extentOffset: _searchController.text.length);
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(searchQueryProvider.notifier).set('');
    _searchFocus.requestFocus();
  }

  /// One navigator key per section, so each keeps its own history.
  final _navigatorKeys = {for (final section in LibrarySection.values) section: GlobalKey<NavigatorState>()};

  /// Sections that have been opened, in the order they were first opened.
  ///
  /// Doubles as the child list of the section stack, so an unvisited section
  /// costs nothing at all.
  final _visitedOrder = <LibrarySection>[LibrarySection.home];

  /// What each section's title bar shows, mirroring that section's own
  /// Navigator stack one entry at a time.
  ///
  /// A detail page's back/edit row lives in the title bar rather than in the
  /// page itself now (see `WindowChrome.content`), so pushing a page and
  /// pushing its title-bar content are the same event -- tracked here,
  /// alongside the existing `_push`/`_pop`, rather than through a provider a
  /// hidden `IndexedStack` sibling could just as easily write to. The empty
  /// list means "show the section's own root toolbar".
  ///
  /// Every `_push` adds exactly one entry here, even a null-returning one for
  /// a page with no chrome of its own (an editor, still deferred) -- so this
  /// stack's depth always matches the Navigator's, and `_pop` can always pop
  /// exactly one of each without needing to know what the page pushed.
  ///
  /// `bleed` marks a page whose own background (a blurred backdrop, for the
  /// album and artist pages) should paint behind the caption strip instead
  /// of stopping below it -- see [_contentBleeds].
  final _chromeStack = <LibrarySection, List<({Widget? Function(BuildContext) builder, bool bleed})>>{for (final section in LibrarySection.values) section: []};

  void _pushChrome(Widget? Function(BuildContext) builder, {bool bleed = false}) => setState(() => _chromeStack[_section]!.add((builder: builder, bleed: bleed)));

  void _popChrome() {
    final stack = _chromeStack[_section]!;
    if (stack.isNotEmpty) setState(() => stack.removeLast());
  }

  /// Whether the section's current top page wants its own background to
  /// bleed behind the caption strip rather than starting below it.
  ///
  /// Only ever true for a pushed detail page (see [_push]); a section's root
  /// view is always a plain list with nothing to bleed.
  bool get _contentBleeds {
    final stack = _chromeStack[_section]!;
    return stack.isNotEmpty && stack.last.bleed;
  }

  /// Where the rail ends, so a section's chrome content can start there
  /// instead of under it.
  ///
  /// A rail with labels is wider than its `minWidth` suggests -- the widest
  /// label decides it -- so this is measured rather than guessed, once the
  /// rail has actually laid out. The starting value is only ever seen for the
  /// first frame or two.
  final _railKey = GlobalKey();
  var _railWidth = 96.0;

  void _measureRail() {
    final width = (_railKey.currentContext?.findRenderObject() as RenderBox?)?.size.width;
    if (width != null && (width - _railWidth).abs() > 0.5) {
      setState(() => _railWidth = width);
    }
  }

  /// Whether the shade is open or on its way open.
  bool get _shadeOpen => _shade.status == AnimationStatus.forward || _shade.status == AnimationStatus.completed;

  void _toggleShade({bool? open, bool showQueue = false}) {
    final target = open ?? !_shadeOpen;
    if (target && showQueue) {
      _showSidePane(queue: true);
    } else if (target && !_shadeOpen && isCompact(context)) {
      // One thing at a time on a phone, and what is playing comes first: the
      // queue or the lyrics left open last time would cover it.
      _showSidePane(queue: false, lyrics: false);
    }
    target ? _shade.forward() : _shade.reverse();
  }

  void _select(LibrarySection section) {
    // Navigating anywhere closes the shade: it covers the very content being
    // navigated to, so leaving it up would look like nothing happened.
    _toggleShade(open: false);
    if (section == _section) {
      // Tapping the current section pops it back to its root, which is what
      // every other app with a rail does.
      _navigatorKeys[section]!.currentState?.popUntil((r) => r.isFirst);
      setState(() => _chromeStack[section]!.clear());
      return;
    }
    _show(section);
    final tab = LibrarySection.tabDestinations.indexOf(section);
    isCompact(context) ? _tabs.animateTo(tab) : _tabs.index = tab;
    if (section == LibrarySection.search) {
      // The field's chrome does not exist yet in this frame, so the caret
      // has to wait for it -- same reason _openSearch does.
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusSearchField());
    }
  }

  void _show(LibrarySection section) => setState(() {
    if (!_visitedOrder.contains(section)) _visitedOrder.add(section);
    _section = section;
  });

  /// Changes section once a swipe is more than halfway to the next page, so the
  /// title bar changes with the page rather than after it has settled.
  void _followSwipe() {
    // A tapped tab says where it is going; what it passes on the way is not it.
    if (_tabs.indexIsChanging) return;
    final section = LibrarySection.tabDestinations[_tabs.animation!.value.round()];
    if (section == _section) return;
    // Whatever was being typed into is on the page being left. Search does not
    // take the caret here either: a keyboard coming up under a swipe that may
    // be on its way past would be in the way.
    FocusManager.instance.primaryFocus?.unfocus();
    _show(section);
  }

  /// Opens settings on the Library tab, where "add a folder" actually is.
  ///
  /// The button that offers this reaches settings the same way the rail
  /// does, so it has to say which tab it means rather than land on whatever
  /// settings opens on by default.
  void _openSettingsToAddAFolder() {
    ref.read(settingsTabRequestProvider.notifier).set(SettingsTab.library);
    _select(LibrarySection.settings);
  }

  void _push(Widget page, {Widget? Function(BuildContext)? chrome, bool bleed = false, bool swipe = true, int retries = 3}) {
    final navigator = _navigatorKeys[_section]!.currentState;
    if (navigator == null) {
      // A section selected in this same frame has no Navigator yet, so the
      // push would silently do nothing. It is there a frame later, or two on a
      // phone, where its page has to start sliding in first; still missing
      // after that means the section is genuinely not there.
      if (retries > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _push(page, chrome: chrome, bleed: bleed, swipe: swipe, retries: retries - 1));
      }
      return;
    }
    // Always exactly one chrome entry per pushed page -- null when the page
    // has no chrome of its own yet -- so `_pop` never has to guess whether a
    // matching chrome entry exists to pop.
    _pushChrome(chrome ?? (_) => null, bleed: bleed);
    navigator.push(MaterialPageRoute(builder: (_) => swipe || !isTouch ? page : _NoSwipe(child: page)));
  }

  void _pop() {
    _navigatorKeys[_section]!.currentState?.maybePop();
    _popChrome();
  }

  void _openAlbum(int albumId) => _push(
    AlbumDetailView(albumId: albumId, onOpenArtist: _openArtist, onOpenTag: _openTag, onOpenCopyright: _openCopyright, onEditAlbum: _editAlbum, onEditTrack: _editTrack, topInset: WindowChrome.height),
    chrome: (_) => AlbumDetailChrome(albumId: albumId, onBack: _pop, onEdit: () => _editAlbum(albumId)),
    bleed: true,
  );

  void _openArtist(int artistId) => _push(
    ArtistDetailView(artistId: artistId, onOpenAlbum: _openAlbum, onOpenArtist: _openArtist, onEditArtist: _editArtist, onEditTrack: _editTrack, onOpenTag: _openTag, onOpenCopyright: _openCopyright, topInset: WindowChrome.height),
    chrome: (_) => ArtistDetailChrome(artistId: artistId, onBack: _pop, onEdit: () => _editArtist(artistId)),
    bleed: true,
  );

  void _openCopyright(int copyrightId) => _push(
    CopyrightDetailView(copyrightId: copyrightId, onBack: _pop, onOpenArtist: _openArtist, onOpenAlbum: _openAlbum, onEditCopyright: _editCopyright, onEditTrack: _editTrack, topInset: WindowChrome.height),
    chrome: (_) => CopyrightDetailChrome(copyrightId: copyrightId, onBack: _pop, onEdit: () => _editCopyright(copyrightId)),
    bleed: true,
  );

  /// Follows an artist or album link from the now-playing shade.
  ///
  /// Opening the page and closing the shade in one motion: the shade covers
  /// the whole window, so leaving it up would open the page behind it where
  /// nobody can see it.
  void _openArtistFromShade(int artistId) {
    _toggleShade(open: false);
    _openArtist(artistId);
  }

  void _openAlbumFromShade(int albumId) {
    _toggleShade(open: false);
    _openAlbum(albumId);
  }

  /// The queue's "Edit track": the editor is a page like the others, so the
  /// shade has to come down for it to be seen.
  void _editTrackFromShade(int trackId) {
    _toggleShade(open: false);
    _editTrack(trackId);
  }

  void _openTag(int tagId) => _push(
    TagDetailView(tagId: tagId, onBack: _pop, onOpenArtist: _openArtist, onOpenAlbum: _openAlbum, onEditTrack: _editTrack),
    chrome: (_) => TagDetailChrome(tagId: tagId, onBack: _pop),
  );

  void _openPlaylist(int playlistId) => _push(
    PlaylistDetailView(playlistId: playlistId, onBack: _pop, onOpenPlaylist: _openPlaylist, onOpenArtist: _openArtist, onOpenAlbum: _openAlbum, onEditTrack: _editTrack, onOpenTag: _openTag),
    chrome: (_) => PlaylistDetailChrome(playlistId: playlistId, onBack: _pop),
  );

  void _editArtist(int artistId) {
    final saveState = EditorSaveState();
    _push(
      ArtistEditorView(artistId: artistId, onBack: _pop, onOpenArtist: _openArtist, onOpenCopyright: _openCopyright, saveState: saveState),
      chrome: (_) => ArtistEditorChrome(artistId: artistId, onBack: _pop, saveState: saveState),
      swipe: false,
    );
  }

  void _editCopyright(int copyrightId) {
    final saveState = EditorSaveState();
    _push(
      CopyrightEditorView(copyrightId: copyrightId, onBack: _pop, onOpenArtist: _openArtist, saveState: saveState),
      chrome: (_) => CopyrightEditorChrome(copyrightId: copyrightId, onBack: _pop, saveState: saveState),
      swipe: false,
    );
  }

  void _editAlbum(int albumId) {
    final saveState = EditorSaveState();
    _push(
      AlbumEditorView(albumId: albumId, onBack: _pop, saveState: saveState),
      chrome: (_) => AlbumEditorChrome(albumId: albumId, onBack: _pop, saveState: saveState),
      swipe: false,
    );
  }

  void _editTrack(int trackId) {
    final saveState = EditorSaveState();
    _push(
      TrackEditorView(
        trackId: trackId,
        onBack: _pop,
        saveState: saveState,
        onOpenAlbum: _openAlbum,
        onOpenArtist: _openArtist,
      ),
      chrome: (_) => TrackEditorChrome(trackId: trackId, onBack: _pop, saveState: saveState),
      swipe: false,
    );
  }

  /// Shows the release notes once, after the version has changed.
  /// Looks the library over once, as the app opens, and says so if something is
  /// wrong with it: albums with nothing in them, songs whose files are gone.
  ///
  /// A bar that can be closed rather than a banner that takes up the top of every
  /// page: none of this stops anything from working, and a song that will not play
  /// is discovered by trying to play it, which is the worst moment to find out.
  /// It goes away by itself after a while, so it never stands in front of the
  /// next thing the app has to say; "Review" goes straight to where it can be
  /// dealt with.
  ///
  /// Made once, here -- not watched. What is wrong can change while the app is
  /// open, but the page it sends you to is live, and one that is already
  /// answering would be a second voice saying the same thing.
  Future<void> _checkLibrary() async {
    // Screenshots would otherwise all be taken through this bar.
    if (Platform.environment['MARMELADE_SHOT'] != null) return;

    final warnings = await ref.read(startupWarningsProvider.future);
    if (!warnings.any || !mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(describeWarnings(warnings)),
        showCloseIcon: true,
        // Explicit, because an action alone makes a snack bar stay until it is
        // dismissed -- and while one is up every other message waits behind it.
        persist: false,
        duration: const Duration(seconds: 15),
        action: SnackBarAction(label: tr('Review'), onPressed: _openLibraryWarnings),
      ),
    );
  }

  /// A change an app proposed, or made, said in a snack bar.
  ///
  /// A proposal is always said: it waits on the person, and nothing else
  /// would tell them. A change already made is said with its Undo, unless
  /// they turned that off in Settings > Connections > Activity.
  void _announceChange(ChangeDto change) {
    final count = change.ops.length;
    final first = change.ops.isEmpty ? '' : change.ops.first.description;
    final more = count > 1 ? tr(' and {0} more', [count - 1]) : '';
    switch (change.status) {
      case ChangeStatus.pending when change.error == null:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${change.client} wants to make ${count == 1 ? 'a change' : '$count changes'}: $first$more'),
            showCloseIcon: true,
            persist: false,
            duration: const Duration(seconds: 15),
            action: SnackBarAction(label: 'Review', onPressed: _openActivity),
          ),
        );
      case ChangeStatus.applied when ref.read(announceAppliedChangesProvider):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${change.client}: $first$more'),
            showCloseIcon: true,
            persist: false,
            duration: const Duration(seconds: 8),
            action: SnackBarAction(label: 'Undo', onPressed: () => undoChange(context, ref, change.id)),
          ),
        );
      default:
        break;
    }
  }

  /// Opens Settings > Connections and brings its Activity into view.
  void _openActivity() {
    ref.read(settingsTabRequestProvider.notifier).set(SettingsTab.connections);
    _select(LibrarySection.settings);
    ref.read(showActivityProvider.notifier).set(ref.read(showActivityProvider) + 1);
  }

  /// Opens settings on the Library tab, where the warnings are handled.
  void _openLibraryWarnings() {
    ref.read(settingsTabRequestProvider.notifier).set(SettingsTab.library);
    _select(LibrarySection.settings);
  }

  /// What there is to say as the app starts, most pressing first.
  Future<void> _greet() async {
    try {
      await restoreMusicAccess(context, ref);
    } catch (error, stack) {
      AppLog.instance.error('could not check the access to the music', tag: 'library', error: error, stack: stack);
    }
    // First launch after an update: what changed, once. Answered from the
    // built-in changelog, so it needs no network and cannot be late.
    if (mounted) await _showWhatIsNew();
    if (mounted) await _checkForUpdate(starting: true);
  }

  /// Why the song that was picked is not playing.
  Future<void> _sayPlayFailed(String message) async {
    // Without access every song fails, and the reason in the message is no help.
    if (await restoreMusicAccess(context, ref) || !mounted) return;
    final scheme = Theme.of(context).colorScheme;
    const shownFor = Duration(seconds: 8);
    // Ahead of whatever else is up or waiting -- the warning from startup,
    // say -- not behind it: a song that would not play is what the person
    // is looking at right now, and snack bars are shown one at a time, in
    // the order they were asked for.
    ScaffoldMessenger.of(context).clearSnackBars();
    final controller = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: shownFor,
        backgroundColor: scheme.errorContainer,
        content: Text(message, style: TextStyle(color: scheme.onErrorContainer)),
        action: SnackBarAction(
          label: tr('Details'),
          textColor: scheme.onErrorContainer,
          onPressed: () => _showPlaybackErrorDetails(context, message),
        ),
      ),
    );
    // A new error replaces whatever the last one was waiting to close.
    _errorSnackBarTimer?.cancel();
    _errorSnackBarTimer = Timer(shownFor, controller.close);
  }

  Future<void> _showWhatIsNew() async {
    // Debug affordance: show it regardless of whether the version changed,
    // which is the only way to look at it without bumping the version.
    final forced = Platform.environment['MARMELADE_CHANGELOG'] == '1';
    // Screenshots would otherwise all be taken through this dialog.
    if (!forced && Platform.environment['MARMELADE_SHOT'] != null) return;

    final notes = forced ? await ref.read(currentChangesProvider.future) : await ref.read(justUpdatedProvider.future);
    if (notes == null || !mounted) return;
    await showChangelog(context, versions: [notes], title: tr('What is new in {0}', [notes.version]), subtitle: tr('You have just updated.'));
  }

  /// Says so when the last update was undone, or when there is a new one.
  ///
  /// Nothing is downloaded until the person asks for it.
  Future<void> _checkForUpdate({bool starting = false}) async {
    // Screenshots would otherwise all be taken through this bar.
    if (Platform.environment['MARMELADE_SHOT'] != null) return;
    try {
      if (starting) {
        final failure = await UpdateAftermath.takeFailure(await StoragePaths.updatesDirectory());
        if (failure != null) {
          AppLog.instance.error('the last update was undone', tag: 'updates', fields: {'reason': failure});
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('The update did not work. {0}', [failure])), showCloseIcon: true, persist: true),
          );
          return;
        }
      }

      final version = await ref.read(updateControllerProvider.notifier).checkQuietly(starting: starting);
      if (version == null || !mounted) return;

      // Debug affordance: go through an update without driving the mouse.
      if (Platform.environment['MARMELADE_UPDATE'] == '1') {
        final updates = ref.read(updateControllerProvider.notifier);
        await updates.download();
        await updates.install();
        return;
      }

      if (starting) {
        await showUpdateDialog(context);
        return;
      }

      // Later on it would come up in the middle of something.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Marmelade {0} is out', [version])),
          showCloseIcon: true,
          persist: false,
          duration: const Duration(seconds: 15),
          action: SnackBarAction(label: tr('Update'), onPressed: () => showUpdateDialog(context)),
        ),
      );
    } catch (error, stack) {
      // Nobody asked for this check, so nobody is told that it failed.
      AppLog.instance.warn('the automatic update check failed', tag: 'updates', fields: {'error': '$error', 'stack': '$stack'});
    }
  }

  /// Goes to search and puts the caret in the field.
  ///
  /// From anywhere, including with the shade up: someone reaching for Ctrl+F
  /// wants to type, not to first work out what is covering the page.
  void _openSearch() {
    _toggleShade(open: false);
    if (_section != LibrarySection.search) {
      _select(LibrarySection.search);
      // The chrome for the newly-selected section does not exist yet in this
      // frame, so the caret has to wait for it.
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusSearchField());
      return;
    }
    // Already there: pop anything opened from a result, then focus.
    final navigator = _navigatorKeys[LibrarySection.search]?.currentState;
    while (navigator?.canPop() ?? false) {
      navigator!.pop();
    }
    _focusSearchField();
  }

  /// Follows a search section's "N more" to that section's own full list,
  /// with the same query already in its filter where it has one.
  ///
  /// Tags and playlists have no filter field of their own to carry the
  /// query into, so this just switches to the section for those two --
  /// still better than nowhere, and there is nothing else to set.
  void _seeMoreFromSearch(SearchEntity kind) {
    final query = ref.read(searchQueryProvider);
    switch (kind) {
      case SearchEntity.album:
        ref.read(albumFilterProvider.notifier).set(query);
        _select(LibrarySection.albums);
      case SearchEntity.track:
        ref.read(songFilterProvider.notifier).set(query);
        _select(LibrarySection.songs);
      case SearchEntity.artist:
        ref.read(artistFilterProvider.notifier).set(query);
        _select(LibrarySection.artists);
      case SearchEntity.copyright:
        ref.read(copyrightFilterProvider.notifier).set(query);
        _select(LibrarySection.copyrights);
      case SearchEntity.tag:
        _select(LibrarySection.tags);
      case SearchEntity.playlist:
        _select(LibrarySection.playlists);
    }
  }

  void _openCreditReview() {
    // Lives inside the Artists stack: it is about who the artists are, and it
    // keeps the rail to five destinations rather than adding one for something
    // that is empty most of the time. Settings offers it too, and opens it in
    // its own stack, so that going back leads back there.
    if (_section != LibrarySection.artists && _section != LibrarySection.settings) {
      _select(LibrarySection.artists);
    }
    _push(CreditReviewView(onBack: _pop));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = isCompact(context);
    // The keyboard takes half a phone. What is left is for the page being
    // typed into, not for the bars under it.
    final typing = compact && MediaQuery.viewInsetsOf(context).bottom > 0;

    // The rail's width settles after its first real layout, not before.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureRail();
    });

    // Nothing playing and nothing queued means no player bar at all, rather
    // than a permanent strip saying so.
    ref.listen(playerProvider.select((s) => s.hasTrack || s.hasQueue), (_, canPlay) => _syncBar(canPlay));

    // What apps do to the library, said where the person is looking.
    // Kept warm, so a song's menu knows straight away whether it has other
    // versions to offer.
    ref.listen(trackVersionIndexProvider, (_, _) {});
    ref.listen(changeEventsProvider, (_, next) {
      final event = next.value;
      if (event != null && event.fromApp && mounted) _announceChange(event.change);
    });

    // A failed play used to leave nothing on screen at all -- the state
    // carried an errorMessage, but nothing ever read it. Whoever pressed play
    // deserves to see why the track they picked never made a sound, not just
    // a log line they would not think to look for.
    ref.listen(playerProvider.select((s) => (s.status, s.errorMessage)),
        (_, next) {
      final (status, message) = next;
      if (status == PlaybackStatus.error && message != null) {
        unawaited(_sayPlayFailed(message));
      }
    });

    final shell = CallbackShortcuts(
      bindings: {
        // Both, because both are muscle memory: Ctrl+F from file managers and
        // browsers, Ctrl+K from everything built in the last five years.
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openSearch,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openSearch,
      },
      child: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Row(
                      children: [
                        // The rail runs to the top edge of the window, which is
                        // the point of drawing our own caption.
                        if (!compact) ...[
                          _Rail(
                            key: _railKey,
                            selected: _section,
                            onSelect: _select,
                            pendingCredits: ref.watch(pendingCreditCountProvider).value ?? 0,
                            pendingChanges: ref.watch(pendingChangeCountProvider).value ?? 0,
                          ),
                          VerticalDivider(width: 1, thickness: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
                        ],
                        Expanded(
                          child: Column(
                            children: [
                              // Room for the caption strip, unless the page on
                              // top wants to bleed its own background behind
                              // it instead (see `_contentBleeds`) -- the
                              // strip itself is transparent either way, so
                              // this is only about keeping ordinary content
                              // from scrolling underneath the window buttons.
                              if (!_contentBleeds) const SizedBox(height: WindowChrome.height),
                              Expanded(child: _sections()),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // The shade covers the rail as well as the content, so the
                  // artwork gets the whole window. The way back is the close
                  // button in its header and the chevron in the bar below, both
                  // of which stay visible.
                  Positioned.fill(child: _shadeLayer()),
                  // A bleeding page's own content can scroll all the way
                  // behind the (transparent) caption strip -- that is the
                  // point of bleeding at all -- so it needs its own frosted
                  // surface there, or scrolled text ends up sitting directly
                  // behind the window buttons. Not needed for the shade: it
                  // has no scrolling that could reach behind its own strip.
                  //
                  // Wrapped in its own AnimatedBuilder rather than a plain
                  // `if`: `_toggleShade` drives `_shade` without ever calling
                  // setState, so a bare `if` here would only ever see
                  // `_shadeOpen` as of the shell's last unrelated rebuild --
                  // stale until something else happened to trigger one, which
                  // is what let this scrim keep showing through the shade
                  // right after opening it over a bleeding page.
                  //
                  // Wrapped in its own AnimatedBuilder rather than a plain
                  // `if`: `_toggleShade` drives `_shade` without ever calling
                  // setState, so a bare `if` here would only ever see
                  // `_shadeOpen` as of the shell's last unrelated rebuild --
                  // stale until something else happened to trigger one, which
                  // is what let this scrim keep showing through the shade
                  // right after opening it over a bleeding page. The "off"
                  // branch stays a Positioned too, not a bare SizedBox: every
                  // other child of this Stack is Positioned, which is what
                  // lets it size itself to fill the available space at all --
                  // one non-positioned child among them makes the Stack size
                  // itself from that child instead, collapsing it to zero.
                  AnimatedBuilder(
                    animation: _shade,
                    builder: (context, _) => _contentBleeds && !_shadeOpen
                        ? _captionScrim()
                        : const Positioned.fill(child: SizedBox.shrink()),
                  ),
                  // Above everything, including the shade: a window that cannot
                  // be moved or closed because a panel is open would be a poor
                  // trade for the extra immersion.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    // Rebuilt as the shade animates, because the shade's own
                    // controls live in this strip now.
                    child: AnimatedBuilder(
                      animation: _shade,
                      builder: (context, _) => WindowChrome(
                        content: _shadeOpen ? _shadeLeading() : (_chromeStack[_section]!.isEmpty ? _rootChromeFor(_section) : _chromeStack[_section]!.last.builder(context)),
                        trailing: _shadeOpen ? _shadeTrailing() : null,
                        // Zero while the shade is open: its own backdrop
                        // already covers the rail by then, so its controls
                        // can start flush left as they always have.
                        contentInset: _shadeOpen || compact ? 0 : _railWidth + 1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // A transfer goes on without its page, and this leads back to it.
            if (!typing) const NearbyBanner(),
            // Listens to both controllers: the bar's own reveal, and the shade's,
            // because the bar's chevron points the other way while the shade is
            // up and nothing else would rebuild it.
            AnimatedBuilder(
              animation: Listenable.merge([_bar, _shade]),
              builder: (context, _) {
                // Gone entirely, not merely zero pixels tall. A clipped bar would
                // leave every transport control in the tree at zero height, and a
                // zero-area interactive node is what crashed this app on the
                // Windows accessibility bridge.
                if (_bar.value == 0 || typing) return const SizedBox.shrink();
                return SizeTransition(
                  sizeFactor: _barCurve,
                  axis: Axis.vertical,
                  // Bottom-aligned, so the bar's own bottom edge stays put and
                  // the rest of it rises into view.
                  alignment: Alignment.bottomCenter,
                  child: PlayerBar(expanded: _shadeOpen, onToggleExpanded: () => _toggleShade(), onOpenQueue: () => _toggleShade(open: true, showQueue: true)),
                );
              },
            ),
            if (compact && !typing)
              // Folds away as the shade comes up, which covers the sections
              // these lead to. Gone at the end of it, not zero pixels tall.
              AnimatedBuilder(
                animation: _shade,
                builder: (context, bar) => _shade.value == 1
                    ? const SizedBox.shrink()
                    : ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: 1 - Curves.easeOutCubic.transform(_shade.value),
                          child: bar,
                        ),
                      ),
                child: _SectionBar(
                  controller: _tabs,
                  selected: _section,
                  onSelect: _select,
                  pendingCredits: ref.watch(pendingCreditCountProvider).value ?? 0,
                  pendingChanges: ref.watch(pendingChangeCountProvider).value ?? 0,
                ),
              ),
          ],
        ),
      ),
    );
    if (isDesktop) return shell;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _systemBack();
      },
      // Clear of the status bar, the camera cutout and the gesture bar, each
      // in the colour of what it is next to.
      child: ColoredBox(
        color: compact ? scheme.surfaceContainer : scheme.surfaceContainerLow,
        child: SafeArea(
          top: !compact,
          child: compact
              ? ColoredBox(color: scheme.surface, child: SafeArea(child: shell))
              : shell,
        ),
      ),
    );
  }

  /// What the system back button or gesture does, on a phone or tablet.
  ///
  /// Undoes one thing at a time: the shade, then a selection, then whatever is
  /// open in the section, then the section itself, and only from Home does it leave the
  /// app. Dialogs sit on the root navigator and never get this far.
  void _systemBack() {
    if (_shadeOpen) return _toggleShade(open: false);
    final navigator = _navigatorKeys[_section]!.currentState;
    Route<dynamic>? top;
    navigator?.popUntil((route) {
      top = route;
      return true;
    });
    // The page has something of its own to undo first: a selection.
    if (top?.popDisposition == RoutePopDisposition.doNotPop) {
      navigator!.maybePop();
      return;
    }
    if (navigator != null && navigator.canPop()) {
      // A menu open over the page has no title-bar entry to take with it.
      if (top is PageRoute) return _pop();
      navigator.maybePop();
      return;
    }
    if (_section != LibrarySection.home) return _select(LibrarySection.home);
    SystemNavigator.pop();
  }

  /// The library sections, one navigation stack each.
  ///
  /// IndexedStack lays out every child, not just the visible one, so a plain
  /// one would keep all sections querying the database and decoding album art
  /// at all times. Sections are therefore built on first visit and kept alive
  /// after, which preserves their scroll position without paying for the ones
  /// nobody has opened.
  ///
  /// On a phone they sit side by side instead, to be swiped between, and are
  /// built and kept on the same terms. The navigators' keys carry their pages
  /// across when the phone is turned.
  Widget _sections() => isCompact(context)
      ? TabBarView(
          controller: _tabs,
          children: [for (final section in LibrarySection.tabDestinations) _SwipePage(key: ValueKey(section), child: _navigatorFor(section))],
        )
      : IndexedStack(
          index: _visitedOrder.indexOf(_section),
          children: [for (final section in _visitedOrder) _navigatorFor(section)],
        );

  Widget _navigatorFor(LibrarySection section) => Navigator(
    key: _navigatorKeys[section],
    onGenerateRoute: (settings) => MaterialPageRoute(settings: settings, builder: (_) => _rootFor(section)),
  );

  /// Fade for the shade's controls in the caption strip.
  ///
  /// Null below the threshold, so the controls are absent rather than sitting
  /// there at zero opacity. An invisible interactive node is the shape of bug
  /// that crashed this app on the Windows accessibility bridge, and it is not
  /// worth reintroducing for a fade.
  double? _shadeControlsOpacity() {
    if (_shade.value <= 0.01) return null;
    return Curves.easeOut.transform((_shade.value / 0.6).clamp(0.0, 1.0));
  }

  /// The shade's close button and title, for the caption strip.
  Widget? _shadeLeading() {
    final opacity = _shadeControlsOpacity();
    if (opacity == null) return null;
    final theme = Theme.of(context);
    // The song, not the name of the page. Every other view puts its own
    // subject here, and "Now playing" was the one caption that said nothing
    // the person could not already see -- while the title it could have been
    // showing took a headline's worth of room out of the middle of the view,
    // where the artwork wants it.
    final title = ref.watch(playerProvider.select((s) => s.current?.title));

    return Opacity(
      opacity: opacity,
      child: Row(
        children: [
          IconButton(tooltip: tr('Close now playing'), onPressed: () => _toggleShade(open: false), icon: const Icon(Icons.keyboard_arrow_down)),
          const SizedBox(width: 4),
          // Flexible, never Expanded: the caption strip's drag area is a
          // layer *behind* this content, so anything claiming the full width
          // stops the window being dragged by its own title bar. Every other
          // view's chrome takes only the width it needs, for the same reason.
          //
          // A phone shows the title under the artwork instead.
          if (!isCompact(context)) Flexible(
            child: Text(
              title ?? tr('Now playing'),
              // Room for one line only: the strip is a caption, and a long
              // title has the tooltip and the queue to fall back on.
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: title == null
                  ? theme.textTheme.titleSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)
                  : theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  /// The shade's lyrics and queue toggles, for the caption strip.
  Widget? _shadeTrailing() {
    final opacity = _shadeControlsOpacity();
    if (opacity == null) return null;
    final queueVisible = ref.watch(queuePaneVisibleProvider);
    final lyricsVisible = ref.watch(lyricsPaneVisibleProvider);
    final queueLength = ref.watch(playerProvider.select((s) => s.queue.length));

    return Opacity(
      opacity: opacity,
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: lyricsVisible ? tr('Hide the lyrics') : tr('Show the lyrics'),
              isSelected: lyricsVisible,
              onPressed: () => _showSidePane(lyrics: !lyricsVisible),
              icon: const Icon(Icons.lyrics_outlined),
            ),
            IconButton(
              // The count lives in the tooltip rather than a badge: a permanent
              // red dot on a control that is not a notification reads as an
              // alert about nothing.
              tooltip: queueVisible ? tr('Hide the queue') : tr('Show the queue ({0})', [pluralize(queueLength, 'track')]),
              isSelected: queueVisible,
              onPressed: () => _showSidePane(queue: !queueVisible),
              icon: const Icon(Icons.queue_music),
            ),
          ],
        ),
      ),
    );
  }

  /// Shows one of the shade's side panes, which share a slot.
  ///
  /// Turning one on turns the other off. They occupy the same column, so
  /// leaving both on would mean the second one silently replacing the first --
  /// a toggle whose effect depends on hidden state is worse than one that
  /// visibly swaps.
  void _showSidePane({bool? queue, bool? lyrics}) {
    if (queue != null) {
      ref.read(queuePaneVisibleProvider.notifier).set(queue);
      if (queue) ref.read(lyricsPaneVisibleProvider.notifier).set(false);
    }
    if (lyrics != null) {
      ref.read(lyricsPaneVisibleProvider.notifier).set(lyrics);
      if (lyrics) ref.read(queuePaneVisibleProvider.notifier).set(false);
    }
  }

  /// A frosted strip the height of the caption bar, for a bleeding page's
  /// content to scroll behind.
  ///
  /// Positioned identically to [WindowChrome] but underneath it in the
  /// stack, so the strip's own controls stay perfectly sharp while whatever
  /// scrolls past behind them gets blurred first -- the same "frosted glass
  /// toolbar" treatment a phone's status bar uses over content scrolling
  /// under it.
  Widget _captionScrim() {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      top: 0,
      // Unlike the strip's own drag area, which deliberately runs the full
      // width including over the rail, this has nothing to do over the
      // rail: nothing there ever scrolls, so blurring it would only smear
      // the rail's own icon for no reason. Starts exactly where the content
      // column does.
      left: isCompact(context) ? 0 : _railWidth + 1,
      right: 0,
      height: WindowChrome.height,
      // BackdropFilter clips its own paint to this box either way, confirmed
      // by eye -- but without an explicit ClipRect its blur samples the
      // entire scene behind it, not just this strip, and the whole page
      // comes out smeared. The clip has to be explicit, not implied by the
      // Positioned around it.
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.45),
            ),
          ),
        ),
      ),
    );
  }

  /// The now-playing shade, drawn up from the bottom edge.
  ///
  /// Built only while it is showing, so the view's providers subscribe to
  /// nothing at all while it is closed.
  Widget _shadeLayer() {
    return AnimatedBuilder(
      animation: _shade,
      builder: (context, _) {
        if (_shade.value == 0) return const SizedBox.shrink();
        final progress = Curves.easeOutCubic.transform(_shade.value);
        // Fades in over the first part of the reveal and out over the last, so
        // the content is already legible while the panel is still travelling
        // and does not blink out of existence at the end.
        final opacity = Curves.easeOut.transform((_shade.value / 0.55).clamp(0.0, 1.0));
        final shade = Opacity(
          opacity: opacity,
          child: LayoutBuilder(
            builder: (context, constraints) => ClipRect(
              // An Align with a heightFactor reveals a full-size child from
              // the bottom up. Shrinking the child instead would reflow every
              // line of text on the way, which reads as a glitch rather than
              // a slide.
              child: Align(
                alignment: Alignment.bottomCenter,
                heightFactor: progress,
                child: SizedBox(
                  height: constraints.maxHeight,
                  width: constraints.maxWidth,
                  child: NowPlayingView(topInset: WindowChrome.height, onOpenArtist: _openArtistFromShade, onOpenAlbum: _openAlbumFromShade, onEditTrack: _editTrackFromShade),
                ),
              ),
            ),
          ),
        );
        if (!isCompact(context)) return shade;
        // Pulled down to close, like any sheet. A queue or lyrics that scroll
        // keep the gesture for themselves.
        return GestureDetector(
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) > 200) _toggleShade(open: false);
          },
          child: shade,
        );
      },
    );
  }

  Widget _rootFor(LibrarySection section) => switch (section) {
    LibrarySection.home => HomeView(onOpenAlbum: _openAlbum, onOpenArtist: _openArtist, onOpenCopyright: _openCopyright, onOpenPlaylist: _openPlaylist, onEditAlbum: _editAlbum, onEditArtist: _editArtist, onEditCopyright: _editCopyright, onEditTrack: _editTrack, onOpenSettings: _openSettingsToAddAFolder),
    LibrarySection.search => SearchView(onClear: _clearSearch, onOpenArtist: _openArtist, onOpenAlbum: _openAlbum, onOpenTag: _openTag, onOpenPlaylist: _openPlaylist, onOpenCopyright: _openCopyright, onEditTrack: _editTrack, onSeeMore: _seeMoreFromSearch),
    LibrarySection.albums => AlbumsView(onOpenAlbum: _openAlbum, onOpenTrack: (trackId) => ref.read(playerProvider.notifier).playTrack(trackId), onOpenSettings: _openSettingsToAddAFolder),
    LibrarySection.songs => SongsView(onOpenArtist: _openArtist, onOpenAlbum: _openAlbum, onEditTrack: _editTrack, onOpenSettings: _openSettingsToAddAFolder),
    LibrarySection.artists => ArtistsView(onOpenArtist: _openArtist, onOpenReview: _openCreditReview),
    LibrarySection.copyrights => CopyrightsView(onOpenCopyright: _openCopyright, onEditCopyright: _editCopyright),
    LibrarySection.tags => TagsView(onOpenTag: _openTag),
    LibrarySection.playlists => PlaylistsView(onOpenPlaylist: _openPlaylist),
    LibrarySection.settings => SettingsView(onOpenReview: _openCreditReview),
  };

  /// What the caption strip shows for a section's root page, before anything
  /// has been pushed onto its [_chromeStack].
  ///
  /// Parallels [_rootFor] one level up: that switch picks the page, this one
  /// picks what used to be that page's own toolbar row. Sections not yet
  /// migrated return null, which leaves the strip showing nothing but drag
  /// space for now -- the same as before this change, just without a toolbar
  /// underneath it either.
  Widget? _rootChromeFor(LibrarySection section) => switch (section) {
    LibrarySection.home => const HomeToolbar(),
    LibrarySection.search => SearchToolbar(controller: _searchController, focusNode: _searchFocus, onClear: _clearSearch),
    LibrarySection.albums => const AlbumsToolbar(),
    LibrarySection.songs => const SongsToolbar(),
    LibrarySection.artists => const ArtistsToolbar(),
    LibrarySection.copyrights => CopyrightsToolbar(onCreated: _openCopyright),
    LibrarySection.tags => const TagsToolbar(),
    LibrarySection.playlists => const PlaylistsToolbar(),
    // A static title, not its own toolbar widget: nothing here reads from a
    // provider, so there is nothing a dedicated widget would buy over this.
    LibrarySection.settings => SectionTitle(icon: Icons.settings, label: tr('Settings')),
  };
}

/// Everything worth knowing about the playback error just announced, in a
/// dialog rather than a SnackBar that vanishes in a few seconds.
///
/// The SnackBar's own text is already the short, human version; this adds
/// the recent log lines around it -- the resolved file, the codec, the raw
/// exception and its stack -- which is exactly what actually diagnosing a
/// failure needs and a SnackBar has no room for.
void _showPlaybackErrorDetails(BuildContext context, String message) {
  final logLines = AppLog.instance.recentLines(limit: 40).join('\n');
  final fullText = '$message\n\n$logLines';

  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Playback error')),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: SelectableText(
            fullText,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: fullText));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(tr('Copied')),
                duration: Duration(seconds: 2),
              ),
            );
          },
          icon: const Icon(Icons.copy_all_outlined, size: 18),
          label: Text(tr('Copy')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Close')),
        ),
      ],
    ),
  );
}

/// The navigation rail: the app name at the top, Settings at the foot.
class _Rail extends StatelessWidget {
  const _Rail({super.key, required this.selected, required this.onSelect, this.pendingCredits = 0, this.pendingChanges = 0});

  final LibrarySection selected;
  final ValueChanged<LibrarySection> onSelect;

  /// Credits waiting to be reviewed, badged onto Artists.
  final int pendingCredits;

  /// Changes from apps waiting for a decision, badged onto Settings.
  final int pendingChanges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final destinations = LibrarySection.railDestinations;
    final selectedIndex = destinations.indexOf(selected);

    return NavigationRail(
      // Settings is not one of the destinations, so nothing in the rail proper
      // is selected while it is open. A null index says exactly that.
      selectedIndex: selectedIndex < 0 ? null : selectedIndex,
      onDestinationSelected: (index) => onSelect(destinations[index]),
      labelType: NavigationRailLabelType.selected,
      backgroundColor: theme.colorScheme.surfaceContainerLow,
      groupAlignment: 0,
      // The rail's own scrolling, rather than a wrapper: labelled destinations
      // plus the logo and Settings do not fit once the player strip has taken
      // its share of a short window.
      scrollable: true,
      trailingAtBottom: true,
      leading: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: _LogoHome(selected: selected == LibrarySection.home, onTap: () => onSelect(LibrarySection.home)),
      ),
      trailing: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _RailFootButton(
          section: LibrarySection.settings,
          selected: selected == LibrarySection.settings,
          onTap: () => onSelect(LibrarySection.settings),
          badge: pendingChanges,
        ),
      ),
      destinations: [
        for (final section in destinations) NavigationRailDestination(icon: _badged(section, section.icon), selectedIcon: _badged(section, section.selectedIcon), label: Text(section.label)),
      ],
    );
  }

  /// Badges the Artists destination with the number of credits awaiting review.
  ///
  /// A count that nobody sees is a count nobody acts on, and the review queue
  /// is invisible by nature: the library looks finished either way.
  Widget _badged(LibrarySection section, IconData icon) {
    if (section != LibrarySection.artists || pendingCredits == 0) {
      return Icon(icon);
    }
    return Badge(label: Text('$pendingCredits'), child: Icon(icon));
  }
}

/// The sections on a phone: a row of tabs along the bottom, where a thumb
/// reaches. There are more than fit, so the row scrolls, and brings the selected
/// one into view by itself.
class _SectionBar extends StatelessWidget {
  /// On the tab of each section, to keep the selected one in sight.
  static final _tabKeys = {for (final section in LibrarySection.values) section: GlobalKey()};

  const _SectionBar({required this.controller, required this.selected, required this.onSelect, this.pendingCredits = 0, this.pendingChanges = 0});

  final TabController controller;
  final LibrarySection selected;
  final ValueChanged<LibrarySection> onSelect;

  /// See [_Rail].
  final int pendingCredits;
  final int pendingChanges;

  int _pendingIn(LibrarySection section) => switch (section) {
    LibrarySection.artists => pendingCredits,
    LibrarySection.settings => pendingChanges,
    _ => 0,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const sections = LibrarySection.tabDestinations;

    return Material(
      color: scheme.surfaceContainer,
      // The bar's height is fixed, so very large text stops growing here before
      // it runs out of the bar.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        // The whole width, also where every section fits in less.
        child: SizedBox(width: double.infinity, child: MouseScrollsSideways(
          inView: _tabKeys[selected],
          child: TabBar(
            key: const Key('section-tabs'),
            controller: controller,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            labelPadding: const EdgeInsets.symmetric(horizontal: 14),
            dividerHeight: 0,
            // A filled shape rather than an underline: under a row at the foot of
            // the screen, a line reads as belonging to the edge.
            indicator: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(16)),
            indicatorSize: TabBarIndicatorSize.tab,
            indicatorPadding: const EdgeInsets.symmetric(vertical: 5),
            splashBorderRadius: BorderRadius.circular(16),
            labelColor: scheme.onSecondaryContainer,
            unselectedLabelColor: scheme.onSurfaceVariant,
            labelStyle: theme.textTheme.labelMedium,
            unselectedLabelStyle: theme.textTheme.labelMedium,
            onTap: (index) => onSelect(sections[index]),
            tabs: [
              for (final section in sections)
                Tab(
                  key: _tabKeys[section],
                  height: 64,
                  iconMargin: const EdgeInsets.only(bottom: 2),
                  icon: Badge(
                    isLabelVisible: _pendingIn(section) > 0,
                    label: Text('${_pendingIn(section)}'),
                    child: Icon(section == selected ? section.selectedIcon : section.icon),
                  ),
                  text: section.label,
                ),
            ],
          ),
        )),
      ),
    );
  }
}

/// One section among those a phone swipes between.
///
/// Kept once built, like a section behind the rail. It also passes on a swipe
/// that a page of its own tabs has no more use for: Settings has tabs too, and
/// without this there would be no swiping back out of it.
class _SwipePage extends StatefulWidget {
  const _SwipePage({super.key, required this.child});

  final Widget child;

  @override
  State<_SwipePage> createState() => _SwipePageState();
}

class _SwipePageState extends State<_SwipePage> with AutomaticKeepAliveClientMixin {
  /// The sections being dragged by a swipe that started on tabs inside one.
  Drag? _drag;

  /// How fast that swipe is going. The inner tabs do not always say when the
  /// finger lifts: a hair away from their edge, they coast to it first, and the
  /// speed is lost by the time they come to rest.
  var _speed = VelocityTracker.withKind(PointerDeviceKind.touch);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _drag?.cancel();
    super.dispose();
  }

  bool _passOn(ScrollNotification notification) {
    // Only pages of tabs. A row of cards that has come to its end just stops.
    if (notification.metrics is! PageMetrics) return false;
    switch (notification) {
      case OverscrollNotification(:final dragDetails?):
        if (_drag == null) {
          _speed = VelocityTracker.withKind(PointerDeviceKind.touch);
          _drag = Scrollable.of(context).position.drag(DragStartDetails(globalPosition: dragDetails.globalPosition), () => _drag = null);
        }
        _follow(dragDetails);
      case ScrollUpdateNotification(:final dragDetails?):
        _follow(dragDetails);
      // Moving without a finger on it, or no longer moving: it has been let go.
      case OverscrollNotification() || ScrollUpdateNotification() || ScrollEndNotification():
        _letGo();
    }
    return false;
  }

  void _follow(DragUpdateDetails details) {
    if (_drag == null) return;
    if (details.sourceTimeStamp case final time?) _speed.addPosition(time, details.globalPosition);
    _drag!.update(details);
  }

  void _letGo() {
    final drag = _drag;
    if (drag == null) return;
    _drag = null;
    final velocity = Velocity(pixelsPerSecond: Offset(_speed.getVelocity().pixelsPerSecond.dx, 0));
    drag.end(DragEndDetails(velocity: velocity, primaryVelocity: velocity.pixelsPerSecond.dx));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return NotificationListener<ScrollNotification>(onNotification: _passOn, child: widget.child);
  }
}

/// Keeps a sideways drag on [child] from changing section: an editor is not a
/// page to leave by a slip of the thumb.
class _NoSwipe extends StatelessWidget {
  const _NoSwipe({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(excludeFromSemantics: true, onHorizontalDragUpdate: (_) {}, child: child);
}

/// The app's mark, which is also the way home.
///
/// A logo that goes to the home page is old enough as a convention to need no
/// label, which is the whole reason Home does not take a rail slot. What it
/// does need is to *look* pressable -- the mark sat here unclickable until the
/// home page existed, so anyone who had used the app before has already
/// learned that it does nothing. Hence a real hover state and a tooltip that
/// says where it goes rather than just naming the app.
class _LogoHome extends StatefulWidget {
  const _LogoHome({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LogoHome> createState() => _LogoHomeState();
}

class _LogoHomeState extends State<_LogoHome> {
  var _hovering = false;
  var _dragOver = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // Spring-loaded: holding a dragged item over the logo switches to Home
    // without dropping it, the way holding a file over a folder opens it.
    // The drag survives the switch because every section lives in an
    // IndexedStack and is therefore still mounted -- the one it started in
    // included -- so the gesture that began over in Albums is still live when
    // the home page appears underneath it.
    return DragTarget<HomeDrag>(
      onWillAcceptWithDetails: (_) {
        setState(() => _dragOver = true);
        widget.onTap();
        return true;
      },
      onLeave: (_) => setState(() => _dragOver = false),
      // Nothing is accepted here. The logo is a door, not a destination: a
      // drop has to land on an actual section so it has somewhere to go.
      onAcceptWithDetails: (_) => setState(() => _dragOver = false),
      builder: (context, candidate, rejected) => Tooltip(
      message: tr('Home'),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: Material(
          color: _dragOver
              ? scheme.primary
              : widget.selected
                  ? scheme.secondaryContainer
                  : _hovering
                      ? scheme.surfaceContainerHighest
                      : Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onTap,
            // A house until the app has a mark of its own: the "m" that stood
            // here read as a letter, not as a way home.
            child: Padding(
              key: const Key('rail-home'),
              padding: const EdgeInsets.all(10),
              child: Icon(
                widget.selected ? Icons.home : Icons.home_outlined,
                size: 28,
                color: _dragOver
                    ? scheme.onPrimary
                    : widget.selected
                        ? scheme.onSecondaryContainer
                        : scheme.primary,
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// A rail entry pinned below the destinations.
///
/// NavigationRail only bottom-aligns its `trailing` widget, and a destination
/// is always part of the scrolling group, so a bottom-aligned Settings has to
/// be built by hand. It is shaped to match a real destination -- pill
/// indicator, icon, label underneath -- because looking like a different kind
/// of control would suggest it does a different kind of thing.
class _RailFootButton extends StatelessWidget {
  const _RailFootButton({required this.section, required this.selected, required this.onTap, this.badge = 0});

  final LibrarySection section;
  final bool selected;
  final VoidCallback onTap;

  /// A count to show on the button; nothing when 0.
  final int badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SizedBox(
      width: 56,

      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 6),

          height: 32,
          decoration: ShapeDecoration(shape: const StadiumBorder(), color: selected ? scheme.secondaryContainer : Colors.transparent),
          child: Center(
            child: Badge(
              isLabelVisible: badge > 0,
              label: Text('$badge'),
              child: Icon(selected ? section.selectedIcon : section.icon, size: 20, color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}
