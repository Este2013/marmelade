import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/audio/end_watch.dart';

void main() {
  const length = Duration(minutes: 3);
  late Duration position;
  late bool playing;
  late int ended;
  late EndWatch watch;

  setUp(() {
    position = Duration.zero;
    playing = true;
    ended = 0;
    watch = EndWatch(
      remaining: () => playing ? length - position : null,
      onPastEnd: () => ended++,
    );
  });

  /// Has the playhead move for [time], as a voice does that never ends.
  void play(FakeAsync async, Duration time) {
    const tick = Duration(milliseconds: 50);
    for (var gone = Duration.zero; gone < time; gone += tick) {
      if (playing) position += tick;
      async.elapse(tick);
    }
  }

  test('a voice that goes on past the end is ended once, just after it', () {
    fakeAsync((async) {
      watch.start();
      play(async, length);
      expect(ended, 0, reason: 'the library is given a moment to say so itself');
      play(async, const Duration(seconds: 1));
      expect(ended, 1);
      play(async, const Duration(minutes: 1));
      expect(ended, 1);
    });
  });

  test('a jump back puts the end off, and one ahead brings it closer', () {
    fakeAsync((async) {
      watch.start();
      play(async, const Duration(minutes: 2));
      position = Duration.zero;
      watch.start();
      play(async, const Duration(minutes: 2));
      expect(ended, 0);
      position = length - const Duration(seconds: 1);
      watch.start();
      play(async, const Duration(seconds: 2));
      expect(ended, 1);
    });
  });

  test('a playhead that was held up gets the time it still needs', () {
    fakeAsync((async) {
      watch.start();
      play(async, const Duration(minutes: 1));
      // Sound held up, with nobody having paused.
      async.elapse(const Duration(minutes: 5));
      expect(ended, 0);
      play(async, const Duration(minutes: 2, seconds: 1));
      expect(ended, 1);
    });
  });

  test('nothing is ended once stopped, or when nothing plays', () {
    fakeAsync((async) {
      watch.start();
      watch.stop();
      async.elapse(length * 2);
      playing = false;
      watch.start();
      async.elapse(length * 2);
      expect(ended, 0);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
