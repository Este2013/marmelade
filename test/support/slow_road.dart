import 'dart:async';
import 'dart:io';

/// A way to another port of this computer that can be slow, and cut off.
class SlowRoad {
  SlowRoad._(this._server, this._to);

  static Future<SlowRoad> to(int port) async {
    final road = SlowRoad._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), port);
    road._server.listen((socket) => unawaited(road._carry(socket)));
    return road;
  }

  final ServerSocket _server;
  final int _to;
  final _open = <Socket>{};

  int get port => _server.port;

  /// For each piece of at most 64 kB.
  Duration perPiece = Duration.zero;
  var _isCut = false;

  /// Breaks what is open, and lets nothing new through until it is over.
  set isCut(bool cut) {
    _isCut = cut;
    if (cut) _dropAll();
  }

  void _dropAll() {
    for (final socket in _open.toList()) {
      socket.destroy();
    }
  }

  Future<void> _carry(Socket from) async {
    if (_isCut) return from.destroy();
    final Socket there;
    try {
      there = await Socket.connect(InternetAddress.loopbackIPv4, _to);
    } on SocketException {
      return from.destroy();
    }
    _open.addAll([from, there]);
    Future<void> pass(Socket a, Socket b) async {
      try {
        await b.addStream(a.asyncMap((piece) async {
          if (perPiece > Duration.zero) await Future<void>.delayed(perPiece * (piece.length / 65536));
          return piece;
        }));
      } on Object {
        // Cut on one of its ends.
      }
      a.destroy();
      b.destroy();
      _open.removeAll([a, b]);
    }

    for (final socket in [from, there]) {
      unawaited(socket.done.then((_) {}, onError: (Object _) {}));
    }
    unawaited(pass(from, there));
    unawaited(pass(there, from));
  }

  Future<void> close() async {
    _isCut = true;
    _dropAll();
    await _server.close();
  }
}
