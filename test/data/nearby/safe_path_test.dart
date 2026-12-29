import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/data/nearby/safe_path.dart';

void main() {
  test('an ordinary path stays as it is', () {
    expect(safeRelativePath('かめりあ/Album (2020)/01. Été.mp3'), 'かめりあ/Album (2020)/01. Été.mp3');
  });

  test('nothing leads out of the folder', () {
    expect(safeRelativePath('../../etc/song.mp3'), 'etc/song.mp3');
    expect(safeRelativePath(r'..\..\Windows\song.mp3'), 'Windows/song.mp3');
    expect(safeRelativePath('/absolute/song.mp3'), 'absolute/song.mp3');
    expect(safeRelativePath(r'C:\Users\song.mp3'), 'C_/Users/song.mp3');
    expect(safeRelativePath('../..'), isNull);
    expect(safeRelativePath(''), isNull);
  });

  test('what another system refuses is replaced', () {
    expect(safeRelativePath('AC/DC?/What: "why".mp3'), 'AC/DC_/What_ _why_.mp3');
    expect(safeRelativePath('Artist./CON.mp3'), 'Artist/_CON.mp3');
    expect(safeRelativePath('a\u0000b.mp3'), 'a_b.mp3');
  });

  test('a name that is too long keeps its ending', () {
    final short = safeRelativePath('${'あ' * 300}.flac')!;
    expect(short.runes.length, 120);
    expect(short, endsWith('.flac'));
  });
}
