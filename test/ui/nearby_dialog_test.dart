import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/core/os/platform_support.dart';
import 'package:marmelade/data/transfer/transfer_bundle.dart';
import 'package:marmelade/features/nearby/nearby_dialog.dart';
import 'package:marmelade/features/nearby/nearby_without_wifi.dart';
import 'package:marmelade/l10n/tr.dart';
import 'package:marmelade/services/nearby/nearby_links.dart';
import 'package:marmelade/services/nearby/nearby_service.dart';
import 'package:path/path.dart' as p;

import '../support/fake_links.dart';
import '../support/nearby_machine.dart';
import '../support/phone_screen.dart';

/// The page as a person goes through it, with another device that really answers
/// over the network of this computer.
void main() {
  final shots = Platform.environment['MARMELADE_UI_SHOTS'];
  late Directory root;
  late NearbyMachine here;
  late NearbyMachine pc;
  var links = FakeLinks(canMakeWifi: false, hasBluetooth: false);

  setUpAll(loadPhoneFonts);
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
    for (var i = 0; i < 300 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finder, findsWidgets);
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(here.db),
        artStoreProvider.overrideWithValue(here.art),
        nearbyLinksProvider.overrideWithValue(links),
        machineIdentityProvider.overrideWith((_) async => const TransferOrigin(machineId: 'here', machineName: 'Pixel 7')),
        nearbyStagingProvider.overrideWith((_) async => Directory(p.join(root.path, 'staging'))),
      ],
      child: RepaintBoundary(
        key: const Key('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto', colorSchemeSeed: Colors.deepOrange),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(onPressed: () => showNearbyDialog(context), child: const Text('open')),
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
      expect(find.text(countOf(2, 'difference')), findsOne);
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
