/// The control API's version and how it is allowed to change.
///
/// [apiVersion] is the path prefix (`/v1`) and only changes for a break. Within
/// one version the API only ever *grows*:
///
/// - new fields on a response, new routes, new event types, new enum values
///   and new capabilities may appear at any time;
/// - nothing is removed, renamed or changes meaning;
/// - clients ignore what they do not know -- a field, an event type, an enum
///   string -- rather than failing on it.
///
/// [apiRevision] counts those additions, and [Capabilities] names them, so a
/// client asks "can I do X" by looking for a capability instead of comparing
/// numbers. A real break means a `/v2` served beside `/v1` for at least one
/// release.
library;

/// The major version, and the path prefix: `/v1`.
const int apiVersion = 1;

/// Additions made within [apiVersion]. Bumped with each one.
///
/// - 1: edits (`/changes`, `/operations`), playlists, tags and lyrics reads,
///   queue editing, the `collections` tier, `change.updated` events.
/// - 2: merges and deletes (always proposals), franchises made, pictures set
///   from a web address, and [OperationDetail.picture].
/// - 3: a franchise's parts: `part:` refs, `GET /v1/parts/{id}`, the `part.*`
///   operations, and `parts` on a franchise.
/// - 4: version groups: `versions:` refs, `GET /v1/versions/{id}`,
///   `GET /v1/versions/suggestions`, the `versions.*` operations, and
///   `versions` on a track.
/// - 5: the Path: `height` and `branchOf` on a part, read and set through
///   `part.create` and `part.update`.
/// - 6: a part's picture: `picture.set` takes a `part:` target (kept as it
///   comes, never made square), and `hasPicture` on a part.
/// - 7: who a song is about ("theme of"): `subjects` on a track and the
///   `track.setSubjects` operation.
/// - 8: maps: `shape` on a part and `links` on a franchise and a part; the
///   `part.setShape`, `part.link` and `part.unlink` operations.
const int apiRevision = 8;

/// The path every route sits under.
const String apiPrefix = '/v$apiVersion';

/// What a running app can do. Listed by `GET /v1/info` and in the event
/// socket's `hello`.
abstract final class Capabilities {
  /// Search and read artists, albums, tracks and franchises.
  static const libraryRead = 'library.read';

  /// Transport and queue control (subject to the playback policy).
  static const playerControl = 'player.control';

  /// The `/v1/events` WebSocket.
  static const events = 'events';

  /// `POST /v1/changes`: edits, applied or proposed according to the policy
  /// tiers, and the `/v1/operations` catalogue that describes them.
  static const edits = 'edits';

  /// Remove, move and clear on the play queue.
  static const queueEdit = 'queue.edit';

  // Reserved: named here so no one reuses them for something else. Not
  // advertised until they exist.

  /// Superseded by [edits], which covers proposals. Kept so the name is
  /// never reused for something else.
  static const proposals = 'proposals';

  /// Picture bytes at `/v1/artwork/{ref}`.
  static const artwork = 'artwork';
}

/// Request header a client may send to name itself in Settings > Connections,
/// as `name/version`.
const String clientHeader = 'x-marmelade-client';

/// Machine-readable error codes. The HTTP status says the class of failure;
/// this says which one.
abstract final class ErrorCodes {
  static const badRequest = 'bad_request';
  static const unauthorized = 'unauthorized';
  static const forbiddenOrigin = 'forbidden_origin';
  static const badHost = 'bad_host';
  static const notFound = 'not_found';
  static const policyDenied = 'policy_denied';

  /// The thing is not in a state that allows it: withdrawing a change that
  /// was already decided, say. Revision 1.
  static const conflict = 'conflict';

  /// The app is closing, or the player is not ready yet.
  static const unavailable = 'unavailable';
  static const internal = 'internal';
}
