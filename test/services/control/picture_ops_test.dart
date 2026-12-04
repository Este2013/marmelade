import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/services/art/art_store.dart';
import 'package:marmelade/services/art/remote_pictures.dart';
import 'package:marmelade/services/control/edits/change_service.dart';
import 'package:marmelade/services/control/edits/operation.dart';
import 'package:marmelade/services/control/edits/registry.dart';
import 'package:marmelade_control/marmelade_control.dart';

import '../../support/silent_player.dart';

/// A 1 × 1 PNG.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

/// Hands back [_png] for any address, counting the fetches.
class _FakePictures extends RemotePictures {
  int fetches = 0;
  String? failWith;
  bool? keptShape;

  @override
  Future<RemotePicture> fetch(
    String url, {
    PictureCrop? crop,
    LinkArtworkSubject subject = LinkArtworkSubject.artist,
    bool keepShape = false,
  }) async {
    fetches++;
    keptShape = keepShape;
    if (failWith != null) throw PictureFetchError(failWith!);
    return (
      picture: SquarePicture(
        bytes: _png,
        side: 1,
        sourceWidth: 3,
        sourceHeight: 1,
        shaping: keepShape ? SquareShaping.kept : SquareShaping.padded,
      ),
      from: Uri.parse('https://cdn.example.com/kotonohouse.jpg'),
      page: Uri.parse(url),
    );
  }
}

/// Pictures set from the web: fetched once when the change is sent, shown as
/// stored, set exactly so on approval, and undone exactly.
void main() {
  late MarmeladeDatabase db;
  late ProviderContainer container;
  late Directory art;
  late _FakePictures pictures;
  var policy = TierPolicy.apply;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    art = Directory.systemTemp.createTempSync('marmelade_art_');
    pictures = _FakePictures();
    policy = TierPolicy.apply;
    container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      artStoreProvider.overrideWithValue(ArtStore(art)),
      playbackEngineProvider.overrideWithValue(SilentEngine()),
      remotePicturesProvider.overrideWithValue(pictures),
    ]);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    art.deleteSync(recursive: true);
  });

  ChangeService service() => ChangeService(
        container: container,
        registry: OperationRegistry.standard(),
        policy: (_) => policy,
      );

  Future<int> artist(String name) =>
      db.into(db.artists).insert(ArtistsCompanion.insert(name: name, nameKey: name.toLowerCase()));

  Future<(int?, bool)> state(int id) async {
    final row = await (db.select(db.artists)..where((a) => a.id.equals(id))).getSingle();
    return (row.imageId, row.isVerified);
  }

  test('applied: the stored picture is set, and undo puts back none and the verified mark', () async {
    final changes = service();
    final id = await artist('KOTONOHOUSE');
    final done = await changes.submit(ChangeRequest(ops: [
      {'op': 'picture.set', 'target': 'artist:$id', 'url': 'https://kotonohouse.bandcamp.com'},
    ]), client: 'Claude');
    expect(done.status, ChangeStatus.applied);
    final op = done.ops.single;
    expect(op.description,
        'Set the picture of the artist "KOTONOHOUSE" from kotonohouse.bandcamp.com, kept whole (3 × 1) with black bands to make it square');
    expect(op.picture!.shaping, 'padded');
    expect(File('${art.path}/${op.picture!.storedPath}').existsSync(), isTrue);
    final (imageId, verified) = await state(id);
    expect(imageId, isNotNull);
    expect(verified, isTrue);
    final image = await (db.select(db.images)..where((i) => i.id.equals(imageId!))).getSingle();
    expect(image.storedPath, op.picture!.storedPath, reason: 'what the review shows is what is set');

    await changes.undo(done.id);
    expect(await state(id), (null, false));
    await changes.dispose();
  });

  test('a proposal fetches once; approving sets that picture without fetching again', () async {
    policy = TierPolicy.ask;
    final changes = service();
    final id = await artist('KOTONOHOUSE');
    final pending = await changes.submit(ChangeRequest(ops: [
      {'op': 'picture.set', 'target': 'artist:$id', 'url': 'https://example.com/a.jpg', 'crop': {'x': 0, 'y': 0, 'size': 1}},
    ]), client: 'Claude');
    expect(pending.status, ChangeStatus.pending);
    expect(pending.ops.single.picture, isNotNull, reason: 'the proposal can show the picture');
    expect((await state(id)).$1, isNull);

    await changes.approve(pending.id);
    expect(pictures.fetches, 1);
    expect((await state(id)).$1, isNotNull);
    await changes.dispose();
  });

  test('a picture changed since stops the undo; a fetch that fails says why', () async {
    final changes = service();
    final id = await artist('KOTONOHOUSE');
    final done = await changes.submit(ChangeRequest(ops: [
      {'op': 'picture.set', 'target': 'artist:$id', 'url': 'https://example.com/a.jpg'},
    ]), client: 'Claude');
    await container.read(editRepositoryProvider).clearArtistPicture(id);
    await expectLater(changes.undo(done.id), throwsA(isA<DriftError>()));

    pictures.failWith = 'example.com answered 404.';
    await expectLater(
      changes.submit(ChangeRequest(ops: [
        {'op': 'picture.set', 'target': 'artist:$id', 'url': 'https://example.com/b.jpg'},
      ]), client: 'Claude'),
      throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains('answered 404'))),
    );
    await changes.dispose();
  });

  test("a part's picture is a place: kept as it comes, without a crop, and undone", () async {
    final changes = service();
    final copyright = await db.into(db.copyrights).insert(
          CopyrightsCompanion.insert(name: 'Enter the Gungeon', nameKey: 'enter the gungeon'),
        );
    final part = await db.into(db.copyrightParts).insert(
          CopyrightPartsCompanion.insert(copyrightId: copyright, name: 'Keep of the Lead Lord'),
        );
    Future<int?> picture() async =>
        (await (db.select(db.copyrightParts)..where((p) => p.id.equals(part))).getSingle()).imageId;

    final done = await changes.submit(ChangeRequest(ops: [
      {'op': 'picture.set', 'target': 'part:$part', 'url': 'https://example.com/keep.jpg'},
    ]), client: 'Claude');
    expect(pictures.keptShape, isTrue);
    expect(done.ops.single.description,
        'Set the picture of the part "Keep of the Lead Lord" from example.com, as it is (3 × 1)');
    final imageId = await picture();
    expect(imageId, isNotNull);
    final image = await (db.select(db.images)..where((i) => i.id.equals(imageId!))).getSingle();
    expect(image.role, ImageRole.banner);

    await changes.undo(done.id);
    expect(await picture(), isNull);

    await expectLater(
      changes.submit(ChangeRequest(ops: [
        {'op': 'picture.set', 'target': 'part:$part', 'url': 'https://example.com/keep.jpg', 'crop': {'x': 0, 'y': 0, 'size': 1}},
      ]), client: 'Claude'),
      throwsA(isA<ChangeProblems>().having((e) => '$e', 'message', contains('leave out crop'))),
    );
    await changes.dispose();
  });

  test('a client cannot send the stored picture itself', () async {
    final changes = service();
    final id = await artist('A');
    pictures.failWith = 'not fetched';
    await expectLater(
      changes.submit(ChangeRequest(ops: [
        {'op': 'picture.set', 'target': 'artist:$id', 'url': 'https://x.y/z', '_picture': {'storedPath': '../../etc'}},
      ]), client: 'Claude'),
      throwsA(isA<ChangeProblems>()),
      reason: 'underscore arguments are dropped, so it is fetched like any other',
    );
    await changes.dispose();
  });
}
