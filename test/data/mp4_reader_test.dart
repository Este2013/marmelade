import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/data/fs/file_identity.dart';
import 'package:marmelade/data/metadata/tag_reader.dart';
import 'package:path/path.dart' as p;

/// Files put together by hand, box by box, so the tests carry no music.
Uint8List box(String type, List<int> content) {
  final size = ByteData(4)..setUint32(0, content.length + 8);
  return Uint8List.fromList(
      [...size.buffer.asUint8List(), ...latin1.encode(type), ...content]);
}

List<int> u16(int value) => [value >> 8 & 255, value & 255];
List<int> u32(int value) => [...u16(value >> 16), ...u16(value & 0xFFFF)];
List<int> zeros(int count) => List.filled(count, 0);

Uint8List data(List<int> value) => box('data', [...zeros(8), ...value]);
Uint8List tag(String name, List<Object> values) => box(name, [
      for (final value in values)
        ...data(value is String ? utf8.encode(value) : value as List<int>),
    ]);
Uint8List custom(String name, List<String> values) => box('----', [
      ...box('mean', [...zeros(4), ...latin1.encode('com.apple.iTunes')]),
      ...box('name', [...zeros(4), ...latin1.encode(name)]),
      for (final value in values) ...data(utf8.encode(value)),
    ]);

/// A picture as small as they come.
final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

Uint8List track({bool lossless = false}) {
  final entry = [
    ...zeros(6), ...u16(1), ...zeros(8), //
    ...u16(2), ...u16(16), ...zeros(4), ...u16(lossless ? 30464 : 44100), ...zeros(2),
    if (lossless)
      ...box('alac', [
        ...zeros(4), ...u32(4096), 0, 24, 40, 10, 14, 2, ...u16(255), //
        ...zeros(8), ...u32(96000),
      ]),
  ];
  return box('trak', [
    ...box('mdia', [
      ...box('mdhd', [...zeros(12), ...u32(44100), ...u32(44100 * 200), ...zeros(4)]),
      ...box('hdlr', [...zeros(8), ...latin1.encode('soun'), ...zeros(12)]),
      ...box('minf', [
        ...box('stbl', [
          ...box('stsd', [...zeros(4), ...u32(1), ...box(lossless ? 'alac' : 'mp4a', entry)]),
        ]),
      ]),
    ]),
  ]);
}

Uint8List song(
  List<Uint8List> tags, {
  bool lossless = false,
  bool audioFirst = false,
  List<int>? audio,
}) {
  final movie = box('moov', [
    ...box('mvhd', [...zeros(12), ...u32(1000), ...u32(200000), ...zeros(80)]),
    ...track(lossless: lossless),
    ...box('udta', [
      ...box('meta', [
        ...zeros(4),
        ...box('hdlr', zeros(25)),
        ...box('ilst', [for (final tag in tags) ...tag]),
      ]),
    ]),
  ]);
  final sound = box('mdat', audio ?? List.generate(500000, (i) => i * 7 & 255));
  return Uint8List.fromList([
    ...box('ftyp', latin1.encode('M4A \u0000\u0000\u0002\u0000isom')),
    if (audioFirst) ...sound,
    ...movie,
    if (!audioFirst) ...sound,
  ]);
}

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('mp4_test'));
  tearDown(() => folder.deleteSync(recursive: true));

  File write(Uint8List bytes, [String name = 'a.m4a']) =>
      File(p.join(folder.path, name))..writeAsBytesSync(bytes);

  const reader = TagReader();

  test('reads the tags of a song', () {
    final file = write(song([
      tag('©nam', ['Été']),
      tag('©ART', ['Someone']),
      tag('aART', ['A Band']),
      tag('©alb', ['The Album']),
      tag('©wrt', ['Who Wrote It']),
      tag('©gen', ['Pop']),
      tag('©day', ['2019-04-05T07:00:00Z']),
      tag('trkn', [
        [...u16(0), ...u16(3), ...u16(9), ...u16(0)],
      ]),
      tag('disk', [
        [...u16(0), ...u16(1), ...u16(0)],
      ]),
      tag('cpil', [
        [1],
      ]),
      tag('tmpo', [u16(128)]),
      custom('replaygain_track_gain', ['-7.25 dB']),
    ]));
    final m = reader.read(file);

    expect(m.title, 'Été');
    expect(m.albumTitle, 'The Album');
    expect(m.albumArtistRaw, 'A Band');
    expect(m.mainCredits.single.value, 'Someone');
    expect(m.credits.where((c) => c.role == CreditRole.composer).single.value,
        'Who Wrote It');
    expect(m.genres, ['Pop']);
    expect((m.year, m.month, m.day), (2019, 4, 5));
    expect((m.trackNo, m.trackTotal, m.discNo, m.discTotal), (3, 9, 1, null));
    expect(m.isCompilation, isTrue);
    expect(m.bpm, 128);
    expect(m.replayGainDb, -7.25);
    expect(m.duration, const Duration(seconds: 200));
    expect((m.sampleRate, m.channels, m.bitrate), (44100, 2, 20000));
    expect((m.codec, m.lossless), ('aac', false));
  });

  test('a date the way YouTube downloads write it does not lose the song', () {
    final m = reader.read(write(song([
      tag('©nam', ['A Song']),
      tag('©day', ['20180820']),
    ])));
    expect((m.title, m.year), ('A Song', 2018));
  });

  test('several artists, listed one by one, need no guessing', () {
    for (final tags in [
      [tag('©ART', ['One', 'Two & Three'])],
      [tag('©ART', ['One, Two & Three']), custom('ARTISTS', ['One', 'Two & Three'])],
    ]) {
      final credits = reader.read(write(song(tags))).mainCredits.toList();
      expect(credits.map((c) => c.value), ['One', 'Two & Three']);
      expect(credits.every((c) => c.isPreSplit), isTrue);
    }
  });

  test('a genre can be a number', () {
    final m = reader.read(write(song([tag('gnre', [u16(18)])])));
    expect(m.genres, ['Rock']);
  });

  test('knows Apple Lossless, and its real sample rate', () {
    final m = reader.read(write(song([], lossless: true)));
    expect((m.codec, m.lossless, m.bitDepth, m.sampleRate), ('alac', true, 24, 96000));
  });

  test('reads the cover only when asked to', () {
    final file = write(song([tag('covr', [png])]));
    expect(reader.read(file).pictures, isEmpty);
    final picture = reader.read(file, includePictures: true).pictures.single;
    expect(picture.bytes, png);
    expect(picture.role, ImageRole.front);
  });

  test('changing the tags leaves the song the same one', () {
    const hasher = FileHasher();
    final before = write(song([tag('©nam', ['Old'])]), 'a.m4a');
    final after = write(
        song([tag('©nam', ['A much longer name']), tag('covr', [png])]), 'b.m4a');
    final last = write(song([tag('©nam', ['Old'])], audioFirst: true), 'c.m4a');
    final other = write(
        song([tag('©nam', ['Old'])], audio: List.filled(500000, 3)), 'd.m4a');
    final key = hasher.quickIdentify(before);
    expect(key.payloadExact, isTrue);
    expect(hasher.quickIdentify(after).quickKey, key.quickKey);
    expect(hasher.quickIdentify(last).quickKey, key.quickKey);
    expect(hasher.quickIdentify(other).quickKey, isNot(key.quickKey));
  });

  test('a file cut short or that is something else is refused, not looped on', () {
    final whole = song([tag('©nam', ['A Song'])]);
    for (final length in [0, 7, 30, 60, 200, 400]) {
      reader.tryRead(write(Uint8List.sublistView(whole, 0, length)));
    }
    expect(reader.tryRead(write(Uint8List.fromList(zeros(5000)))), isNull);
  });
}
