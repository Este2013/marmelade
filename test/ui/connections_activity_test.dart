import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/features/settings/connections_activity.dart';
import 'package:marmelade/services/control/control_service.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

/// A change service that only records what it is asked and moves the list
/// on; the real pipeline has its own tests against a real database.
class _FakeChanges extends ChangeService {
  _FakeChanges(this.feed)
      : super(container: ProviderContainer(), registry: OperationRegistry(const []), policy: (_) => TierPolicy.apply);

  final StreamController<List<ChangeDto>> feed;
  final calls = <String>[];
  var changes = <ChangeDto>[];
  var driftOnce = false;

  void show(List<ChangeDto> next) {
    changes = next;
    feed.add(next);
  }

  ChangeDto _set(int id, ChangeStatus status) {
    final old = changes.firstWhere((c) => c.id == id);
    final next = ChangeDto(
      id: id,
      client: old.client,
      summary: old.summary,
      status: status,
      tier: old.tier,
      createdAt: old.createdAt,
      ops: old.ops,
    );
    show([for (final c in changes) c.id == id ? next : c]);
    return next;
  }

  @override
  Future<ChangeDto> approve(int id) async {
    calls.add('approve $id');
    return _set(id, ChangeStatus.applied);
  }

  @override
  Future<ChangeDto> reject(int id) async {
    calls.add('reject $id');
    return _set(id, ChangeStatus.rejected);
  }

  @override
  Future<ChangeDto> undo(int id, {bool force = false}) async {
    calls.add(force ? 'undo $id forced' : 'undo $id');
    if (driftOnce && !force) {
      throw const DriftError('The playlist\'s name has changed since the change was made.');
    }
    return _set(id, ChangeStatus.undone);
  }
}

class _Flag extends StoredFlag {
  _Flag() : super('test.flag', initial: true);

  @override
  bool build() => true;

  @override
  Future<void> set(bool value) async => state = value;
}

ChangeDto _change(int id, ChangeStatus status) => ChangeDto(
      id: id,
      client: 'Claude',
      summary: 'Tidy up',
      status: status,
      tier: PolicyTier.collections,
      createdAt: DateTime.utc(2026, 11, 26, 18, 30),
      ops: const [
        OperationDetail(op: 'playlist.rename', description: 'Rename the playlist "Mix" to "Night mix"'),
        OperationDetail(op: 'tag.attach', description: 'Tag 1 thing "Chill"', noop: true),
      ],
    );

/// Settings > Connections > Activity: approving, rejecting and undoing.
void main() {
  late StreamController<List<ChangeDto>> list;
  late _FakeChanges service;

  Future<void> pump(WidgetTester tester, List<ChangeDto> changes) async {
    list = StreamController<List<ChangeDto>>.broadcast();
    service = _FakeChanges(list);
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controlActivityProvider.overrideWith((ref) => list.stream),
          changeServiceProvider.overrideWithValue(service),
          announceAppliedChangesProvider.overrideWith(_Flag.new),
          artworkFileProvider.overrideWith((ref, path) => null),
        ],
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ActivitySection()))),
      ),
    );
    service.show(changes);
    await tester.pump();
  }

  testWidgets('nothing yet says so', (tester) async {
    await pump(tester, const []);
    expect(find.text('Nothing yet'), findsOne);
  });

  testWidgets('a proposal shows who, what and why, and is approved then undone', (tester) async {
    await pump(tester, [_change(1, ChangeStatus.pending)]);
    expect(find.text('Waiting for you'), findsOne);
    expect(find.text('Claude · 26 Nov, ${DateTime.utc(2026, 11, 26, 18, 30).toLocal().hour.toString().padLeft(2, '0')}:30'), findsOne);
    expect(find.text('"Tidy up"'), findsOne);
    expect(find.text('Rename the playlist "Mix" to "Night mix"'), findsOne);
    expect(find.text('Tag 1 thing "Chill" (already so)'), findsOne);
    expect(find.text('Undo'), findsNothing);

    await tester.tap(find.text('Approve'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Done'), findsOne);
    expect(find.text('Approve'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Undone'), findsNWidgets(2), reason: 'the status, and the snack bar saying so');
    expect(service.calls, ['approve 1', 'undo 1']);
  });

  testWidgets('rejecting', (tester) async {
    await pump(tester, [_change(2, ChangeStatus.pending)]);
    await tester.tap(find.text('Reject'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Rejected'), findsOne);
    expect(find.text('Reject'), findsNothing);
    expect(service.calls, ['reject 2']);
  });

  testWidgets('undoing over a later edit asks first, and can be left alone', (tester) async {
    await pump(tester, [_change(3, ChangeStatus.applied)]);
    service.driftOnce = true;

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Changed since'), findsOne);
    await tester.tap(find.text('Leave it'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOne);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo anyway'));
    await tester.pumpAndSettle();
    expect(find.text('Undone'), findsNWidgets(2), reason: 'the status, and the snack bar saying so');
    expect(service.calls, ['undo 3', 'undo 3', 'undo 3 forced']);
  });

  testWidgets('a merge proposal says it can be undone; a picture shows beside its line', (tester) async {
    await pump(tester, [
      ChangeDto(
        id: 4,
        client: 'Claude',
        status: ChangeStatus.pending,
        tier: PolicyTier.mergeSplitDelete,
        createdAt: DateTime.utc(2026, 11, 26),
        ops: const [
          OperationDetail(op: 'artist.merge', description: 'Merge "Sweet Arms" into "sweet ARMS"'),
          OperationDetail(
            op: 'picture.set',
            description: 'Set the picture of the artist "sweet ARMS" from example.com',
            picture: PictureDetail(storedPath: 'ab/abcdef.png', width: 1024, height: 1024),
          ),
        ],
      ),
    ]);
    expect(find.textContaining('Can be undone afterwards'), findsOne);
    final preview = find.ancestor(of: find.byIcon(Icons.image_not_supported_outlined), matching: find.byType(SizedBox));
    expect(preview, findsWidgets, reason: 'no file in a test, so the stand-in shows, at its fixed size');
    expect(tester.getSize(preview.first), const Size(64, 64));
  });

  testWidgets('the switch for announcing applied changes', (tester) async {
    await pump(tester, const []);
    final tile = tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Tell me when an app changes something'));
    expect(tile.value, isTrue);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Tell me when an app changes something'));
    await tester.pump();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
  });
}
