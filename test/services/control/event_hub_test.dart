import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/control/event_hub.dart';
import 'package:marmelade_control/marmelade_control.dart';

import 'fake_backend.dart';

/// The event stream's rules, on a fake clock and with no socket.
void main() {
  late FakeBackend backend;

  setUp(() => backend = FakeBackend());

  ({List<EventEnvelope> got, EventConnection connection, bool Function() closed})
      open(EventHub hub) {
    final got = <EventEnvelope>[];
    var closed = false;
    final connection = hub.connect(
      send: (text) => got.add(
          EventEnvelope.fromJson(jsonDecode(text) as Map<String, Object?>)),
      close: () => closed = true,
    );
    return (got: got, connection: connection, closed: () => closed);
  }

  test('hello first, then events in order, seq counting up from 1', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final client = open(hub);
      // A change arriving before the hello has been written is held, not lost
      // and not sent ahead of it.
      backend.playerController.add(null);
      async.flushMicrotasks();

      expect(client.got.map((e) => e.type),
          [EventTypes.hello, EventTypes.playerChanged]);
      expect(client.got.map((e) => e.seq), [1, 2]);
      final hello = client.got.first.data;
      expect(hello['api'], {'version': apiVersion, 'revision': apiRevision});
      expect(hello['topics'], ['changes', 'library', 'player', 'queue']);
      expect((hello['player']! as Map)['status'], 'idle');
      hub.close('test');
    });
  });

  test('a burst of player changes is one message', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final client = open(hub);
      async.flushMicrotasks();
      final readsBefore = backend.playerReads;

      for (var i = 0; i < 5; i++) {
        backend.playerController.add(null);
      }
      async.flushMicrotasks();

      expect(client.got.where((e) => e.type == EventTypes.playerChanged),
          hasLength(1));
      expect(backend.playerReads - readsBefore, 1);
      hub.close('test');
    });
  });

  test('library changes wait for quiet, and arrive once with every kind', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final client = open(hub);
      async.flushMicrotasks();

      backend.libraryController.add({'track'});
      async.elapse(const Duration(milliseconds: 300));
      backend.libraryController.add({'artist', 'track'});
      async.elapse(const Duration(milliseconds: 300));
      expect(client.got.where((e) => e.type == EventTypes.libraryChanged),
          isEmpty, reason: 'still inside the quiet period');

      async.elapse(const Duration(milliseconds: 300));
      final library =
          client.got.where((e) => e.type == EventTypes.libraryChanged).toList();
      expect(library, hasLength(1));
      expect(library.single.data['kinds'], ['artist', 'track']);
      hub.close('test');
    });
  });

  test('topics filter what is sent; position only when asked for', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final quiet = open(hub);
      final ticking = open(hub);
      async.flushMicrotasks();

      quiet.connection
          .receive(jsonEncode({'type': 'subscribe', 'topics': ['library']}));
      ticking.connection.receive(jsonEncode({
        'type': 'subscribe',
        'topics': ['player', 'position', 'not-a-topic'],
      }));
      expect(ticking.connection.topics, {'player', 'position'});

      backend.playing = true;
      backend.status = 'playing';
      backend.playerController.add(null);
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 2500));

      expect(quiet.got.map((e) => e.type), [EventTypes.hello]);
      final types = ticking.got.map((e) => e.type).toList();
      expect(types.first, EventTypes.hello);
      expect(types.where((t) => t == EventTypes.playerChanged), hasLength(1));
      expect(types.where((t) => t == EventTypes.playerPosition), hasLength(2));

      // Paused: the ticking stops on its own.
      backend.playing = false;
      async.elapse(const Duration(seconds: 3));
      expect(
          ticking.got.where((e) => e.type == EventTypes.playerPosition).length,
          lessThanOrEqualTo(3));
      hub.close('test');
    });
  });

  test('anything else a client sends is ignored', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final client = open(hub);
      async.flushMicrotasks();
      for (final message in [
        'not json',
        jsonEncode([1, 2]),
        jsonEncode({'type': 'delete-everything'}),
        jsonEncode({'type': 'subscribe', 'topics': 'player'}),
      ]) {
        client.connection.receive(message);
      }
      expect(client.connection.topics, Topics.defaults);
      hub.close('test');
    });
  });

  test('closing says why, ends every connection, and sends nothing after',
      () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final client = open(hub);
      async.flushMicrotasks();

      hub.close('marmelade is closing');
      async.flushMicrotasks();
      expect(client.got.last.type, EventTypes.serverClosing);
      expect(client.got.last.data, {'reason': 'marmelade is closing'});
      expect(client.closed(), isTrue);

      final count = client.got.length;
      backend.playerController.add(null);
      backend.libraryController.add({'track'});
      async.elapse(const Duration(seconds: 2));
      expect(client.got, hasLength(count));

      final late = open(hub);
      expect(late.got.single.type, EventTypes.serverClosing);
      expect(late.closed(), isTrue);
    });
  });

  test('a change moving on is announced, small, to whoever follows changes', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final following = open(hub);
      final notFollowing = open(hub);
      async.flushMicrotasks();
      notFollowing.connection.receive(jsonEncode({'type': 'subscribe', 'topics': ['player']}));

      backend.changeController.add(ChangeDto(
        id: 7,
        client: 'Claude',
        summary: 'Rename a playlist',
        status: ChangeStatus.pending,
        tier: PolicyTier.collections,
        createdAt: DateTime.utc(2026, 11, 26),
        ops: const [],
      ));
      final event = following.got.last;
      expect(event.type, EventTypes.changeUpdated);
      expect(event.data, {'id': 7, 'status': 'pending', 'client': 'Claude', 'summary': 'Rename a playlist'});
      expect(notFollowing.got.map((e) => e.type), [EventTypes.hello]);
      hub.close('test');
    });
  });

  test('a new token disconnects everyone but keeps the hub', () {
    fakeAsync((async) {
      final hub = EventHub(backend);
      final old = open(hub);
      async.flushMicrotasks();
      hub.disconnectAll('token changed');
      expect(old.closed(), isTrue);
      expect(hub.connections, isEmpty);

      final fresh = open(hub);
      async.flushMicrotasks();
      expect(fresh.got.single.type, EventTypes.hello);
      hub.close('test');
    });
  });
}
