import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/audio/spectrum_levels.dart';

/// 256 samples of what [at] says, starting at a moment that differs per frame
/// as it does while playing.
Float32List samples(int frame, double Function(double seconds) at) =>
    Float32List.fromList([
      for (var i = 0; i < 256; i++) at((frame * 1470 + i) / 44100),
    ]);

double tone(double seconds, double frequency) =>
    math.sin(2 * math.pi * frequency * seconds);

void main() {
  test('every bass bar moves with the bass', () {
    final spectrum = SpectrumLevels(48);
    for (var frame = 0; frame < 60; frame++) {
      spectrum.add(samples(frame, (t) => 0.8 * tone(t, 90)));
    }
    // The ones that never moved were among these.
    for (var i = 0; i < 12; i++) {
      expect(spectrum.levels[i], greaterThan(0.3), reason: 'bar $i');
    }
    // And next to each other they are about as tall.
    for (var i = 1; i < 12; i++) {
      expect((spectrum.levels[i] - spectrum.levels[i - 1]).abs(), lessThan(0.25),
          reason: 'bar $i');
    }
  });

  test('a loud drop does not send the bars to the ceiling', () {
    final random = math.Random(1);
    final spectrum = SpectrumLevels(48);
    for (var frame = 0; frame < 120; frame++) {
      // Everything at once, as loud as it goes: bass, a saw, and noise.
      spectrum.add(samples(frame, (t) {
        final saw = 2 * (t * 220 % 1) - 1;
        return (1.2 * tone(t, 50) + saw + 0.5 * (random.nextDouble() * 2 - 1))
            .clamp(-1.0, 1.0);
      }));
      expect(spectrum.levels.where((level) => level > 0.95), isEmpty);
    }
    expect(spectrum.levels.where((level) => level > 0.8).length, lessThan(12));
    expect(spectrum.levels.where((level) => level > 0.1).length, greaterThan(30));
  });

  test('the volume makes no difference to the picture', () {
    final loud = SpectrumLevels(48);
    final soft = SpectrumLevels(48);
    for (var frame = 0; frame < 60; frame++) {
      double at(double t) => 0.5 * tone(t, 110) + 0.2 * tone(t, 2500);
      loud.add(samples(frame, at));
      soft.add(samples(frame, (t) => 0.2 * at(t)));
    }
    for (var i = 0; i < 48; i++) {
      expect(soft.levels[i], closeTo(loud.levels[i], 0.02));
    }
  });

  test('silence is flat, and what came before it falls away', () {
    final spectrum = SpectrumLevels(48);
    for (var frame = 0; frame < 20; frame++) {
      spectrum.add(samples(frame, (t) => tone(t, 440)));
    }
    for (var frame = 0; frame < 90; frame++) {
      spectrum.add(Float32List(256));
    }
    expect(spectrum.levels.every((level) => level < 0.01), isTrue);
  });
}
