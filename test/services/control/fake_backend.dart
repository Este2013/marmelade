import 'dart:async';

import 'package:marmelade/services/control/control_backend.dart';
import 'package:marmelade_control/marmelade_control.dart';

/// A backend with no app behind it: the tests push changes in by hand and
/// count what was asked of it.
class FakeBackend implements ControlBackend {
  final playerController = StreamController<void>.broadcast(sync: true);
  final queueController = StreamController<void>.broadcast(sync: true);
  final libraryController = StreamController<Set<String>>.broadcast(sync: true);

  var playing = false;
  var positionMs = 0;
  var playerReads = 0;
  var calls = 0;
  String status = 'idle';
  int queueLength = 0;

  /// When set, a read waits on it -- a request still inside when the server
  /// is told to stop.
  Completer<void>? hold;

  @override
  String get appVersion => '0.0.0-fake';

  @override
  String get buildMode => 'debug';

  @override
  Future<PlayerDto> player() async {
    playerReads++;
    calls++;
    final gate = hold;
    if (gate != null) await gate.future;
    return PlayerDto(
      status: status,
      positionMs: positionMs,
      durationMs: 1000,
      volume: 0.5,
      speed: 1,
      repeat: 'off',
      shuffled: false,
      queueIndex: queueLength == 0 ? -1 : 0,
      queueLength: queueLength,
    );
  }

  @override
  ({int positionMs, int durationMs, bool playing}) get position =>
      (positionMs: positionMs, durationMs: 1000, playing: playing);

  @override
  Stream<void> get playerChanges => playerController.stream;

  @override
  Stream<void> get queueChanges => queueController.stream;

  @override
  Stream<Set<String>> get libraryChanges => libraryController.stream;

  Never _unused() => throw UnimplementedError();

  @override
  Future<SearchResultDto> search(String query,
          {Set<RefKind>? kinds, required int perKind}) async =>
      _unused();
  @override
  Future<ArtistDto?> artist(int id) async {
    calls++;
    return null;
  }

  @override
  Future<PageDto<TrackDto>?> artistTracks(int id,
          {required int offset, required int limit}) async =>
      _unused();
  @override
  Future<PageDto<AlbumSummaryDto>?> artistAlbums(int id,
          {required int offset, required int limit}) async =>
      _unused();
  @override
  Future<AlbumDto?> album(int id) async => _unused();
  @override
  Future<TrackDto?> track(int id) async => _unused();
  @override
  Future<List<LyricsDocumentDto>?> lyrics(int trackId) async => _unused();
  @override
  Future<CopyrightDto?> copyright(int id) async => _unused();

  @override
  Future<PartDto?> part(int id) async => _unused();

  @override
  Future<VersionGroupDto?> versions(int id) async => _unused();

  @override
  Future<(List<VersionSuggestionDto>, bool)> versionSuggestions({
    Ref? scope,
    required int limit,
  }) async =>
      _unused();
  @override
  Future<List<PlaylistSummaryDto>> playlists() async => _unused();
  @override
  Future<PlaylistDto?> playlist(int id, {required int offset, required int limit}) async => _unused();
  @override
  Future<List<TagSummaryDto>> tags() async => _unused();
  @override
  Future<TagDto?> tag(int id, {required int offset, required int limit}) async => _unused();
  @override
  Future<PageDto<QueueEntryDto>> queue(
          {required int offset, required int limit}) async =>
      _unused();
  @override
  Future<void> command(PlayerCommand command) async => calls++;
  @override
  Future<void> seek(Duration position) async => _unused();
  @override
  Future<void> setVolume(double volume) async => _unused();
  @override
  Future<void> setRepeat(String mode) async => _unused();
  @override
  Future<void> setShuffle(bool on) async => _unused();
  @override
  Future<void> queueRemove(int index) async => _unused();
  @override
  Future<void> queueMove(int from, int to) async => _unused();
  @override
  Future<void> queueClear() async => _unused();
  final changeController = StreamController<ChangeDto>.broadcast(sync: true);

  @override
  Stream<ChangeDto> get changeUpdates => changeController.stream;
  @override
  List<OperationInfo> get operations => const [];
  @override
  Future<ChangeDto> submitChange(ChangeRequest request, {required String client}) async => _unused();
  @override
  Future<PageDto<ChangeDto>> changes({ChangeStatus? status, required int offset, required int limit}) async => _unused();
  @override
  Future<ChangeDto?> change(int id) async => _unused();
  @override
  Future<ChangeDto> withdrawChange(int id, {required String client}) async => _unused();

  @override
  Future<void> play(List<Ref> items,
          {required PlayMode mode, int start = 0}) async =>
      _unused();
}
