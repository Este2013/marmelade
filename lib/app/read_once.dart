import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The first value of [provider], for a button that needs it once.
///
/// Not `ref.read(provider.future)`: a stream nothing is watching is paused, so
/// that waits for ever unless some page on screen happens to be watching the
/// same thing. This watches it for as long as the answer takes.
Future<T> readOnce<T>(WidgetRef ref, StreamProvider<T> provider) async {
  final waiting = ProviderScope.containerOf(ref.context, listen: false)
      .listen(provider.future, (_, _) {});
  try {
    return await waiting.read();
  } finally {
    waiting.close();
  }
}
