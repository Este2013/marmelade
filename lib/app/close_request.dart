/// Closes the app once, whenever it was asked to.
///
/// The window is there well before the library is, and a slow computer can take
/// many seconds in between. The window leaves closing to the app from its very
/// first moment, so a close asked for that early used to be lost: nothing was
/// listening yet. Here it is kept until there is something to close properly.
class CloseRequest {
  Future<void> Function()? _close;
  Future<void>? _closing;

  /// Whether the person wants the app closed.
  bool get isAsked => _asked;
  var _asked = false;

  /// Closes the app, now or as soon as it is [ready]. Asking again changes
  /// nothing.
  Future<void> ask() async {
    _asked = true;
    await _closeIfReady();
  }

  /// From here on, [close] is how the app closes. Does it at once if that was
  /// asked for meanwhile.
  Future<void> ready(Future<void> Function() close) async {
    _close = close;
    if (_asked) await _closeIfReady();
  }

  Future<void> _closeIfReady() async => _closing ??= _close?.call();
}
