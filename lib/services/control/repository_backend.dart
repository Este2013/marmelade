import 'dart:async';

import 'package:drift/drift.dart' show TableUpdate, TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:marmelade_control/marmelade_control.dart';

import '../../core/experimental.dart';
import '../../app/providers.dart';
import '../../data/db/database.dart';
import '../../data/repositories/edit_repository.dart';
import '../../data/repositories/queue_repository.dart';
import '../../data/repositories/search_repository.dart';
import '../../domain/models/copyright_map.dart';
import '../../domain/models/copyright_parts.dart';
import '../../domain/models/versions.dart';
import '../../domain/models/library_views.dart';
import '../audio/playback_engine.dart';
import '../audio/player_controller.dart';
import 'control_backend.dart';
import 'edits/change_service.dart';

/// The [ControlBackend] the app runs: the API's types, built from the same
/// repositories and the same player the screens use.
///
/// Reads go through the repositories' own queries, so a result here is what
/// the matching page would show. Playback goes through [PlayerController],
/// the same path as the media keys. There is no SQL in this file, and there
/// must never be: every stale-data bug so far came from a path that skipped a
/// repository step.
class RepositoryControlBackend implements ControlBackend {
  RepositoryControlBackend(
    this._container, {
    required this.appVersion,
    required this.buildMode,
    this.changeService,
  }) {
    _changeSubscription = changeService?.events.listen((event) {
      if (!_changeUpdates.isClosed) _changeUpdates.add(event.change);
    });
    _playerSubscription = _container.listen<PlayerSnapshot>(
      playerProvider,
      _onPlayer,
    );
    _tableSubscription = _db
        .tableUpdates(const TableUpdateQuery.any())
        .listen(_onTables);
  }

  final ProviderContainer _container;

  /// Runs edits. Without one, the API is read-and-play only and does not
  /// advertise edits.
  final ChangeService? changeService;
  StreamSubscription<ChangeEvent>? _changeSubscription;
  final _changeUpdates = StreamController<ChangeDto>.broadcast(sync: true);

  @override
  final String appVersion;

  @override
  final String buildMode;

  late final ProviderSubscription<PlayerSnapshot> _playerSubscription;
  late final StreamSubscription<Set<TableUpdate>> _tableSubscription;

  final _playerChanges = StreamController<void>.broadcast(sync: true);
  final _queueChanges = StreamController<void>.broadcast(sync: true);
  final _libraryChanges = StreamController<Set<String>>.broadcast(sync: true);

  MarmeladeDatabase get _db => _container.read(databaseProvider);
  PlayerController get _player => _container.read(playerProvider.notifier);
  PlayerSnapshot get _snapshot => _container.read(playerProvider);

  /// Stops listening to the player and the database. Called before the
  /// database closes; nothing here may touch it afterwards.
  Future<void> dispose() async {
    _playerSubscription.close();
    await _tableSubscription.cancel();
    await _playerChanges.close();
    await _queueChanges.close();
    await _libraryChanges.close();
    await _changeSubscription?.cancel();
    await _changeUpdates.close();
  }

  // ---------------------------------------------------------------- changes

  void _onPlayer(PlayerSnapshot? before, PlayerSnapshot after) {
    if (before == null ||
        before.status != after.status ||
        before.current?.trackId != after.current?.trackId ||
        before.current?.title != after.current?.title ||
        before.currentIndex != after.currentIndex ||
        before.duration != after.duration ||
        before.volume != after.volume ||
        before.speed != after.speed ||
        before.repeat != after.repeat ||
        before.isShuffled != after.isShuffled ||
        before.errorMessage != after.errorMessage) {
      if (!_playerChanges.isClosed) _playerChanges.add(null);
    }
    if (before == null || !_sameQueue(before.queue, after.queue)) {
      if (!_queueChanges.isClosed) _queueChanges.add(null);
    }
  }

  static bool _sameQueue(List<QueueEntry> a, List<QueueEntry> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].itemId != b[i].itemId) return false;
    }
    return true;
  }

  /// Which tables mean which kind of thing changed. Tables not listed --
  /// settings, the queue, play history, scan bookkeeping, the search index,
  /// home -- are not library content a client shows.
  static const _kindOfTable = {
    'artists': 'artist',
    'artist_aliases': 'artist',
    'artist_links': 'artist',
    'artist_memberships': 'artist',
    'artist_tags': 'artist',
    'character_voices': 'artist',
    'albums': 'album',
    'album_aliases': 'album',
    'album_credits': 'album',
    'album_tags': 'album',
    'tracks': 'track',
    'track_aliases': 'track',
    'track_credits': 'track',
    'track_subjects': 'track',
    'track_tags': 'track',
    'media_files': 'track',
    'lyrics': 'track',
    'copyrights': 'copyright',
    'copyright_aliases': 'copyright',
    'playlists': 'playlist',
    'playlist_items': 'playlist',
    'playlist_tags': 'playlist',
    'playlist_track_order': 'playlist',
    'tags': 'tag',
    'tag_aliases': 'tag',
    'tag_categories': 'tag',
  };

  void _onTables(Set<TableUpdate> updates) {
    final kinds = {
      for (final update in updates)
        ?_kindOfTable[update.table],
    };
    if (kinds.isNotEmpty && !_libraryChanges.isClosed) {
      _libraryChanges.add(kinds);
    }
  }

  @override
  Stream<void> get playerChanges => _playerChanges.stream;

  @override
  Stream<void> get queueChanges => _queueChanges.stream;

  @override
  Stream<Set<String>> get libraryChanges => _libraryChanges.stream;

  @override
  Stream<ChangeDto> get changeUpdates => _changeUpdates.stream;

  // ---------------------------------------------------------------- edits

  ChangeService get _edits => changeService ??
      (throw const ControlError.unavailable('Edits are not available.'));

  @override
  List<OperationInfo> get operations => changeService?.registry.catalogue ?? const [];

  @override
  Future<ChangeDto> submitChange(ChangeRequest request, {required String client}) async {
    try {
      return await _edits.submit(request, client: client);
    } on PolicyRefused catch (e) {
      throw ControlError(
        403,
        ErrorCodes.policyDenied,
        '${_tierLabel(e.tier)} is turned off. It can be changed in marmelade, '
        'under Settings > Connections > What apps may do.',
        details: {'tier': e.tier.name, 'ops': e.ops},
      );
    } on ChangeProblems catch (e) {
      throw ControlError.badRequest(
        e.problems.length == 1
            ? e.problems.single.message
            : 'Some operations could not be done as asked; nothing was changed.',
        details: operationProblemsJson(e.problems),
      );
    }
  }

  static String _tierLabel(PolicyTier tier) => switch (tier) {
        PolicyTier.playback => 'Playback control',
        PolicyTier.collections => 'Editing playlists, tags and favourites',
        PolicyTier.notesNamesLinks => 'Editing notes, other names, links, lyrics and pictures',
        PolicyTier.renameKindCredits => 'Renaming and editing credits',
        PolicyTier.mergeSplitDelete => 'Merging, splitting and deleting',
      };

  @override
  Future<PageDto<ChangeDto>> changes({ChangeStatus? status, required int offset, required int limit}) async {
    final edits = _edits;
    return PageDto(
      items: await edits.list(status: status, limit: limit, offset: offset),
      offset: offset,
      limit: limit,
      total: await edits.count(status: status),
    );
  }

  @override
  Future<ChangeDto?> change(int id) => _edits.get(id);

  @override
  Future<ChangeDto> withdrawChange(int id, {required String client}) async {
    try {
      return await _edits.withdraw(id, client: client);
    } on ChangeProblems catch (e) {
      throw ControlError(409, ErrorCodes.conflict, e.problems.single.message);
    }
  }

  // ---------------------------------------------------------------- search

  static const _searchOrder = [
    RefKind.artist,
    RefKind.album,
    RefKind.copyright,
    RefKind.playlist,
    RefKind.tag,
    RefKind.track,
  ];

  /// Null for what is not searched for: a franchise's parts are reached
  /// through the franchise.
  static SearchEntity? _entityOf(RefKind kind) => switch (kind) {
        RefKind.artist => SearchEntity.artist,
        RefKind.album => SearchEntity.album,
        RefKind.track => SearchEntity.track,
        RefKind.copyright => SearchEntity.copyright,
        RefKind.playlist => SearchEntity.playlist,
        RefKind.tag => SearchEntity.tag,
        RefKind.part || RefKind.versions => null,
      };

  static RefKind _kindOf(SearchEntity entity) => switch (entity) {
        SearchEntity.artist => RefKind.artist,
        SearchEntity.album => RefKind.album,
        SearchEntity.track => RefKind.track,
        SearchEntity.copyright => RefKind.copyright,
        SearchEntity.playlist => RefKind.playlist,
        SearchEntity.tag => RefKind.tag,
      };

  @override
  Future<SearchResultDto> search(
    String query, {
    Set<RefKind>? kinds,
    required int perKind,
  }) async {
    final entities = kinds?.map(_entityOf).nonNulls.toSet();
    // Only kinds that are not searched for: nothing to find, rather than
    // everything.
    if (entities != null && entities.isEmpty) {
      return SearchResultDto(query: query, candidates: const [], totals: const {}, truncated: false);
    }
    final results = await _container.read(searchRepositoryProvider).search(
          query,
          perKind: perKind,
          kinds: entities,
        );
    final terms = searchTerms(query);

    final byKind = <RefKind, List<CandidateDto>>{
      RefKind.artist: [
        for (final a in results.artists)
          CandidateDto(
            ref: Ref.artist(a.id),
            name: a.name,
            disambiguation: a.disambiguation,
            artistKind: a.kind,
            matchedName: _matchedOtherName(terms, a.name, a.aliases),
            context: _counts(a.trackCount, 'track', a.albumCount, 'release'),
          ),
      ],
      RefKind.album: [
        for (final a in results.albums)
          CandidateDto(
            ref: Ref.album(a.id),
            name: a.title,
            subtitle: a.artistName,
            matchedName: _matchedOtherName(terms, a.title, a.aliases),
            context: [
              if (a.releaseYear != null) '${a.releaseYear}',
              _plural(a.trackCount, 'track'),
            ].join(' · '),
          ),
      ],
      RefKind.copyright: [
        for (final c in results.copyrights)
          CandidateDto(
            ref: Ref.copyright(c.id),
            name: c.name,
            matchedName: _matchedOtherName(terms, c.name, c.aliases),
            context: _counts(c.characterCount, 'character', c.trackCount, 'track'),
          ),
      ],
      RefKind.playlist: [
        for (final p in results.playlists)
          CandidateDto(
            ref: Ref.playlist(p.id),
            name: p.name,
            context: _plural(p.trackCount, 'track'),
          ),
      ],
      RefKind.tag: [
        for (final t in results.tags)
          CandidateDto(
            ref: Ref.tag(t.id),
            name: t.name,
            subtitle: t.categoryName,
            context: _plural(t.trackCount, 'track'),
          ),
      ],
      RefKind.track: [
        for (final t in results.tracks)
          CandidateDto(
            ref: Ref.track(t.id),
            name: t.title,
            subtitle: [
              _artistLine(t.credits),
              if (t.albumTitle != null) t.albumTitle!,
            ].join(' — '),
            // The spelling on the file, when that is what was searched for.
            matchedName: _matchedOtherName(terms, t.title, [
              for (final c in t.credits)
                if (c.creditedAs != null) c.creditedAs!,
            ]),
          ),
      ],
    };

    final best = results.best == null
        ? null
        : Ref(_kindOf(results.best!.entity), results.best!.id);
    final ordered = <CandidateDto>[];
    if (best != null) {
      final lead = byKind[best.kind]!.where((c) => c.ref == best).firstOrNull;
      if (lead != null) ordered.add(lead);
    }
    for (final kind in _searchOrder) {
      for (final candidate in byKind[kind]!) {
        if (candidate.ref != best) ordered.add(candidate);
      }
    }

    return SearchResultDto(
      query: query,
      best: best,
      candidates: ordered,
      totals: {
        for (final e in results.totals.entries) _kindOf(e.key).name: e.value,
      },
      truncated: results.truncated,
    );
  }

  /// The other name that the search words were found in, when they were not
  /// found in the name itself -- so "かめりあ" finding Camellia says why.
  static String? _matchedOtherName(
    List<String> terms,
    String name,
    List<String> otherNames,
  ) {
    if (terms.isEmpty) return null;
    bool matches(String text) {
      final folded = foldForSearch(text);
      return terms.every(folded.contains);
    }

    if (matches(name)) return null;
    for (final other in otherNames) {
      if (matches(other)) return other;
    }
    return null;
  }

  static String _plural(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

  static String _counts(int a, String aNoun, int b, String bNoun) =>
      '${_plural(a, aNoun)} · ${_plural(b, bNoun)}';

  static String _artistLine(List<TrackCreditRef> credits) {
    final main = credits.where((c) => c.role == CreditRole.mainArtist.name);
    final shown = main.isEmpty ? credits.take(1) : main;
    return shown.map((c) => c.name).join(', ');
  }

  // ---------------------------------------------------------------- artists

  @override
  Future<ArtistDto?> artist(int id) async {
    final library = _container.read(libraryRepositoryProvider);
    final edit = _container.read(editRepositoryProvider);
    final cards =
        await library.watchArtists(ids: [id], withTracksOnly: false).first;
    if (cards.isEmpty) return null;
    final card = cards.first;
    final details = await edit.watchArtist(id).first;
    if (details == null) return null;
    final links = await edit.watchArtistLinks(id).first;

    MemberDto member(MembershipRow row) => MemberDto(
          ref: Ref.artist(row.artistId),
          name: row.name,
          artistKind: row.kind.name,
          role: row.role,
        );

    final notes = details.description?.trim();
    return ArtistDto(
      ref: Ref.artist(id),
      name: details.name,
      artistKind: details.kind.name,
      sortName: details.sortName,
      disambiguation: details.disambiguation,
      otherNames: [for (final a in details.aliases) _otherName(a)],
      links: [
        for (final l in links)
          LinkDto(url: l.url, kind: l.kind.name, label: l.label),
      ],
      members: [for (final m in details.members) member(m)],
      memberOf: [for (final m in details.memberOf) member(m)],
      voices: [
        for (final v in details.voices) NamedRef(Ref.artist(v.id), v.name),
      ],
      copyright: details.copyrightId == null
          ? null
          : NamedRef(
              Ref.copyright(details.copyrightId!), details.copyrightName ?? ''),
      tags: card.tags,
      trackCount: card.trackCount,
      albumCount: card.albumCount,
      notes: notes == null || notes.isEmpty ? null : UntrustedText(notes),
      isFavorite: card.isFavorite,
      hasPicture: details.imagePath != null,
    );
  }

  Future<bool> _artistExists(int id) async => (await _container
          .read(libraryRepositoryProvider)
          .watchArtists(ids: [id], withTracksOnly: false)
          .first)
      .isNotEmpty;

  @override
  Future<PageDto<TrackDto>?> artistTracks(int id,
      {required int offset, required int limit}) async {
    if (!await _artistExists(id)) return null;
    final rows = await _container
        .read(libraryRepositoryProvider)
        .watchTracks(artistId: id, sort: LibrarySort.albumThenTrack)
        .first;
    return _page(rows, offset, limit, _trackDto);
  }

  @override
  Future<PageDto<AlbumSummaryDto>?> artistAlbums(int id,
      {required int offset, required int limit}) async {
    if (!await _artistExists(id)) return null;
    final albums = await _container
        .read(libraryRepositoryProvider)
        .watchArtistAlbums(id)
        .first;
    return _page(albums, offset, limit, _albumSummary);
  }

  // ----------------------------------------------------------------- albums

  @override
  Future<AlbumDto?> album(int id) async {
    final library = _container.read(libraryRepositoryProvider);
    final card = await library.album(id);
    if (card == null) return null;
    final details = await _container.read(editRepositoryProvider).watchAlbum(id).first;
    final tracks =
        await library.watchTracks(albumId: id, sort: LibrarySort.trackNumber).first;
    final copyrights = await _container
        .read(copyrightRepositoryProvider)
        .watchCopyrightsOfAlbum(id)
        .first;
    return AlbumDto(
      summary: _albumSummary(card),
      otherNames: [for (final a in details?.aliases ?? const <AliasRow>[]) _otherName(a)],
      copyrights: [
        for (final c in copyrights) NamedRef(Ref.copyright(c.id), c.name),
      ],
      tracks: [for (final t in tracks) _trackDto(t)],
    );
  }

  // ----------------------------------------------------------------- tracks

  @override
  Future<TrackDto?> track(int id) async {
    final rows =
        await _container.read(libraryRepositoryProvider).tracksByIds([id]);
    if (rows.isEmpty) return null;
    final details =
        await _container.read(editRepositoryProvider).watchTrack(id).first;
    final copyright = await _container
        .read(copyrightRepositoryProvider)
        .copyrightOfTrack(id);
    final (groups, members) = experimentalFranchises
        ? await _container.read(versionRepositoryProvider).watchForTrack(id).first
        : (const <VersionGroupRow>[], const <VersionMemberRow>[]);
    return _trackDto(
      rows.first,
      otherNames: [
        for (final a in details?.aliases ?? const <AliasRow>[]) _otherName(a),
      ],
      copyright: copyright.id == null
          ? null
          : NamedRef(Ref.copyright(copyright.id!), copyright.name ?? ''),
      versions: [
        for (final g in groups)
          TrackVersionDto(
            group: NamedRef(Ref.versions(g.id), g.name),
            kind: g.kind,
            variant: members.firstWhere((m) => m.groupId == g.id && m.trackId == id).variant,
            trackCount: members.where((m) => m.groupId == g.id).length,
          ),
      ],
      subjects: [
        if (experimentalFranchises)
          for (final a in details?.subjects ?? const <ArtistRef>[])
            NamedRef(Ref.artist(a.id), a.name),
      ],
    );
  }

  // --------------------------------------------------------------- versions

  @override
  Future<VersionGroupDto?> versions(int id) async {
    if (!experimentalFranchises) return null;
    final repository = _container.read(versionRepositoryProvider);
    final group = await repository.group(id);
    if (group == null) return null;
    final members = await repository.membersOf(id);
    final tracks = await _versionTracks([for (final m in members) (m.trackId, m.variant, m.note)]);
    return VersionGroupDto(
      ref: Ref.versions(id),
      name: group.name,
      kind: group.kind,
      notes: group.notes == null ? null : UntrustedText(group.notes!),
      source: group.source,
      tracks: tracks,
    );
  }

  @override
  Future<(List<VersionSuggestionDto>, bool)> versionSuggestions({
    Ref? scope,
    required int limit,
  }) async {
    if (!experimentalFranchises) return (const <VersionSuggestionDto>[], false);
    final repository = _container.read(versionRepositoryProvider);
    final within = scope == null ? null : (await _trackIdsOf(scope))?.toSet();
    if (scope != null && within == null) throw ControlError.notFound('There is no $scope.');
    final all = suggestVersions(await repository.candidates());
    final picked = [
      for (final s in all)
        if (within == null || s.members.any((m) => within.contains(m.$1))) s,
    ];
    final names = <int, String>{};
    for (final s in picked) {
      if (s.groupId != null && !names.containsKey(s.groupId)) {
        names[s.groupId!] = (await repository.group(s.groupId!))?.name ?? s.name;
      }
    }
    return (
      [
        for (final s in picked.take(limit))
          VersionSuggestionDto(
            group: s.groupId == null ? null : NamedRef(Ref.versions(s.groupId!), names[s.groupId]!),
            name: s.name,
            tracks: await _versionTracks([for (final (id, v) in s.members) (id, v, null)]),
          ),
      ],
      picked.length > limit,
    );
  }

  /// (track, version, note) as a group lists them: with album and artist, so
  /// a reader can tell the songs apart.
  Future<List<VersionTrackDto>> _versionTracks(List<(int, String?, String?)> members) async {
    final rows = {
      for (final t in await _container
          .read(libraryRepositoryProvider)
          .tracksByIds([for (final m in members) m.$1]))
        t.id: t,
    };
    return [
      for (final (id, variant, note) in members)
        if (rows[id] case final t?)
          VersionTrackDto(
            track: NamedRef(Ref.track(id), t.title),
            variant: variant,
            album: t.albumId == null ? null : NamedRef(Ref.album(t.albumId!), t.albumTitle ?? ''),
            artistName: t.mainCredits.isEmpty ? null : t.mainCredits.map((c) => c.name).join(', '),
            note: note == null ? null : UntrustedText(note),
          ),
    ];
  }

  // ------------------------------------------------------------- copyrights

  @override
  Future<CopyrightDto?> copyright(int id) async {
    final repository = _container.read(copyrightRepositoryProvider);
    final card = await repository.watchCopyright(id).first;
    if (card == null) return null;
    final characters = await repository.watchCharacters(id).first;
    final parts = _container.read(partRepositoryProvider);
    final rows = experimentalFranchises
        ? await parts.watchParts(id).first
        : const <PartRow>[];
    final members = await parts.watchMemberships(id).first;
    final placed = {for (final m in members) m.trackId};
    final notPlaced = rows.isEmpty
        ? 0
        : (await _container
                .read(libraryRepositoryProvider)
                .watchTracks(copyrightId: id, sort: LibrarySort.albumThenTrack)
                .first)
            .where((t) => !placed.contains(t.id))
            .length;
    return CopyrightDto(
      ref: Ref.copyright(id),
      name: card.name,
      otherNames: [
        for (final a in card.aliases) OtherName(name: a, kind: 'alias'),
      ],
      characters: [
        for (final c in characters) NamedRef(Ref.artist(c.id), c.name),
      ],
      albumCount: card.albumCount,
      trackCount: card.trackCount,
      hasPicture: card.imagePath != null,
      parts: [
        for (final p in _treeOrder(rows))
          _partDto(p, rows, members.where((m) => m.partId == p.id).length),
      ],
      notPlacedCount: notPlaced,
      links: [
        if (experimentalFranchises)
          for (final l in await parts.linksOf(id)) _linkDto(l),
      ],
    );
  }

  @override
  Future<PartDto?> part(int id) async {
    if (!experimentalFranchises) return null;
    final parts = _container.read(partRepositoryProvider);
    final part = await parts.part(id);
    if (part == null) return null;
    final rows = await parts.watchParts(part.copyrightId).first;
    final members = await parts.membersOf(id);
    final titles = {
      for (final t in await _container
          .read(libraryRepositoryProvider)
          .tracksByIds([for (final m in members) m.trackId]))
        t.id: t.title,
    };
    return _partDto(part, rows, members.length, links: [
      for (final l in await parts.linksOf(part.copyrightId))
        if (l.fromPartId == id || l.toPartId == id) _linkDto(l),
    ], tracks: [
      for (final m in members)
        PartTrackDto(
          track: NamedRef(Ref.track(m.trackId), titles[m.trackId] ?? ''),
          role: m.role,
          note: m.note == null ? null : UntrustedText(m.note!),
        ),
    ]);
  }

  static PartLinkDto _linkDto(PartLinkRow l) => PartLinkDto(
        from: Ref.part(l.fromPartId),
        to: Ref.part(l.toPartId),
        label: l.label == null ? null : UntrustedText(l.label!),
        style: l.style,
        oneWay: l.oneWay,
      );

  static PartDto _partDto(PartRow p, List<PartRow> all, int trackCount,
      {List<PartTrackDto>? tracks, List<PartLinkDto>? links}) {
    final siblings = [for (final s in all) if (s.parentId == p.parentId) s.id];
    return PartDto(
      ref: Ref.part(p.id),
      name: p.name,
      kind: p.kind,
      copyright: Ref.copyright(p.copyrightId),
      parent: p.parentId == null ? null : Ref.part(p.parentId!),
      position: siblings.indexOf(p.id),
      releaseDate: p.releaseDate,
      notes: p.notes == null ? null : UntrustedText(p.notes!),
      trackCount: trackCount,
      source: p.source,
      tracks: tracks,
      height: p.height,
      branchOf: p.branchOf == null ? null : Ref.part(p.branchOf!),
      hasPicture: p.imageId != null,
      shape: switch (MapShape.tryDecode(p.mapShape)) {
        final shape? => shape.toJson(),
        null => null,
      },
      links: links,
    );
  }

  /// [rows] parents first, each followed by what is inside it, siblings in
  /// order. [rows] comes sorted by order already.
  static List<PartRow> _treeOrder(List<PartRow> rows) {
    final ids = {for (final r in rows) r.id};
    final out = <PartRow>[];
    final seen = <int>{};
    void walk(int? parent) {
      for (final r in rows) {
        final top = parent == null && (r.parentId == null || !ids.contains(r.parentId));
        if ((top || (parent != null && r.parentId == parent)) && seen.add(r.id)) {
          out.add(r);
          walk(r.id);
        }
      }
    }

    walk(null);
    return out;
  }

  @override
  Future<List<LyricsDocumentDto>?> lyrics(int trackId) async {
    final rows = await _container.read(libraryRepositoryProvider).tracksByIds([trackId]);
    if (rows.isEmpty) return null;
    final lyrics = await _container.read(lyricsRepositoryProvider).watch(trackId).first;
    return [
      for (final entry in lyrics.all)
        LyricsDocumentDto(
          language: entry.language,
          format: entry.format.name,
          text: UntrustedText(entry.raw ?? ''),
          linked: entry.filePath != null,
          offsetMs: entry.offset.inMilliseconds,
        ),
    ];
  }

  // -------------------------------------------------------- playlists, tags

  static PlaylistSummaryDto _playlistSummary(PlaylistCard p) => PlaylistSummaryDto(
        ref: Ref.playlist(p.id),
        name: p.name,
        kind: p.kind,
        trackCount: p.trackCount,
        parent: p.parentId == null ? null : Ref.playlist(p.parentId!),
        description: p.description == null || p.description!.trim().isEmpty
            ? null
            : UntrustedText(p.description!),
        childCount: p.childCount,
        isPinned: p.isPinned,
      );

  @override
  Future<List<PlaylistSummaryDto>> playlists() async => [
        for (final p in await _container.read(playlistRepositoryProvider).watchPlaylists().first)
          _playlistSummary(p),
      ];

  @override
  Future<PlaylistDto?> playlist(int id, {required int offset, required int limit}) async {
    final repository = _container.read(playlistRepositoryProvider);
    final all = await repository.watchPlaylists().first;
    final card = all.where((p) => p.id == id).firstOrNull;
    if (card == null) return null;
    final ids = await _trackIdsOf(Ref.playlist(id)) ?? const <int>[];
    return PlaylistDto(
      summary: _playlistSummary(card),
      children: [
        for (final p in all)
          if (p.parentId == id) NamedRef(Ref.playlist(p.id), p.name),
      ],
      tracks: await _trackPage(ids, offset, limit),
    );
  }

  /// A page of [ids] hydrated as tracks: only the page is read in full.
  Future<PageDto<TrackDto>> _trackPage(List<int> ids, int offset, int limit) async {
    final start = offset.clamp(0, ids.length);
    final end = (offset + limit).clamp(0, ids.length);
    final rows = await _container.read(libraryRepositoryProvider).tracksByIds(ids.sublist(start, end));
    return PageDto(items: [for (final r in rows) _trackDto(r)], offset: offset, limit: limit, total: ids.length);
  }

  @override
  Future<List<TagSummaryDto>> tags() async => [
        for (final t in await _container.read(tagRepositoryProvider).watchTags().first)
          TagSummaryDto(ref: Ref.tag(t.id), name: t.name, trackCount: t.trackCount, category: t.categoryName),
      ];

  @override
  Future<TagDto?> tag(int id, {required int offset, required int limit}) async {
    final tags = _container.read(tagRepositoryProvider);
    final library = _container.read(libraryRepositoryProvider);
    final card = (await tags.watchTags(ids: [id]).first).firstOrNull;
    if (card == null) return null;
    final artistIds = await tags.watchArtistIdsWithTag(id).first;
    final albumIds = await tags.watchAlbumIdsWithTag(id).first;
    final trackIds = await tags.watchTrackIdsWithTag(id).first;
    return TagDto(
      summary: TagSummaryDto(ref: Ref.tag(id), name: card.name, trackCount: card.trackCount, category: card.categoryName),
      artists: [
        for (final a in await library.watchArtists(ids: artistIds, withTracksOnly: false).first)
          NamedRef(Ref.artist(a.id), a.name),
      ],
      albums: [
        for (final a in await library.watchAlbums(ids: albumIds, includeSingles: true).first)
          NamedRef(Ref.album(a.id), a.title),
      ],
      tracks: await _trackPage(trackIds, offset, limit),
    );
  }

  // ----------------------------------------------------------------- player

  @override
  Future<PlayerDto> player() async {
    final snapshot = _snapshot;
    final current = snapshot.current;
    // Hydrated from the library rather than from the snapshot's own
    // PlayableTrack: that one carries only the canonical names in one line,
    // and a client needs the credits as the file spelled them.
    TrackDto? track;
    if (current != null) {
      final rows = await _container
          .read(libraryRepositoryProvider)
          .tracksByIds([current.trackId]);
      if (rows.isNotEmpty) track = _trackDto(rows.first);
    }
    final engine = _container.read(playbackEngineProvider);
    return PlayerDto(
      status: snapshot.status.name,
      track: track,
      positionMs: snapshot.hasTrack ? engine.position.inMilliseconds : 0,
      durationMs: snapshot.duration.inMilliseconds,
      volume: snapshot.volume,
      speed: snapshot.speed,
      repeat: snapshot.repeat.name,
      shuffled: snapshot.isShuffled,
      queueIndex: snapshot.currentIndex,
      queueLength: snapshot.queue.length,
      error: snapshot.errorMessage,
    );
  }

  @override
  ({int positionMs, int durationMs, bool playing}) get position {
    final snapshot = _snapshot;
    final engine = _container.read(playbackEngineProvider);
    return (
      positionMs: snapshot.hasTrack ? engine.position.inMilliseconds : 0,
      durationMs: snapshot.duration.inMilliseconds,
      playing: snapshot.status == PlaybackStatus.playing,
    );
  }

  @override
  Future<PageDto<QueueEntryDto>> queue(
      {required int offset, required int limit}) async {
    final snapshot = _snapshot;
    final entries = snapshot.queue;
    final end = (offset + limit).clamp(0, entries.length);
    final start = offset.clamp(0, entries.length);
    return PageDto(
      items: [
        for (var i = start; i < end; i++)
          QueueEntryDto(
            index: i,
            track: Ref.track(entries[i].trackId),
            title: entries[i].title,
            artistLine: entries[i].artistLine,
            albumTitle: entries[i].albumTitle,
            durationMs: entries[i].durationMs,
            isCurrent: i == snapshot.currentIndex,
            isMissing: entries[i].isMissing || entries[i].isAway,
          ),
      ],
      offset: offset,
      limit: limit,
      total: entries.length,
    );
  }

  @override
  Future<void> command(PlayerCommand command) async {
    final player = _player;
    switch (command) {
      case PlayerCommand.toggle:
        await player.togglePlayPause();
      case PlayerCommand.play:
        // Resume when something is loaded; otherwise the toggle is what knows
        // how to pick the queue back up after a restart.
        if (_snapshot.isPlaying) return;
        if (_snapshot.hasTrack) {
          await player.resume();
        } else {
          await player.togglePlayPause();
        }
      case PlayerCommand.pause:
        await player.pause();
      case PlayerCommand.next:
        await player.next();
      case PlayerCommand.previous:
        await player.previous();
      case PlayerCommand.stop:
        await player.stop();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (!_snapshot.hasTrack) {
      throw const ControlError.unavailable('Nothing is loaded to seek in.');
    }
    final duration = _snapshot.duration;
    _player.seek(position > duration && duration > Duration.zero
        ? duration
        : position);
  }

  @override
  Future<void> setVolume(double volume) async => _player.setVolume(volume);

  @override
  Future<void> setRepeat(String mode) async {
    final repeat = QueueRepeat.values.where((r) => r.name == mode).firstOrNull;
    if (repeat == null) {
      throw ControlError.badRequest('repeat must be one of '
          '${QueueRepeat.values.map((r) => r.name).join(', ')}');
    }
    _player.setRepeat(repeat);
  }

  @override
  Future<void> setShuffle(bool on) async {
    if (on == _snapshot.isShuffled) return;
    if (on) {
      await _player.shuffleQueue();
    } else {
      await _player.unshuffleQueue();
    }
  }

  QueueEntry _entryAt(int index, String name) {
    final queue = _snapshot.queue;
    if (index < 0 || index >= queue.length) {
      throw ControlError.badRequest(queue.isEmpty
          ? 'The queue is empty.'
          : '$name must be from 0 to ${queue.length - 1}.');
    }
    return queue[index];
  }

  @override
  Future<void> queueRemove(int index) =>
      _player.removeFromQueue(_entryAt(index, 'index').itemId);

  @override
  Future<void> queueMove(int from, int to) async {
    final moving = _entryAt(from, 'from');
    _entryAt(to, 'to');
    if (from == to) return;
    // The player places an entry before another one; work out which entry
    // ends up after it at its new place.
    final rest = [for (final e in _snapshot.queue) if (e.itemId != moving.itemId) e];
    final before = to < rest.length ? rest[to].itemId : null;
    await _player.moveInQueue(moving.itemId, beforeItemId: before);
  }

  @override
  Future<void> queueClear() => _player.clearQueue();

  @override
  Future<void> play(List<Ref> items,
      {required PlayMode mode, int start = 0}) async {
    if (items.isEmpty) {
      throw const ControlError.badRequest('items is empty');
    }
    final ids = <int>[];
    for (final item in items) {
      final found = await _trackIdsOf(item);
      if (found == null) throw ControlError.notFound('No $item');
      ids.addAll(found);
    }
    if (ids.isEmpty) {
      throw const ControlError.badRequest('There are no tracks to play there.');
    }

    // Where the queue says it came from: the one thing played, or the user.
    final single = items.length == 1 ? items.first : null;
    final source = switch (single?.kind) {
      RefKind.album => QueueSource.album,
      RefKind.artist => QueueSource.artist,
      RefKind.playlist => QueueSource.playlist,
      RefKind.tag => QueueSource.tag,
      RefKind.copyright => QueueSource.copyright,
      _ => QueueSource.user,
    };
    final refId = single?.kind == RefKind.track ? null : single?.id;

    switch (mode) {
      case PlayMode.replace:
        if (start < 0 || start >= ids.length) {
          throw ControlError.badRequest(
              'start must be between 0 and ${ids.length - 1}');
        }
        await _player.playAll(ids,
            startIndex: start, source: source, sourceRefId: refId);
      case PlayMode.next:
        await _player.playNext(ids, source: source, sourceRefId: refId);
      case PlayMode.append:
        await _player.addToQueue(ids, source: source, sourceRefId: refId);
    }
  }

  /// The tracks [ref] stands for, in the order its own page plays them; null
  /// when there is no such thing.
  Future<List<int>?> _trackIdsOf(Ref ref) async {
    final library = _container.read(libraryRepositoryProvider);
    List<int> ids(List<TrackRow> rows) => [for (final r in rows) r.id];
    switch (ref.kind) {
      case RefKind.track:
        final rows = await library.tracksByIds([ref.id]);
        return rows.isEmpty ? null : [ref.id];
      case RefKind.album:
        if (await library.album(ref.id) == null) return null;
        return ids(await library
            .watchTracks(albumId: ref.id, sort: LibrarySort.trackNumber)
            .first);
      case RefKind.artist:
        if (!await _artistExists(ref.id)) return null;
        return ids(await library
            .watchTracks(artistId: ref.id, sort: LibrarySort.albumThenTrack)
            .first);
      case RefKind.copyright:
        final card = await _container
            .read(copyrightRepositoryProvider)
            .watchCopyright(ref.id)
            .first;
        if (card == null) return null;
        return ids(await library
            .watchTracks(copyrightId: ref.id, sort: LibrarySort.albumThenTrack)
            .first);
      case RefKind.playlist:
        final playlists = _container.read(playlistRepositoryProvider);
        if (await playlists.watchPlaylist(ref.id).first == null) return null;
        final members = await playlists.resolveContents(ref.id);
        return playlists.applyOrder(ref.id, members,
            sortBy: playlists.sortTrackIds);
      case RefKind.tag:
        final tags = _container.read(tagRepositoryProvider);
        if ((await tags.watchTags(ids: [ref.id]).first).isEmpty) return null;
        return tags.watchTrackIdsWithTag(ref.id).first;
      case RefKind.part:
        // In the order its franchise's Chapters view lists them.
        final parts = _container.read(partRepositoryProvider);
        final part = await parts.part(ref.id);
        if (part == null) return null;
        final inside = await parts.subtree(ref.id);
        final chapters = buildChapters(
          parts: [
            for (final p in await parts.watchParts(part.copyrightId).first)
              if (inside.contains(p.id)) p.id == ref.id ? p.asTop() : p,
          ],
          memberships: await parts.watchMemberships(part.copyrightId).first,
          tracks: await library
              .watchTracks(copyrightId: part.copyrightId, sort: LibrarySort.albumThenTrack)
              .first,
        );
        final notPlaced = chapters.headings.lastOrNull?.partId == null
            ? chapters.headings.lastOrNull?.start
            : null;
        return ids(notPlaced == null ? chapters.tracks : chapters.tracks.sublist(0, notPlaced));
      case RefKind.versions:
        final repository = _container.read(versionRepositoryProvider);
        if (await repository.group(ref.id) == null) return null;
        return [for (final m in await repository.membersOf(ref.id)) m.trackId];
    }
  }

  // ---------------------------------------------------------------- shaping

  static OtherName _otherName(AliasRow row) =>
      OtherName(name: row.alias, kind: row.kind.name, locale: row.locale);

  static TrackDto _trackDto(
    TrackRow row, {
    List<OtherName>? otherNames,
    NamedRef? copyright,
    List<TrackVersionDto>? versions,
    List<NamedRef>? subjects,
  }) =>
      TrackDto(
        ref: Ref.track(row.id),
        title: row.title,
        credits: [
          for (final c in row.credits)
            CreditDto(
              artist: Ref.artist(c.artistId),
              name: c.name,
              role: c.role,
              creditedAs: c.creditedAs != null && c.creditedAs != c.name
                  ? c.creditedAs
                  : null,
            ),
        ],
        durationMs: row.durationMs,
        album: row.albumId == null
            ? null
            : NamedRef(Ref.album(row.albumId!), row.albumTitle ?? ''),
        trackNo: row.trackNo,
        discNo: row.discNo,
        releaseYear: row.releaseYear,
        copyright: copyright,
        isFavorite: row.isFavorite,
        rating: row.rating,
        playCount: row.playCount,
        isMissing: row.isMissing || row.isAway,
        otherNames: otherNames,
        hasPicture: row.imagePath != null,
        versions: versions,
        subjects: subjects,
      );

  static AlbumSummaryDto _albumSummary(AlbumCard card) => AlbumSummaryDto(
        ref: Ref.album(card.id),
        title: card.title,
        artistName: card.artistName,
        artist: card.artistId == null ? null : Ref.artist(card.artistId!),
        releaseYear: card.releaseYear,
        trackCount: card.trackCount,
        durationMs: card.totalDurationMs,
        isVariousArtists: card.isVariousArtists,
        isFavorite: card.isFavorite,
        hasPicture: card.imagePath != null,
      );

  static PageDto<D> _page<S, D>(
    List<S> all,
    int offset,
    int limit,
    D Function(S) shape,
  ) {
    final start = offset.clamp(0, all.length);
    final end = (offset + limit).clamp(0, all.length);
    return PageDto(
      items: [for (var i = start; i < end; i++) shape(all[i])],
      offset: offset,
      limit: limit,
      total: all.length,
    );
  }
}
