import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/nearby/song_editor.dart';
import 'package:marmelade/services/nearby/nearby_client.dart';
import 'package:marmelade/services/nearby/nearby_device.dart';
import 'package:marmelade/services/nearby/nearby_protocol.dart';
import 'package:marmelade/services/nearby/pairing.dart';
import 'package:path/path.dart' as p;

import '../../support/nearby_machine.dart';

/// One song of the other device listened to, corrected or deleted.
void main() {
  late Directory root;
  late NearbyMachine pc;
  late NearbyMachine phone;
  late NearbyClient client;
  late int song;
  late int album;

  void pair({bool isMine = true}) {
    final secret = Pairing.newNonce();
    PairedDevice device(NearbyMachine m) => PairedDevice(
          id: m.name,
          name: m.name,
          platform: 'test',
          fingerprint: m.certificate.fingerprint,
          secret: secret,
          isMine: isMine,
        );
    phone.devices['pc'] = device(pc);
    client = NearbyClient.paired(device(phone), host: '127.0.0.1', port: phone.server.port, me: pc.intro);
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('marmelade_edit_');
    pc = await NearbyMachine.create(root, 'pc');
    phone = await NearbyMachine.create(root, 'phone');
    await phone.server.start(port: 0);
    song = await phone.addSong('a/one.wav', seed: 1);
    album = (await phone.describe(song, title: 'One', artist: 'Somebody', album: 'First')).album;
    final other = await phone.addSong('a/two.wav', seed: 2);
    await phone.describe(other, title: 'Two', artist: 'Another', album: 'Second');
  });
  tearDown(() async {
    client.close();
    await pc.close();
    await phone.close();
    root.deleteSync(recursive: true);
  });

  Future<Track> row() => (phone.db.select(phone.db.tracks)..where((t) => t.id.equals(song))).getSingle();
  Matcher fails(NearbyProblem problem) => throwsA(isA<NearbyException>().having((e) => e.problem, 'problem', problem));

  test('changes only what it was told to, and empties what is empty', () async {
    pair();
    await client.library();
    await phone.editor.change(song, const SongChanges({'year': 1999, 'trackNo': 3}));
    expect(
      await client.change(song, const SongChanges({'title': 'Uno', 'year': null, 'artists': ['another', 'New One'], 'album': 'Second', 'albumBy': 'Another'})),
      isTrue,
    );
    final now = (await phone.editor.edit.watchTrack(song).first)!;
    expect((now.title, now.releaseYear, now.trackNo, now.albumTitle), ('Uno', null, 3, 'Second'));
    expect([for (final c in now.credits) (c.name, c.role)], [('Another', CreditRole.mainArtist), ('New One', CreditRole.mainArtist)]);
    expect((await phone.db.select(phone.db.artists).get()).map((a) => a.name), unorderedEquals(['Somebody', 'Another', 'New One']));
    expect(await (phone.db.select(phone.db.albums)..where((a) => a.id.equals(album))).get(), isEmpty, reason: 'nothing is on it any more');

    await client.change(song, const SongChanges({'album': null}));
    expect((await row()).albumId, isNull);
  });

  test('an album of somebody else is not taken for the own one', () async {
    pair();
    await client.library();
    await client.change(song, const SongChanges({'album': 'Second'}));
    final now = await row();
    final on = await (phone.db.select(phone.db.albums)..where((a) => a.id.equals(now.albumId!))).getSingle();
    final artist = await (phone.db.select(phone.db.artists)..where((a) => a.id.equals(on.albumArtistId!))).getSingle();
    expect((on.title, artist.name), ('Second', 'Somebody'));
    expect(await phone.db.select(phone.db.albums).get(), hasLength(2));
  });

  test('deletes the file and the song, and the album it leaves empty', () async {
    pair();
    await client.library();
    expect(await client.delete(song), isTrue);
    expect(File(p.join(phone.folder.path, 'a', 'one.wav')).existsSync(), isFalse);
    expect(File(p.join(phone.folder.path, 'a', 'two.wav')).existsSync(), isTrue);
    expect((await phone.db.select(phone.db.tracks).get()).single.title, 'Two');
    expect((await phone.db.select(phone.db.mediaFiles).get()), hasLength(1));
    expect((await phone.db.select(phone.db.albums).get()).single.title, 'Second');
    expect((await client.library()).files, hasLength(1));
  });

  test('keeps the song when its file was not allowed to go', () async {
    pair();
    await client.library();
    phone.keepsFiles = true;
    expect(await client.delete(song), isFalse);
    expect((await row()).title, 'One');
  });

  test('leaves a song alone that has another file by now', () async {
    pair();
    await client.library();
    final file = File(p.join(phone.folder.path, 'a', 'one.wav'))..writeAsBytesSync(NearbyMachine.wave(7, 300000));
    file.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    await phone.scan();
    expect(await client.delete(song), isFalse);
    expect(file.existsSync(), isTrue);
  });

  test('somebody else can neither change nor delete', () async {
    pair(isMine: false);
    await client.library();
    await expectLater(client.change(song, const SongChanges({'title': 'Mine now'})), fails(NearbyProblem.other));
    await expectLater(client.delete(song), fails(NearbyProblem.other));
    expect((await row()).title, 'One');
    expect(File(p.join(phone.folder.path, 'a', 'one.wav')).existsSync(), isTrue);
  });

  test('nothing is changed that was not shown, or with something that is no correction', () async {
    pair();
    await expectLater(client.delete(song), fails(NearbyProblem.other));
    await client.library();
    for (final wrong in const [
      {'title': null},
      {'title': ' '},
      {'year': 'x'},
      {'artists': ['']},
    ]) {
      await expectLater(client.change(song, SongChanges(wrong)), fails(NearbyProblem.other));
    }
    expect((await row()).title, 'One');
  });

  test('brings a song here to listen to', () async {
    pair();
    await client.library();
    final to = File(p.join(root.path, 'listen.wav'));
    var bytes = 0;
    await client.download(song, to, onBytes: (now) => bytes = now);
    expect(to.readAsBytesSync(), NearbyMachine.wave(1, 200000));
    expect(bytes, to.lengthSync());
  });
}
