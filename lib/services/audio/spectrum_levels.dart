import 'dart:math' as math;
import 'dart:typed_data';

/// Turns what is being played into the heights of a row of bars.
///
/// Works from the waveform. The engine has a spectrum of its own, but one cut
/// off at a level any loud song is above nearly all the time, which left half
/// of the bars at the top.
class SpectrumLevels {
  SpectrumLevels(this.barCount)
      : levels = List.filled(barCount, 0),
        peaks = List.filled(barCount, 0);

  final int barCount;

  /// Bar heights, 0 to 1.
  final List<double> levels;

  /// Slowly falling markers, which make short sounds readable.
  final List<double> peaks;

  /// What the engine mixes at.
  static const _sampleRate = 44100.0;
  static const _lowest = 45.0;
  static const _highest = 16000.0;

  /// The transform is longer than the 256 samples there are, so that the low
  /// bars, which are closer together than those can tell apart, still each
  /// have a value between their neighbours'.
  static const _size = 1024;

  /// From the bottom of a bar to the top, in decibels.
  static const _range = 42.0;

  /// Where the loudest bar comes to, leaving room for the next beat.
  static const _loudest = 0.9;

  /// Music gets quieter by about this much per octave going up. Taken back out,
  /// or the right half would hardly move.
  static const _tilt = 3.0;

  /// How quickly the bars adapt to a quieter song, in decibels per frame.
  static const _easing = 0.03;

  /// Nothing under this level is made to look loud.
  static const _quietest = -45.0;

  /// The loudest any bar has been of late.
  double _reference = _quietest;

  final _real = Float64List(_size);
  final _imaginary = Float64List(_size);
  final _power = Float64List(_size ~/ 2);

  void add(Float32List waveform) {
    final count = math.min(waveform.length, _size);
    if (count < 2) return;
    _transform(waveform, count);

    final targets = Float64List(barCount);
    var loudest = double.negativeInfinity;
    for (var i = 0; i < barCount; i++) {
      final from = _binAt(i / barCount);
      final to = _binAt((i + 1) / barCount);
      final power = _powerBetween(from, to);
      final octaves = math.log((from + to) / 2 / _binAt(0)) / math.ln2;
      targets[i] = power <= 1e-12
          ? double.negativeInfinity
          : 10 * math.log(power) / math.ln10 + octaves * _tilt;
      loudest = math.max(loudest, targets[i]);
    }

    // Up at once, down slowly: a drop does not hit the ceiling, and a quiet
    // passage in a loud song still looks quiet.
    _reference = math.max(_quietest, math.max(loudest, _reference - _easing));

    for (var i = 0; i < barCount; i++) {
      final target =
          (_loudest + (targets[i] - _reference) / _range).clamp(0.0, 1.0);
      // Rise quickly, fall slowly: the opposite reads as sluggish and mushy.
      levels[i] += (target - levels[i]) * (target > levels[i] ? 0.55 : 0.16);
      peaks[i] = math.max(levels[i], math.max(0, peaks[i] - 0.012));
    }
  }

  /// Where in the transform the frequency at [fraction] of the row is. Every
  /// octave gets the same width.
  static double _binAt(double fraction) =>
      _lowest * math.pow(_highest / _lowest, fraction) * _size / _sampleRate;

  /// The strongest the sound is between two places in the transform.
  double _powerBetween(double from, double to) {
    var strongest = _powerAt((from + to) / 2);
    for (var bin = from.ceil(); bin <= to && bin < _power.length; bin++) {
      strongest = math.max(strongest, _power[bin]);
    }
    return strongest;
  }

  double _powerAt(double place) {
    final below = place.floor().clamp(0, _power.length - 2);
    final part = (place - below).clamp(0.0, 1.0);
    return _power[below] * (1 - part) + _power[below + 1] * part;
  }

  /// Fills [_power], where a tone as loud as can be is 1.
  void _transform(Float32List waveform, int count) {
    var average = 0.0;
    for (var i = 0; i < count; i++) {
      average += waveform[i];
    }
    average /= count;

    _imaginary.fillRange(0, _size, 0);
    _real.fillRange(0, _size, 0);
    final bits = _size.bitLength - 1;
    for (var i = 0; i < count; i++) {
      final window = 0.5 - 0.5 * math.cos(2 * math.pi * i / (count - 1));
      _real[_reversed(i, bits)] = (waveform[i] - average) * window;
    }

    for (var length = 2; length <= _size; length *= 2) {
      final half = length ~/ 2;
      final stepReal = math.cos(-2 * math.pi / length);
      final stepImaginary = math.sin(-2 * math.pi / length);
      for (var start = 0; start < _size; start += length) {
        var turnReal = 1.0;
        var turnImaginary = 0.0;
        for (var i = start; i < start + half; i++) {
          final j = i + half;
          final real = _real[j] * turnReal - _imaginary[j] * turnImaginary;
          final imaginary = _real[j] * turnImaginary + _imaginary[j] * turnReal;
          _real[j] = _real[i] - real;
          _imaginary[j] = _imaginary[i] - imaginary;
          _real[i] += real;
          _imaginary[i] += imaginary;
          final next = turnReal * stepReal - turnImaginary * stepImaginary;
          turnImaginary = turnReal * stepImaginary + turnImaginary * stepReal;
          turnReal = next;
        }
      }
    }

    // A tone comes out at a quarter of the samples there were.
    final full = count / 4;
    for (var i = 0; i < _power.length; i++) {
      _power[i] = (_real[i] * _real[i] + _imaginary[i] * _imaginary[i]) /
          (full * full);
    }
  }

  static int _reversed(int value, int bits) {
    var result = 0;
    for (var i = 0; i < bits; i++) {
      result = result << 1 | (value >> i & 1);
    }
    return result;
  }
}
