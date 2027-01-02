import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/close_request.dart';

void main() {
  late CloseRequest request;
  late int closed;
  Future<void> close() async => closed++;

  setUp(() {
    request = CloseRequest();
    closed = 0;
  });

  test('asked while the app is starting, it closes as soon as it can', () async {
    await request.ask();
    expect(closed, 0);
    expect(request.isAsked, isTrue);

    await request.ready(close);
    expect(closed, 1);
  });

  test('asked later, it closes at once', () async {
    await request.ready(close);
    expect(closed, 0);
    expect(request.isAsked, isFalse);

    await request.ask();
    expect(closed, 1);
  });

  test('asked more than once, it closes once', () async {
    await request.ask();
    await request.ask();
    await request.ready(close);
    await request.ask();
    expect(closed, 1);
  });
}
