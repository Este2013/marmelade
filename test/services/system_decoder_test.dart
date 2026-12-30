import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/audio/system_decoder.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory folder;
  late List<String> asked;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('decoder_test');
    asked = [];
  });
  tearDown(() => folder.deleteSync(recursive: true));

  SystemDecoder decoder({Future<void>? wait}) => SystemDecoder(
        directory: folder,
        decode: (from, to) async {
          asked.add(p.basename(from));
          await wait;
          if (from.contains('broken')) throw const FileSystemException('no');
          await File(to).writeAsString(from);
        },
      );
  Iterable<String> kept() =>
      folder.listSync().whereType<File>().map((file) => file.readAsStringSync());

  test('only m4a files need it', () {
    expect(SystemDecoder.needs('/a/Song.M4A'), isTrue);
    expect(SystemDecoder.needs('/a/Song.mp3'), isFalse);
  });

  test('a song made ahead is not made again', () async {
    final hold = Completer<void>();
    final system = decoder(wait: hold.future);
    unawaited(system.prepare('b.m4a'));
    // Asked for while still in the making.
    final file = system.decoded('b.m4a');
    hold.complete();
    expect((await file).readAsStringSync(), 'b.m4a');
    expect(asked, ['b.m4a']);
  });

  test('keeps the song playing and the next, and nothing before them', () async {
    final system = decoder();
    for (final song in ['a.m4a', 'b.m4a', 'c.m4a', 'd.m4a']) {
      await system.decoded(song);
    }
    await pumpEventQueue();
    expect(kept(), unorderedEquals(['c.m4a', 'd.m4a']));
  });

  test('makes a song again when the system threw its file away', () async {
    final system = decoder();
    (await system.decoded('a.m4a')).deleteSync();
    expect((await system.decoded('a.m4a')).existsSync(), isTrue);
    expect(asked, ['a.m4a', 'a.m4a']);
  });

  test('a file that cannot be decoded says so when it is played, not before', () async {
    final system = decoder();
    await system.prepare('broken.m4a');
    await expectLater(system.decoded('broken.m4a'), throwsA(isA<FileSystemException>()));
  });

  test('clears what an earlier run left', () async {
    File(p.join(folder.path, 'x-1.wav')).writeAsStringSync('old');
    await decoder().decoded('a.m4a');
    expect(kept(), ['a.m4a']);
  });
}
