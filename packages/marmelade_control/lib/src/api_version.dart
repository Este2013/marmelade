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
const int apiRevision = 0;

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

  // Reserved: named here so no one reuses them for something else. Not
  // advertised until they exist.

  /// Edits proposed by a client and reviewed in the app.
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

  /// The app is closing, or the player is not ready yet.
  static const unavailable = 'unavailable';
  static const internal = 'internal';
}
