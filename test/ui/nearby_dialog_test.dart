import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/core/os/platform_support.dart';
import 'package:marmelade/data/transfer/transfer_bundle.dart';
import 'package:marmelade/features/nearby/nearby_banner.dart';
import 'package:marmelade/features/nearby/nearby_dialog.dart';
import 'package:marmelade/features/nearby/nearby_without_wifi.dart';
import 'package:marmelade/features/nearby/nearby_work.dart';
import 'package:marmelade/features/nearby/song_preview.dart';
import 'package:marmelade/l10n/tr.dart';
import 'package:marmelade/services/audio/playback_engine.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_discovery.dart';
import 'package:marmelade/services/nearby/nearby_links.dart';
import 'package:marmelade/services/nearby/nearby_protocol.dart';
import 'package:marmelade/services/nearby/nearby_service.dart';
import 'package:path/path.dart' as p;

import '../support/fake_links.dart';
import '../support/nearby_machine.dart';
import '../support/phone_screen.dart';
import '../support/silent_player.dart';
import '../support/slow_road.dart';

/// The page as a person goes through it, with another device that really answers
/// over the network of this computer.
void main() {
  final shots = Platform.environment['MARMELADE_UI_SHOTS'];
  late Directory root;
  late NearbyMachine here;
  late NearbyMachine pc;
  var engine = _HeardEngine();
  var links = FakeLinks(canMakeWifi: false, hasBluetooth: false);

  setUpAll(loadPhoneFonts);
  setUp(() => engine = _HeardEngine());
  tearDown(() {
    appLanguage = AppLanguage.english;
    debugTouch = null;
    links = FakeLinks(canMakeWifi: false, hasBluetooth: false);
  });

  Future<void> shoot(WidgetTester tester, String name) async {
    if (shots == null) return;
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() async {
      final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot'))).toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      File(p.join(shots, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  /// Lets the network and the database get on with it until [finder] is there.
  Future<void> until(WidgetTester tester, Finder finder) async {
    // Windows takes two seconds to say that nobody listens on a port.
    for (var i = 0; i < 1000 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finder, findsWidgets);
  }

  Future<void> show(WidgetTester tester, {bool withBanner = false}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(here.db),
        artStoreProvider.overrideWithValue(here.art),
        nearbyLinksProvider.overrideWithValue(links),
        playerProvider.overrideWith(() => IdlePlayer(here.db)),
        previewEngineProvider.overrideWithValue(engine),
        machineIdentityProvider.overrideWith((_) async => const TransferOrigin(machineId: 'here', machineName: 'Pixel 7')),
        nearbyStagingProvider.overrideWith((_) async => Directory(p.join(root.path, 'staging'))),
      ],
      child: RepaintBoundary(
        key: const Key('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto', colorSchemeSeed: Colors.deepOrange),
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Builder(
                  builder: (context) => TextButton(onPressed: () => showNearbyDialog(context), child: const Text('open')),
                ),
                if (withBanner) const NearbyBanner(),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    // Parts of it wait for the clock of the test, parts for the real one.
    final closed = [pc.close(), here.close()].map((step) => step.then((_) => true));
    var isClosed = false;
    unawaited(Future.wait(closed).then((_) => isClosed = true));
    for (var i = 0; i < 100 && !isClosed; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(isClosed, isTrue);
    root.deleteSync(recursive: true);
    await tester.pump(const Duration(seconds: 10));
  }

  for (final (size, language) in const [
    (Size(980, 900), AppLanguage.english),
    (phoneSize, AppLanguage.english),
    (smallPhoneSize, AppLanguage.french),
  ]) {
    testWidgets('pairs, compares and copies both ways at $size in ${language.name}', (tester) async {
      HttpOverrides.global = null;
      usePhoneScreen(tester, size);
      appLanguage = language;
      final onPhone = size != const Size(980, 900);
      debugTouch = onPhone;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Esteban-PC');
        await pc.server.start(port: 0);
        for (final (i, (title, artist, album)) in const [
          ('Ghost', 'Camellia', 'GHOST'),
          ('Exit This Earth\'s Atomosphere', 'Camellia', 'GHOST'),
          ('One More Time', 'Daft Punk', 'Discovery'),
          ('Both of us', 'Somebody', 'Shared'),
        ].indexed) {
          await pc.describe(await pc.addSong('$album/$i.wav', seed: i), title: title, artist: artist, album: album);
        }
        await here.addSong('Shared/3.wav', seed: 3);
        await here.describe(await here.addSong('mine.wav', seed: 9), title: 'Mine', artist: 'Me', album: 'Demo');
      });

      await show(tester);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('Received songs go to')));
      final tag = '${language.name}-${size.width.round()}';
      await shoot(tester, 'nearby-$tag-1-list');

      await tester.ensureVisible(find.text(tr('Enter an address')));
      await tester.pump();
      await tester.tap(find.text(tr('Enter an address')));
      await until(tester, find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), '127.0.0.1:${pc.server.port}');
      await tester.tap(find.text(tr('Connect')));
      await until(tester, find.text(tr('Yes, pair')));
      await tester.pump(const Duration(milliseconds: 400));
      final code = (await tester.runAsync(() => pc.requests.single.code))!;
      expect(find.text('${code.substring(0, 3)} ${code.substring(3)}'), findsOne);
      await shoot(tester, 'nearby-$tag-2-code');

      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      expect(find.text(tr('Now confirm on {0} too.', ['Esteban-PC'])), findsOne);
      pc.requests.single.accept(isMine: true);
      await until(tester, find.text(tr('Only there ({0})', [3])));
      expect(find.text(tr('Only here ({0})', [1])), findsOne);
      expect(find.text(tr('On both ({0})', [1])), findsOne);
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('GHOST'));
      await tester.pump();
      expect(find.text('Ghost'), findsOne);
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.pump();
      await shoot(tester, 'nearby-$tag-3-compare');
      await tester.tap(find.text(tr('Copy here')));
      await until(tester, find.text(tr('Only there ({0})', [1])));
      expect(find.text(tr('{0} added.', [countOf(2, 'song')])), findsOne);
      final titles = await tester.runAsync(() async => {for (final t in await here.db.select(here.db.tracks).get()) t.title});
      expect(titles, containsAll(['Ghost', 'Exit This Earth\'s Atomosphere']));
      expect(titles, isNot(contains('One More Time')));

      await tester.tap(find.text(tr('Only here ({0})', [1])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byType(Checkbox).hitTestable().first);
      await tester.pump();
      await tester.tap(find.text(tr('Send')));
      await until(tester, find.text(tr('Only here ({0})', [0])));
      expect(await tester.runAsync(() => pc.db.select(pc.db.tracks).get()), hasLength(5));

      await tester.tap(find.text(tr('On both ({0})', [4])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await shoot(tester, 'nearby-$tag-4-both');
      await tester.tap(find.text(tr('Update the details on both')));
      await until(tester, find.text(tr('Details updated on {0}.', [countOf(1, 'song')])));
      expect(tester.takeException(), isNull);

      if (onPhone) {
        await tester.tap(find.byIcon(Icons.segment).hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text(tr('Artists')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.widgetWithText(ListTile, 'Camellia'));
        await tester.pump();
        await tester.tap(find.descendant(of: find.widgetWithText(ListTile, 'Camellia'), matching: find.byType(Checkbox)));
        await tester.pump();
        await shoot(tester, 'nearby-$tag-5-room');
        await tester.tap(find.text(tr('Take off')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await shoot(tester, 'nearby-$tag-6-ask');
        await tester.tap(find.text(tr('Take off')).last);
        await until(tester, find.text(tr('Only there ({0})', [3])));
        final left = await tester.runAsync(() => here.db.select(here.db.mediaFiles).get());
        expect(left!.where((f) => f.status == FileStatus.away), hasLength(2));
        expect(
          [for (final f in left) File(p.joinAll([here.folder.path, ...f.relativePath.split('/')])).existsSync()],
          [for (final f in left) f.status == FileStatus.present],
        );
        await shoot(tester, 'nearby-$tag-7-after');
        expect(tester.takeException(), isNull);
      } else {
        expect(find.text(tr('Take off')), findsNothing);
      }

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      expect(find.text('Esteban-PC'), findsOne, reason: 'the paired device stays in the list');

      await leave(tester);
    });
  }

  for (final (size, language) in const [
    (Size(980, 900), AppLanguage.english),
    (smallPhoneSize, AppLanguage.french),
  ]) {
    testWidgets("takes what is picked from somebody else's library at $size in ${language.name}", (tester) async {
      HttpOverrides.global = null;
      usePhoneScreen(tester, size);
      appLanguage = language;
      debugTouch = size == smallPhoneSize;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Leo');
        await pc.server.start(port: 0);
        final mine = await here.describe(await here.addSong('a.wav', seed: 1), title: 'A', artist: 'Camellia', album: 'GHOST');
        final theirs = await pc.describe(await pc.addSong('b.wav', seed: 2), title: 'B', artist: 'Camellia', album: 'GHOST');
        await here.db.update(here.db.albums).write(const AlbumsCompanion(releaseYear: Value(2019), isFavorite: Value(true)));
        await pc.db.update(pc.db.albums).write(const AlbumsCompanion(releaseYear: Value(2020)));
        await (pc.db.update(pc.db.artists)..where((a) => a.id.equals(theirs.artist))).write(
          const ArtistsCompanion(kind: Value(ArtistKind.person), description: Value('A producer of very fast music from Japan.')),
        );
        await pc.db.into(pc.db.artistLinks).insert(ArtistLinksCompanion.insert(artistId: theirs.artist, url: 'https://example.com'));
        for (final (machine, artist, png) in [
          (pc, theirs.artist, 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='),
          (here, mine.artist, 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII='),
        ]) {
          final stored = (await machine.art.putBytes(base64Decode(png)))!;
          final image = await machine.db.into(machine.db.images).insert(ImagesCompanion.insert(
                sha256: stored.sha256,
                kind: ImageKind.userProvided,
                mimeType: 'image/png',
                byteSize: stored.byteSize,
                storedPath: stored.storedPath,
              ));
          await (machine.db.update(machine.db.artists)..where((a) => a.id.equals(artist)))
              .write(ArtistsCompanion(imageId: Value(image)));
        }
      });
      await show(tester);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('Received songs go to')));
      await tester.ensureVisible(find.text(tr('Enter an address')));
      await tester.pump();
      await tester.tap(find.text(tr('Enter an address')));
      await until(tester, find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), '127.0.0.1:${pc.server.port}');
      await tester.tap(find.text(tr('Connect')));
      await until(tester, find.text(tr('Yes, pair')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr("Someone else's")));
      await tester.tap(find.text(tr("Someone else's")));
      await tester.pump();
      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      pc.requests.single.accept(isMine: false);
      await until(tester, find.text(tr('In common ({0})', [2])));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(tr('In common ({0})', [2])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(countOf(1, 'artist')), findsOne, reason: 'the year of the album would replace one');
      await tester.tap(find.widgetWithText(ListTile, 'Camellia').first);
      await until(tester, find.text(tr('Theirs')));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await shoot(tester, 'nearby-${language.name}-${size.width.round()}-8-common');
      final link = find.byKey(const ValueKey('artist 1 links'), skipOffstage: false);
      await tester.scrollUntilVisible(link, 100, scrollable: find.byType(Scrollable).hitTestable().last);
      await tester.ensureVisible(link);
      await tester.pump();
      await tester.tap(link);
      await tester.pump();
      final artistRow = find.byKey(const ValueKey('artist 1'));
      await tester.scrollUntilVisible(artistRow, -100, scrollable: find.byType(Scrollable).hitTestable().last);
      await tester.tap(find.text(tr('Take')));
      final left = '${tr('New: {0}', [countOf(1, 'link')])} · ${tr('Different: {0}', [tr('Picture')])}';
      await until(tester, find.text(left, skipOffstage: false));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<CheckboxListTile>(link).value, isFalse, reason: 'it was turned down, and its artist is still open');
      final (artist, album) = (await tester.runAsync(
        () async => (await here.db.select(here.db.artists).getSingle(), await here.db.select(here.db.albums).getSingle()),
      ))!;
      expect((artist.kind, artist.description), (ArtistKind.person, 'A producer of very fast music from Japan.'));
      expect((album.releaseYear, album.isFavorite), (2019, true));
      await shoot(tester, 'nearby-${language.name}-${size.width.round()}-9-taken');
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  for (final language in const [AppLanguage.english, AppLanguage.french]) {
    testWidgets('shows both libraries next to each other in ${language.name}', (tester) async {
      HttpOverrides.global = null;
      final size = language == AppLanguage.english ? const Size(1320, 860) : const Size(1000, 700);
      usePhoneScreen(tester, size);
      appLanguage = language;
      debugTouch = false;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Pixel 7');
        await pc.server.start(port: 0);
        for (final (machine, i, title, artist, album) in [
          (pc, 1, 'Ghost', 'Camellia', 'GHOST'),
          (pc, 2, 'Exit This Earth\'s Atomosphere', 'Camellia', 'GHOST'),
          (pc, 3, 'One More Time', 'Daft Punk', 'Discovery'),
          (here, 1, 'Ghost', 'Camellia', 'GHOST'),
          (pc, 6, 'Theme', 'Composer', 'Score'),
          (here, 6, 'Theme', 'The Composer', 'Score'),
          (here, 4, 'Dyscontrolled Galaxy', 'Camellia', 'GHOST'),
          (here, 5, 'A very long title that does not fit on half of a window that is not wide', 'Me', 'Demo'),
        ]) {
          await machine.describe(await machine.addSong('$i.wav', seed: i), title: title, artist: artist, album: album);
        }
        await (here.db.update(here.db.tracks)..where((t) => t.title.equals('Ghost')))
            .write(const TracksCompanion(title: Value('GHOST (Extended)'), releaseYear: Value(2019), notes: Value('Loud')));
        await (pc.db.update(pc.db.tracks)..where((t) => t.title.equals('Ghost')))
            .write(const TracksCompanion(releaseYear: Value(2020)));
      });
      await show(tester);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('In a subfolder for each device')));
      final address = find.text(tr('Enter an address'));
      await tester.ensureVisible(address);
      await tester.tap(address);
      await until(tester, find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), '127.0.0.1:${pc.server.port}');
      await tester.tap(find.text(tr('Connect')));
      await until(tester, find.text(tr('Yes, pair')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      pc.requests.single.accept(isMine: true);
      await until(tester, find.text(tr('Differences ({0})', [2])));
      await tester.pump(const Duration(milliseconds: 400));
      final tag = 'nearby-${language.name}-wide';

      Finder within(Finder row, String tooltip) => find.descendant(of: row, matching: find.byTooltip(tooltip));
      final send = tr('Send to {0}', ['Pixel 7']);
      final ghost = find.byKey(const ValueKey('block camellia|ghost'));
      expect(find.descendant(of: ghost, matching: find.text('GHOST')), findsNWidgets(2), reason: 'one album, on both sides');
      final score = find.byKey(const ValueKey('block the composer|score'));
      for (final name in ['The Composer', 'Composer']) {
        expect(find.descendant(of: score, matching: find.text('$name · ${countOf(1, 'song')}')), findsOne);
      }
      await tester.tap(find.descendant(of: ghost, matching: find.text('GHOST')).first);
      await tester.pump();
      // Everything of the album both ways, but for one song that is taken back.
      await tester.tap(within(ghost, send));
      await tester.tap(within(ghost, tr('Copy here')));
      await tester.pump();
      await shoot(tester, '$tag-1-songs');
      await tester.tap(within(find.byKey(const ValueKey('block daft punk|discovery')), tr('Copy here')));
      await tester.pump();
      await tester.tap(within(find.byKey(const ValueKey('block daft punk|discovery')), tr('Copy here')));
      await tester.pump();

      await tester.tap(within(find.byKey(const ValueKey('song 1 1')), tr('The details differ. Tap to compare.')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('song 1 title theirs')));
      await tester.tap(find.byKey(const ValueKey('song 1 year ours')));
      await tester.pump();
      await shoot(tester, '$tag-2-differences');
      expect(find.text(countOf(3, 'difference')), findsOne, reason: 'the notes are only here, and picked already');
      expect(find.text(tr('Nothing yet')), findsOne);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(tr('Sync')));
      await until(tester, find.text(tr('Differences ({0})', [1])));
      await tester.pump(const Duration(milliseconds: 400));
      final (ours, theirs, files) = (await tester.runAsync(() async => (
            await here.db.select(here.db.tracks).get(),
            await pc.db.select(pc.db.tracks).get(),
            await here.db.select(here.db.mediaFiles).get(),
          )))!;
      expect({for (final t in ours) t.title},
          {'Ghost', 'Exit This Earth\'s Atomosphere', 'Dyscontrolled Galaxy', 'A very long title that does not fit on half of a window that is not wide', 'Theme'});
      expect({for (final t in theirs) t.title}, {'Ghost', 'Exit This Earth\'s Atomosphere', 'One More Time', 'Dyscontrolled Galaxy', 'Theme'});
      expect([for (final t in [...ours, ...theirs]) if (t.title == 'Ghost') t.releaseYear], [2019, 2019]);
      expect([for (final t in theirs) if (t.title == 'Ghost') t.notes], ['Loud']);
      expect(files.map((f) => f.relativePath), contains('transfer_from_Pixel 7/2.wav'));
      await tester.tap(find.text(tr('Songs')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await shoot(tester, '$tag-3-after');
      await tester.tap(find.text(tr('Only here ({0})', [1])));
      await tester.pump();
      expect(ghost, findsNothing);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  for (final (size, language) in const [
    (Size(1320, 900), AppLanguage.english),
    (Size(1000, 700), AppLanguage.french),
    (smallPhoneSize, AppLanguage.french),
  ]) {
    testWidgets('says that the other one is gone, and goes on when it is back at $size', (tester) async {
      HttpOverrides.global = null;
      usePhoneScreen(tester, size);
      appLanguage = language;
      debugTouch = size == smallPhoneSize;
      late int port;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Pixel 7');
        await pc.server.start(port: 0);
        port = pc.server.port;
        await pc.describe(await pc.addSong('1.wav', seed: 1), title: 'First', artist: 'Band', album: 'One');
      });
      await show(tester);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('Enter an address')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Enter an address')));
      await tester.pump();
      await tester.tap(find.text(tr('Enter an address')));
      await until(tester, find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), '127.0.0.1:$port');
      await tester.tap(find.text(tr('Connect')));
      await until(tester, find.text(tr('Yes, pair')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      pc.requests.single.accept(isMine: true);
      await until(tester, find.text(tr('Only there ({0})', [1])));
      await tester.pump(const Duration(milliseconds: 400));
      final isWide = find.text(tr('Sync')).evaluate().isNotEmpty;
      expect(isWide, size != smallPhoneSize);
      await tester.tap(isWide ? find.byTooltip(tr('Copy here')) : find.byType(Checkbox).first);
      await tester.pump();
      bool canGo() => tester
          .widget<ButtonStyleButton>(find.ancestor(
            of: find.text(isWide ? tr('Sync') : tr('Copy here')),
            matching: find.bySubtype<ButtonStyleButton>(),
          ))
          .enabled;
      expect(canGo(), isTrue);

      final chip = find.text(tr('Reconnecting…'));
      // While it stays, nothing is said.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(chip, findsNothing);

      await tester.runAsync(pc.server.stop);
      await until(tester, chip);
      await shoot(tester, 'nearby-${language.name}-${size.width.round()}-lost');
      expect(canGo(), isFalse);
      expect(find.text('One'), findsOne, reason: 'the page stays');

      // Back, with one more song.
      await tester.runAsync(() async {
        await pc.describe(await pc.addSong('2.wav', seed: 2), title: 'Second', artist: 'Band', album: 'Two');
        await pc.server.start(port: port);
      });
      await until(tester, find.text(tr('Only there ({0})', [2])));
      expect(chip, findsNothing);
      expect(canGo(), isTrue, reason: 'what was picked still is');

      // Gone again, and back at another address, where it is heard.
      await tester.runAsync(pc.server.stop);
      await until(tester, chip);
      await tester.runAsync(() => pc.server.start(port: 0));
      expect(pc.server.port, isNot(port));
      final service = ProviderScope.containerOf(tester.element(chip)).read(nearbyProvider.notifier);
      service.state = service.state.copyWith(found: [FoundDevice(pc.intro, '127.0.0.1', pc.server.port, DateTime.now())]);
      for (var i = 0; i < 1000 && chip.evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(chip, findsNothing);
      expect(canGo(), isTrue);
      await tester.tap(find.text(isWide ? tr('Sync') : tr('Copy here')));
      await until(tester, find.text(tr('Only there ({0})', [1])));
      expect((await tester.runAsync(() => here.db.select(here.db.tracks).get()))!.single.title, 'First');

      // Gone for so long that a transfer gives up. It starts again by itself,
      // also when the page is closed by then.
      final work = ProviderScope.containerOf(tester.element(find.byType(TextButton, skipOffstage: false).first)).read(nearbyWorkProvider)!;
      final again = pc.server.port;
      var tries = 0;
      unawaited(work.run(() async {
        if (++tries == 2) return 'all there';
        await pc.server.stop();
        throw const NearbyException(NearbyProblem.unreachable);
      }, goesOn: true));
      await until(tester, find.text(tr('It goes on as soon as {0} is back.', ['Pixel 7'])));
      expect(work.session.isBusy, isTrue, reason: 'the phone stays awake for it');
      expect(tries, 1);
      await tester.runAsync(() => pc.server.start(port: again));
      await until(tester, find.text('all there'));
      expect((tries, work.session.isBusy, work.isLost), (2, false, false));
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  for (final (language, edits) in [(AppLanguage.english, true), (AppLanguage.french, true), (AppLanguage.english, false)]) {
    testWidgets('picks several, listens, edits and deletes in ${language.name}, ${edits ? 'new' : 'older'} version there', (tester) async {
      HttpOverrides.global = null;
      usePhoneScreen(tester, language == AppLanguage.english ? const Size(1320, 900) : const Size(1000, 900));
      appLanguage = language;
      debugTouch = false;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Pixel 7')..edits = edits;
        await pc.server.start(port: 0);
        for (final (machine, i, title, artist) in [
          for (var i = 1; i <= 4; i++) (pc, i, 'Loose $i', 'Artist ${5 - i}'),
          (pc, 9, 'Shared', 'Both'),
          (here, 9, 'Shared', 'Both'),
          (here, 20, 'Mine', 'Me'),
        ]) {
          await machine.describe(await machine.addSong('$i.wav', seed: i), title: title, artist: artist, album: 'x');
        }
        for (final machine in [here, pc]) {
          await machine.db.update(machine.db.tracks).write(const TracksCompanion(albumId: Value(null)));
        }
        for (var i = 11; i <= 13; i++) {
          await pc.describe(await pc.addSong('$i.wav', seed: i), title: 'On album $i', artist: 'Band', album: 'Album $i');
        }
      });
      await show(tester);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('In a subfolder for each device')));
      await tester.ensureVisible(find.text(tr('Enter an address')));
      await tester.tap(find.text(tr('Enter an address')));
      await until(tester, find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), '127.0.0.1:${pc.server.port}');
      await tester.tap(find.text(tr('Connect')));
      await until(tester, find.text(tr('Yes, pair')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      pc.requests.single.accept(isMine: true);
      await until(tester, find.text(tr('On both ({0})', [1])));
      await tester.pump(const Duration(milliseconds: 400));
      final tag = 'nearby-${language.name}-round2${edits ? '' : '-older'}';

      Finder song(int? here, int? there) => find.byKey(ValueKey('song $here $there'));
      Future<void> tap(Finder finder, {bool shift = false}) async {
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.tap(finder);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
      }

      // One group for all that is on no album, and it comes last.
      expect(find.text(tr('No album')), findsNWidgets(2));
      final none = find.ancestor(of: find.text(tr('No album')).first, matching: find.byType(InkWell)).first;
      expect(tester.getTopLeft(none).dy, greaterThan(tester.getTopLeft(find.text('Album 13')).dy));

      // Albums from the first to the last, by their arrows.
      Finder arrow(String album) => find.descendant(
          of: find.ancestor(of: find.text(album), matching: find.byType(InkWell)).first, matching: find.byTooltip(tr('Copy here')));
      await tap(arrow('Album 11'));
      await tap(arrow('Album 13'), shift: true);
      expect(find.textContaining('${countOf(3, 'song')} ·'), findsOne);

      // Then songs, over one that is on both and one that can only go the other way.
      await tap(find.text(tr('No album')).first);
      expect([for (final t in tester.widgetList<Text>(find.textContaining('Loose'))) t.textSpan!.toPlainText()],
          ['Loose 4  Artist 1', 'Loose 3  Artist 2', 'Loose 2  Artist 3', 'Loose 1  Artist 4'], reason: 'by artist');
      await tap(song(null, 4));
      await tap(song(null, 1), shift: true);
      expect(find.textContaining('${countOf(7, 'song')} ·'), findsOne);
      await shoot(tester, '$tag-1-picked');
      await tap(song(null, 4));
      await tap(song(null, 2), shift: true);
      expect(find.textContaining('${countOf(4, 'song')} ·'), findsOne, reason: 'and let go the same way');

      // Listened to from there, and from here.
      Finder listen(Finder row) => find.descendant(of: row, matching: find.byTooltip(tr('Listen')));
      await tap(listen(song(null, 1)));
      await until(tester, find.byType(Slider));
      expect(engine.heard, [NearbyMachine.wave(1, 200000).length]);
      await shoot(tester, '$tag-2-listening');
      await tap(listen(song(2, null)));
      await until(tester, find.byType(Slider));
      expect(engine.heard, hasLength(2));
      expect(engine.loadedPath, p.join(here.folder.path, '20.wav'));
      await tap(find.byTooltip(tr('Pause')).first);
      expect(engine.status, PlaybackStatus.paused);
      await tap(find.byTooltip(tr('Stop')));
      expect(find.byType(Slider), findsNothing);

      final pencil = find.byIcon(Icons.edit_outlined);
      if (!edits) {
        final there = find.descendant(of: song(null, 1), matching: find.byType(IconButton)).last;
        expect(tester.widget<IconButton>(there).onPressed, isNull);
        expect(tester.takeException(), isNull);
        return leave(tester);
      }

      await tap(find.descendant(of: song(null, 1), matching: pencil));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(tr('Edit on {0}', ['Pixel 7'])), findsOne);
      await tester.enterText(find.widgetWithText(TextField, tr('Title')), 'Named');
      await tester.enterText(find.widgetWithText(TextField, tr('Album')), 'Album 12');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await shoot(tester, '$tag-3-edit');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tap(find.text(tr('Save')));
      await until(tester, find.text(tr('"{0}" was changed.', ['Named'])));
      final changed = await tester.runAsync(() => (pc.db.select(pc.db.tracks)..where((t) => t.id.equals(1))).getSingle());
      expect(changed!.title, 'Named');

      // One on both changes on both.
      await tap(find.descendant(of: song(1, 5), matching: pencil).first);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.widgetWithText(TextField, tr('Year')), '2001');
      await tester.pump();
      await tap(find.text(tr('Save')));
      await until(tester, find.text(tr('"{0}" was changed.', ['Shared'])));
      for (final machine in [here, pc]) {
        final rows = await tester.runAsync(() => (machine.db.select(machine.db.tracks)..where((t) => t.title.equals('Shared'))).get());
        expect(rows!.single.releaseYear, 2001);
      }

      // Deleted only after a second question, and only there.
      for (final sure in [false, true]) {
        await tap(find.descendant(of: song(1, 5), matching: pencil).last);
        await tester.pump(const Duration(milliseconds: 400));
        await tap(find.text(tr('Delete from {0}', ['Pixel 7'])));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.textContaining(tr('It stays on {0}.', [tr('this device')])), findsOne);
        if (sure) await shoot(tester, '$tag-4-delete');
        await tap(find.text(sure ? tr('Delete for good') : tr('Cancel')).last);
        await tester.pump(const Duration(milliseconds: 400));
        if (!sure) await tap(find.text(tr('Cancel')));
        await tester.pump(const Duration(milliseconds: 400));
      }
      await until(tester, find.text(tr('"{0}" was deleted from {1}.', ['Shared', 'Pixel 7'])));
      expect(File(p.join(pc.folder.path, '9.wav')).existsSync(), isFalse);
      expect(File(p.join(here.folder.path, '9.wav')).existsSync(), isTrue);
      expect(song(1, null), findsOne);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  for (final (size, language) in const [
    (Size(1280, 900), AppLanguage.english),
    (smallPhoneSize, AppLanguage.french),
  ]) {
    testWidgets('goes on with a closed window at $size', (tester) async {
      HttpOverrides.global = null;
      usePhoneScreen(tester, size);
      appLanguage = language;
      debugTouch = size == smallPhoneSize;
      final isWide = size != smallPhoneSize;
      late SlowRoad road;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Pixel 7');
        await pc.server.start(port: 0);
        road = await SlowRoad.to(pc.server.port);
        for (final (i, title) in ['First', 'Second', 'Third'].indexed) {
          await pc.describe(await pc.addSong('$i.wav', seed: i, bytes: 2000000), title: title, artist: 'Band', album: title);
        }
      });
      await show(tester, withBanner: true);
      Future<void> pass(Duration time) async {
        for (var t = Duration.zero; t < time; t += const Duration(milliseconds: 50)) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      Future<void> gone(Finder finder) async {
        for (var i = 0; i < 1500 && finder.evaluate().isNotEmpty; i++) {
          await pass(const Duration(milliseconds: 50));
        }
        expect(finder, findsNothing);
      }

      final go = find.text(isWide ? tr('Sync') : tr('Copy here'));
      Future<void> closeWindow() async {
        if (isWide) {
          await tester.tapAt(const Offset(4, 300));
        } else {
          await tester.binding.handlePopRoute();
        }
        await pass(const Duration(milliseconds: 500));
        expect(go, findsNothing);
      }

      expect(find.byIcon(Icons.sync), findsNothing);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('Enter an address')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Enter an address')));
      await tester.pump();
      await tester.tap(find.text(tr('Enter an address')));
      await until(tester, find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), '127.0.0.1:${road.port}');
      await tester.tap(find.text(tr('Connect')));
      await until(tester, find.text(tr('Yes, pair')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      pc.requests.single.accept(isMine: true);
      await until(tester, find.text(tr('Only there ({0})', [3])));
      await tester.pump(const Duration(milliseconds: 400));

      // Picked, closed and opened again.
      final tag = '${language.name}-${size.width.round()}';
      await tester.tap(isWide ? find.byTooltip(tr('Copy here')).first : find.byType(Checkbox).at(1));
      await tester.pump();
      await closeWindow();
      final connected = find.textContaining(tr('Connected to {0}', ['Pixel 7']), findRichText: true);
      expect(connected, findsOne);
      await shoot(tester, 'nearby-$tag-banner-idle');
      Future<void> reopen() async {
        await tester.tap(isWide ? find.text(tr('Open')) : find.byTooltip(tr('Open')));
        await until(tester, go);
        await pass(const Duration(milliseconds: 400));
      }

      await reopen();

      // Under way, and closed again.
      road.perPiece = const Duration(milliseconds: 40);
      await tester.tap(go);
      await until(tester, find.byType(LinearProgressIndicator));
      await closeWindow();
      expect(connected, findsOne);
      expect(find.byType(LinearProgressIndicator), findsOne);
      await until(tester, find.textContaining(tr('{0} of {1} songs', [0, 1]), findRichText: true));
      await shoot(tester, 'nearby-$tag-banner-busy');

      // Cut off in the middle, and back.
      road.isCut = true;
      final lost = find.textContaining(tr('Reconnecting to {0}…', ['Pixel 7']), findRichText: true);
      await until(tester, lost);
      await shoot(tester, 'nearby-$tag-banner-lost');
      road
        ..perPiece = Duration.zero
        ..isCut = false;
      await gone(lost);
      await gone(find.byType(LinearProgressIndicator));
      await until(tester, find.textContaining(tr(isWide ? '{0} copied here.' : '{0} added.', [countOf(1, 'song')]), findRichText: true));
      expect(await tester.runAsync(() => here.db.select(here.db.tracks).get()), hasLength(1));
      expect(pc.heardOf.any((s) => s!.isBusy), isTrue);
      expect(pc.farewells, isEmpty);

      // Another one, which the person over there puts an end to.
      await reopen();
      expect(find.text(tr('Only there ({0})', [2])), findsOne);
      await tester.tap(isWide ? find.byTooltip(tr('Copy here')).first : find.byType(Checkbox).at(1));
      await tester.pump();
      road.perPiece = const Duration(milliseconds: 40);
      await tester.tap(go);
      await until(tester, find.byType(LinearProgressIndicator));
      await closeWindow();
      final underWay = find.textContaining(tr('{0} of {1} songs', [0, 1]), findRichText: true);
      await until(tester, underWay);

      // Stopped here first. The two stay connected, and it is still picked.
      await tester.tap(isWide ? find.text(tr('Stop')) : find.byTooltip(tr('Stop')));
      await until(tester, isWide ? find.text(tr('Disconnect')) : find.byTooltip(tr('Disconnect')));
      expect(connected, findsOne);
      expect(pc.heardOf.any((s) => s!.stopped), isTrue);
      expect(pc.farewells, isEmpty);
      await reopen();
      await tester.tap(go);
      await until(tester, find.byType(LinearProgressIndicator));
      await closeWindow();
      await until(tester, underWay);
      pc.ended.add(pc.visit!);
      await until(tester, find.text(tr('{0} ended the connection.', ['Pixel 7']), findRichText: true));
      await shoot(tester, 'nearby-$tag-banner-ended');
      expect(connected, findsNothing);
      await tester.tap(find.byTooltip(tr('Close')));
      await tester.pump();
      expect(find.byType(NearbyBanner), findsOne);
      expect(find.text(tr('{0} ended the connection.', ['Pixel 7']), findRichText: true), findsNothing);
      expect(await tester.runAsync(() => here.db.select(here.db.tracks).get()), hasLength(1));

      // And one that is ended here, from the banner.
      road.perPiece = Duration.zero;
      await tester.tap(find.text('open'));
      await until(tester, find.text('Pixel 7'));
      final service = ProviderScope.containerOf(tester.element(find.text('Pixel 7').first)).read(nearbyProvider.notifier);
      service.state = service.state.copyWith(found: [FoundDevice(pc.intro, '127.0.0.1', road.port, DateTime.now())]);
      await pass(const Duration(milliseconds: 400));
      await tester.tap(find.text('Pixel 7').first);
      await until(tester, go);
      await pass(const Duration(milliseconds: 400));
      await closeWindow();
      await tester.tap(isWide ? find.text(tr('Disconnect')) : find.byTooltip(tr('Disconnect')));
      await tester.pump();
      expect(connected, findsNothing);
      for (var i = 0; i < 100 && pc.farewells.isEmpty; i++) {
        await pass(const Duration(milliseconds: 50));
      }
      expect(pc.farewells, [pc.visit]);
      expect(tester.takeException(), isNull);
      await tester.runAsync(road.close);
      await leave(tester);
    });
  }

  testWidgets('shows what a device that connected here is doing', (tester) async {
    HttpOverrides.global = null;
    usePhoneScreen(tester, phoneSize);
    debugTouch = true;
    await tester.runAsync(() async {
      root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
      here = await NearbyMachine.create(root, 'here');
      pc = await NearbyMachine.create(root, 'Esteban-PC');
    });
    await show(tester, withBanner: true);
    await tester.tap(find.text('open'));
    await until(tester, find.text(tr('This device is {0}', ['Pixel 7'])));
    final service = ProviderScope.containerOf(tester.element(find.byType(NearbyBanner, skipOffstage: false))).read(nearbyProvider.notifier);
    for (var i = 0; i < 300 && !service.state.isReady; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Only said when the usual one was taken.
    final port = int.tryParse(service.state.addresses.first.split(':').skip(1).join()) ?? NearbyProtocol.port;
    PairedDevice paired(DeviceIntro m) =>
        PairedDevice(id: m.id, name: m.name, platform: 'test', fingerprint: m.fingerprint, secret: 'between us', isMine: true);
    await tester.runAsync(() => service.remember(paired(pc.intro)));
    NearbyClient connect(String visit) => NearbyClient.paired(paired(service.intro), host: '127.0.0.1', port: port, me: pc.intro, visit: visit);

    Future<T> during<T>(Future<T> Function() step) async {
      late T result;
      Object? problem;
      var isDone = false;
      await tester.runAsync(() async {
        unawaited(step().then((r) => result = r, onError: (Object e) {
          problem = e;
          return result;
        }).catchError((Object _) => result).whenComplete(() => isDone = true).then((_) {}, onError: (Object _) {}));
      });
      for (var i = 0; i < 300 && !isDone; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(isDone, isTrue);
      if (problem case final problem?) throw problem;
      return result;
    }

    Finder says(String text) => find.textContaining(text, findRichText: true);

    final first = connect('one');
    await during(() => first.here(const NearbyStatus()));
    await until(tester, find.text('Connected to Esteban-PC'));
    await shoot(tester, 'nearby-visitor-list');
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    await during(() => first.here(const NearbyStatus(isBusy: true, songs: 3, ofSongs: 8)));
    await until(tester, says('3 of 8 songs'));
    await shoot(tester, 'nearby-visitor-banner');
    await during(() => first.here(const NearbyStatus(stopped: true)));
    await until(tester, says('Esteban-PC stopped the transfer.'));
    expect(says('Connected to Esteban-PC'), findsOne);

    await during(() => first.here(const NearbyStatus(isBusy: true)));
    await during(() => first.here(const NearbyStatus()));
    await tester.pump();
    expect(says('stopped the transfer'), findsNothing, reason: 'another one came after it');

    // Silence, and then it is there again.
    for (var i = 0; i < 260 && says('Reconnecting to Esteban-PC…').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(says('Reconnecting to Esteban-PC…'), findsOne);
    await shoot(tester, 'nearby-visitor-lost');
    await during(() => first.here(const NearbyStatus()));
    await until(tester, says('Connected to Esteban-PC'));

    // Ended here, which it hears with its next question.
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pump();
    expect(says('Esteban-PC'), findsNothing);
    await expectLater(
      during(() => first.here(const NearbyStatus())),
      throwsA(isA<NearbyException>().having((e) => e.problem, 'problem', NearbyProblem.stopped)),
    );

    // Ended there.
    final second = connect('two');
    await during(() => second.here(const NearbyStatus()));
    await until(tester, says('Connected to Esteban-PC'));
    await during(second.bye);
    await until(tester, says('Esteban-PC ended the connection.'));
    await shoot(tester, 'nearby-visitor-ended');
    // Something of it that was still on its way does not bring it back.
    await expectLater(
      during(() => second.here(const NearbyStatus(isBusy: true))),
      throwsA(isA<NearbyException>().having((e) => e.problem, 'problem', NearbyProblem.stopped)),
    );
    await tester.pump();
    expect(says('Connected to Esteban-PC'), findsNothing);
    expect(says('Esteban-PC ended the connection.'), findsOne);
    first.close();
    second.close();
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  for (final (size, language) in const [
    (Size(980, 900), AppLanguage.english),
    (smallPhoneSize, AppLanguage.french),
  ]) {
    testWidgets('gets by without a shared Wi-Fi at $size in ${language.name}', (tester) async {
      HttpOverrides.global = null;
      usePhoneScreen(tester, size);
      appLanguage = language;
      debugTouch = size == smallPhoneSize;
      links = FakeLinks();
      late SlowWay way;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('marmelade_nearby_ui_');
        here = await NearbyMachine.create(root, 'here');
        pc = await NearbyMachine.create(root, 'Esteban-PC');
        await pc.server.start(port: 0);
        await pc.describe(await pc.addSong('a.wav', seed: 1), title: 'Ghost', artist: 'Camellia', album: 'GHOST');
        way = await SlowWay.to(() => pc.server.port);
      });
      final deaf = await tester.runAsync(() => SlowWay.to(() => 1));
      links.ways['A'] = (const BluetoothPeer(address: 'A', name: 'Esteban-PC'), way);
      links.ways['B'] = (const BluetoothPeer(address: 'B', name: 'Old phone', isPhone: true), deaf!);
      final tag = '${language.name}-${size.width.round()}';
      final list = find.byType(Scrollable).hitTestable();
      Future<void> reach(Finder finder) async {
        await tester.scrollUntilVisible(finder, 80, scrollable: list.first);
        await tester.ensureVisible(finder);
        await tester.pump();
      }

      await show(tester);
      await tester.tap(find.text('open'));
      await until(tester, find.text(tr('Received songs go to')));
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 100 && links.listeningFor == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(links.listeningFor, isNotNull, reason: 'found over Bluetooth without a tap');

      links.wifiProblem = OwnWifiProblem.locationOff;
      await reach(find.text(tr('Connect directly')));
      await tester.tap(find.text(tr('Connect directly')));
      await until(tester, find.text(tr('Connect directly')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.text(tr('Android only allows it with location on. Turn it on for a moment, and try again.'), skipOffstage: false),
        findsOne,
      );
      links.wifiProblem = null;
      await reach(find.text(tr('Connect directly')));
      await tester.tap(find.text(tr('Connect directly')));
      await until(tester, find.byType(QrCodeView));
      await reach(find.text(tr('Password')));
      expect(find.text('AndroidShare_4821'), findsOne);
      await shoot(tester, 'nearby-$tag-10-wifi');
      links.stopped!();
      await tester.pump();
      expect(find.byType(QrCodeView), findsNothing, reason: 'Android ended it');

      await reach(find.text(tr('Use Bluetooth')));
      await tester.tap(find.text(tr('Use Bluetooth')));
      await until(tester, find.text('Old phone', skipOffstage: false));
      await reach(find.text('Old phone'));
      await shoot(tester, 'nearby-$tag-11-bluetooth');
      await tester.tap(find.text('Old phone'));
      final silent = find.text(
        tr('{0} does not answer over Bluetooth. Open Nearby devices there, and tap Use Bluetooth.', ['Old phone']),
        skipOffstage: false,
      );
      for (var i = 0; i < 100 && silent.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(silent.hitTestable(), findsOne, reason: 'the page goes up to where it says so');

      final peer = find.byKey(const ValueKey('bluetooth A'));
      await reach(peer);
      await tester.tap(peer);
      for (var i = 0; i < 100 && find.text(tr('Yes, pair')).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.ensureVisible(find.text(tr('Yes, pair')));
      await tester.pump();
      await tester.tap(find.text(tr('Yes, pair')));
      await tester.pump();
      pc.requests.single.accept(isMine: true);
      await until(tester, find.text(tr('Only there ({0})', [1])));
      expect(find.text(tr('Over Bluetooth. Most of a minute for each song.')), findsOne);
      await shoot(tester, 'nearby-$tag-12-compare');
      expect(tester.takeException(), isNull);
      final stored = await tester.runAsync(() => here.db.select(here.db.settings).get());
      expect(stored.toString(), isNot(contains('127.0.0.1:${way.port}')), reason: 'that port leads nowhere tomorrow');
      await tester.runAsync(() => Future.wait([way.close(), deaf.close()]));
      await leave(tester);
      expect(links.listeningFor, isNull);
    });
  }
}

/// Plays nothing, and keeps how long the files were that it was given.
class _HeardEngine extends SilentEngine {
  final heard = <int>[];
  var _status = PlaybackStatus.idle;
  String? _path;

  @override
  PlaybackStatus get status => _status;
  @override
  String? get loadedPath => _path;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Duration get position => const Duration(seconds: 42);

  @override
  Future<Duration> load(String filePath, {AudioLoadMode? mode}) async {
    heard.add(File(filePath).lengthSync());
    _path = filePath;
    return duration;
  }

  @override
  Future<void> play() async => _status = PlaybackStatus.playing;
  @override
  void pause() => _status = PlaybackStatus.paused;
  @override
  Future<void> stop() async => _status = PlaybackStatus.idle;
}
