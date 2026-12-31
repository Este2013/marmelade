import 'dart:async';

/// Notices a song that is over although the audio library has not said so.
///
/// SoLoud ends a streamed voice once it has decoded as many samples as the file
/// announces. An MP3 that is cut short, or has a damaged frame in it, never
/// gives that many: the voice then goes on in silence, with its playhead moving,
/// and the next song never comes.
class EndWatch {
  EndWatch({required this.remaining, required this.onPastEnd});

  /// How long until the song should be over, at the speed it is playing. Zero
  /// or less past its end, null while nothing plays or its length is not known.
  final Duration? Function() remaining;

  final void Function() onPastEnd;

  /// How long the library is left to say it first.
  static const margin = Duration(milliseconds: 300);

  Timer? _timer;

  /// Starts over. For whenever what is left changes other than by playing.
  void start() {
    stop();
    final left = remaining();
    if (left == null) return;
    _timer = Timer((left.isNegative ? Duration.zero : left) + margin, _check);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _check() {
    final left = remaining();
    if (left == null) return;
    // Held up on the way, by the output or by a decoder that was behind.
    if (left > Duration.zero) return start();
    onPastEnd();
  }
}
