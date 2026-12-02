import 'package:marmelade_control/marmelade_control.dart';

/// A refusal the API reports as an error body rather than a crash.
///
/// Thrown by a [ControlBackend] (or the handler) and turned into an
/// [ErrorDto] with [status] by the handler. Anything else that escapes is an
/// `internal` 500, logged, with no detail leaked.
class ControlError implements Exception {
  const ControlError(this.status, this.code, this.message,
      {this.details = const {}});

  const ControlError.notFound(String message)
      : this(404, ErrorCodes.notFound, message);

  const ControlError.badRequest(String message,
      {Map<String, Object?> details = const {}})
      : this(400, ErrorCodes.badRequest, message, details: details);

  const ControlError.unavailable(String message)
      : this(503, ErrorCodes.unavailable, message);

  final int status;
  final String code;
  final String message;
  final Map<String, Object?> details;

  @override
  String toString() => 'ControlError($status $code: $message)';
}

/// The transport commands that take no argument.
enum PlayerCommand { toggle, play, pause, next, previous, stop }

/// Everything the API can ask of the app, in the API's own types.
///
/// The HTTP layer knows only this, never a repository or a provider, so the
/// same backend can sit behind another transport later, and a test can drive
/// the handler with a fake. Reads return null for "no such thing"; writes and
/// bad input throw [ControlError].
abstract interface class ControlBackend {
  /// The app's version and build mode, for `/v1/info`.
  String get appVersion;
  String get buildMode;

  Future<SearchResultDto> search(
    String query, {
    Set<RefKind>? kinds,
    required int perKind,
  });

  Future<ArtistDto?> artist(int id);
  Future<PageDto<TrackDto>?> artistTracks(int id,
      {required int offset, required int limit});
  Future<PageDto<AlbumSummaryDto>?> artistAlbums(int id,
      {required int offset, required int limit});
  Future<AlbumDto?> album(int id);
  Future<TrackDto?> track(int id);

  /// A track's lyrics, original first, then translations in their order.
  /// Null for no such track.
  Future<List<LyricsDocumentDto>?> lyrics(int trackId);
  Future<CopyrightDto?> copyright(int id);

  /// One part of a franchise, with its songs.
  Future<PartDto?> part(int id);

  /// One version group, with its songs.
  Future<VersionGroupDto?> versions(int id);

  /// Songs whose titles say they are versions of one another and are not
  /// grouped yet -- those with one in [scope] (an album, an artist, a
  /// franchise...), or anywhere. Throws a not-found [ControlError] for a
  /// [scope] that is not there. The bool says there were more than [limit].
  Future<(List<VersionSuggestionDto>, bool)> versionSuggestions({
    Ref? scope,
    required int limit,
  });

  /// Every playlist, folders included, in the sidebar's order.
  Future<List<PlaylistSummaryDto>> playlists();
  Future<PlaylistDto?> playlist(int id, {required int offset, required int limit});

  /// Every tag.
  Future<List<TagSummaryDto>> tags();
  Future<TagDto?> tag(int id, {required int offset, required int limit});

  Future<PlayerDto> player();
  Future<PageDto<QueueEntryDto>> queue(
      {required int offset, required int limit});

  Future<void> command(PlayerCommand command);
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setRepeat(String mode);
  Future<void> setShuffle(bool on);

  /// Queue editing, by position (0 is the first entry). Revision 1.
  Future<void> queueRemove(int index);
  Future<void> queueMove(int from, int to);
  Future<void> queueClear();

  /// Plays [items] -- tracks, or things that stand for a list of them -- the
  /// way [mode] says. [start] indexes the combined list of tracks.
  Future<void> play(List<Ref> items, {required PlayMode mode, int start = 0});

  /// Fires whenever something a client might show about the player changes.
  /// Carries nothing: listeners read [player] for the new state.
  Stream<void> get playerChanges;

  /// Fires when the queue's order or length changes.
  Stream<void> get queueChanges;

  /// Which kinds of library thing changed, by [RefKind] name.
  Stream<Set<String>> get libraryChanges;

  /// The playhead, read now. Cheap; polled for `player.position`.
  ({int positionMs, int durationMs, bool playing}) get position;

  // ---------------------------------------------------------------- edits

  /// What a client may send in a change.
  List<OperationInfo> get operations;

  /// Applies, proposes or previews a change from [client], as the policy
  /// decides. Throws [ControlError]: 403 `policy_denied`, or 400 with the
  /// problem operations in `details.ops`.
  Future<ChangeDto> submitChange(ChangeRequest request, {required String client});

  Future<PageDto<ChangeDto>> changes({ChangeStatus? status, required int offset, required int limit});
  Future<ChangeDto?> change(int id);

  /// A client takes back its own pending change.
  Future<ChangeDto> withdrawChange(int id, {required String client});

  /// Every change created or moved on.
  Stream<ChangeDto> get changeUpdates;
}
