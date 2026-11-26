/// The `/v1/events` WebSocket.
///
/// Server to client, every message is an [EventEnvelope]. Client to server,
/// the only message is a subscription:
/// `{"type": "subscribe", "topics": ["player", "queue", "library"]}`.
/// Anything else a client sends is ignored, so later versions can add
/// messages without breaking older servers.
library;

/// Event type names.
abstract final class EventTypes {
  /// First message on every connection: version, capabilities, the player
  /// as it is, and the topics in force.
  static const hello = 'hello';

  /// The player's status, track, volume, repeat or shuffle changed. Data is a
  /// whole `PlayerDto`.
  static const playerChanged = 'player.changed';

  /// Once a second while playing, for subscribers of [Topics.position] only.
  static const playerPosition = 'player.position';

  /// The queue's order or length changed. Re-read `/v1/queue` for the rows.
  static const queueChanged = 'queue.changed';

  /// Something in the library changed. Data says which kinds of thing
  /// (`{"kinds": ["artist", "track"]}`); a later revision may add `refs`.
  static const libraryChanged = 'library.changed';

  /// The server is going away: the app closing, the switch turned off, or the
  /// token regenerated. Data: `{"reason": "..."}`.
  static const serverClosing = 'server.closing';

  /// A change was created or moved on: applied, approved, rejected, undone.
  /// Data: `{"id": 42, "status": "applied", "client": "Claude Desktop"}`.
  /// Added in API revision 1.
  static const changeUpdated = 'change.updated';
}

/// What a client can subscribe to.
abstract final class Topics {
  static const player = 'player';
  static const position = 'position';
  static const queue = 'queue';
  static const library = 'library';
  static const changes = 'changes';

  static const all = {player, position, queue, library, changes};

  /// What a connection gets before it says otherwise. Position is opt-in:
  /// a message a second is noise for anything not drawing a playhead.
  static const defaults = {player, queue, library, changes};

  /// The topic an event type belongs to, or null for ones every client gets.
  static String? of(String eventType) => switch (eventType) {
        EventTypes.playerChanged => player,
        EventTypes.playerPosition => position,
        EventTypes.queueChanged => queue,
        EventTypes.libraryChanged => library,
        EventTypes.changeUpdated => changes,
        _ => null,
      };
}

/// One server-to-client message.
final class EventEnvelope {
  const EventEnvelope({
    required this.seq,
    required this.type,
    required this.at,
    required this.data,
    this.v = 1,
  });

  /// The API version the message is written in.
  final int v;

  /// Per connection, starting at 1 and going up by one. A gap means a client
  /// missed something and should re-read what it shows.
  final int seq;
  final String type;
  final DateTime at;
  final Map<String, Object?> data;

  Map<String, Object?> toJson() => {
        'v': v,
        'seq': seq,
        'type': type,
        'at': at.toUtc().toIso8601String(),
        'data': data,
      };

  static EventEnvelope fromJson(Map<String, Object?> json) => EventEnvelope(
        v: json['v'] as int? ?? 1,
        seq: json['seq'] as int? ?? 0,
        type: json['type'] as String? ?? '',
        at: DateTime.tryParse(json['at'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        data: json['data'] is Map
            ? Map<String, Object?>.from(json['data'] as Map)
            : const {},
      );
}
