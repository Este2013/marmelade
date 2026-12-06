import 'dart:math' as math;

import '../../services/audio/playback_engine.dart';
import 'living_art_models.dart';

/// Turns a raw [SpectrumFrame] into the three smoothed numbers the effect
/// actually reacts to -- the same fast-attack/slow-release idea
/// `SpectrumBars` already uses for its own bars, since a plot of raw FFT
/// bins is far too jittery to drive anything continuous directly.
class LivingArtAudioTracker {
  var _bass = 0.0;
  var _treble = 0.0;
  var _bassTrend = 0.0;
  var _pulse = 0.0;

  LivingArtAudio absorb(SpectrumFrame frame) {
    final bins = frame.magnitudes;
    if (bins.length < 4) {
      return LivingArtAudio(bass: _bass, treble: _treble, pulse: _pulse);
    }

    // Linear bins, not the log-spaced grouping SpectrumBars uses for display
    // -- "how much bass" only needs a rough slice, not a readable chart.
    final bassEnd = math.max(2, (bins.length * 0.12).round());
    final trebleStart = (bins.length * 0.65).round();

    var bassPeak = 0.0;
    for (var i = 1; i < bassEnd; i++) {
      if (bins[i] > bassPeak) bassPeak = bins[i];
    }
    var treblePeak = 0.0;
    for (var i = trebleStart; i < bins.length; i++) {
      if (bins[i] > treblePeak) treblePeak = bins[i];
    }
    bassPeak = bassPeak.clamp(0.0, 1.0);
    treblePeak = treblePeak.clamp(0.0, 1.0);

    _bass += (bassPeak - _bass) * (bassPeak > _bass ? 0.6 : 0.1);
    _treble += (treblePeak - _treble) * (treblePeak > _treble ? 0.6 : 0.15);

    // A struck note: bass well above its own slow-moving trend, and not
    // already mid-pulse from the last one.
    _bassTrend += (_bass - _bassTrend) * 0.04;
    if (_bass > _bassTrend * 1.6 + 0.08 && _pulse < 0.2) {
      _pulse = 1.0;
    } else {
      _pulse = math.max(0, _pulse - 0.05);
    }

    return LivingArtAudio(bass: _bass, treble: _treble, pulse: _pulse);
  }
}
