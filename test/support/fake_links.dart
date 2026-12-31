import 'dart:async';
import 'dart:io';

import 'package:marmelade/services/nearby/nearby_links.dart';

/// Bluetooth as the app sees it: a port here that leads to the server of another
/// device, with one connection at a time and only so many bytes a second.
class SlowWay {
  SlowWay._(this._listener, this._to, this._bytesPerSecond) {
    unawaited(_serve());
  }

  static Future<SlowWay> to(int Function() port, {int bytesPerSecond = 4000000}) async =>
      SlowWay._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), port, bytesPerSecond);

  final ServerSocket _listener;
  final int Function() _to;
  final int _bytesPerSecond;
  final _open = <Socket>{};

  int get port => _listener.port;
  var connections = 0;
  var atOnce = 0;
  var bytes = 0;

  /// Cuts the connection there is, as walking away does.
  void cut() {
    for (final socket in {..._open}) {
      socket.destroy();
    }
  }

  Future<void> close() async {
    await _listener.close();
    cut();
  }

  Future<void> _serve() async {
    final waiting = StreamIterator(_listener);
    while (await waiting.moveNext()) {
      final app = waiting.current;
      final Socket there;
      try {
        there = await Socket.connect(InternetAddress.loopbackIPv4, _to());
      } on SocketException {
        app.destroy();
        continue;
      }
      connections++;
      atOnce++;
      _open.addAll([app, there]);
      await Future.wait([_pass(app, there), _pass(there, app)]);
      _open.removeAll([app, there]);
      atOnce--;
    }
  }

  Future<void> _pass(Socket from, Socket to) async {
    try {
      await for (final some in from) {
        bytes += some.length;
        await Future<void>.delayed(Duration(microseconds: some.length * 1000000 ~/ _bytesPerSecond));
        to.add(some);
        await to.flush();
      }
      await to.close();
    } on Exception {
      // Cut.
    } on StateError {
      // The same, while something was on its way.
    }
    from.destroy();
    to.destroy();
  }
}

class FakeLinks implements NearbyLinks {
  FakeLinks({this.canMakeWifi = true, this.hasBluetooth = true});

  @override
  final bool canMakeWifi;
  @override
  final bool hasBluetooth;

  OwnWifiProblem? wifiProblem;
  var status = BluetoothStatus.ready;
  final ways = <String, (BluetoothPeer, SlowWay)>{};
  void Function()? stopped;
  int? listeningFor;
  var hasWifi = false;

  @override
  Future<OwnWifi> startWifi({required void Function() onStopped}) async {
    if (wifiProblem case final problem?) throw OwnWifiException(problem);
    stopped = onStopped;
    hasWifi = true;
    return const OwnWifi(name: 'AndroidShare_4821', password: 'k7;wq2mzp4t9xvb');
  }

  @override
  Future<void> stopWifi() async => hasWifi = false;
  @override
  Future<BluetoothStatus> bluetoothStatus({bool ask = false}) async => status;
  @override
  Future<List<BluetoothPeer>> bluetoothDevices() async => [for (final (peer, _) in ways.values) peer];
  @override
  Future<void> listenBluetooth(int port) async => listeningFor = port;
  @override
  Future<int> connectBluetooth(String address) async => ways[address]!.$2.port;
  @override
  Future<void> stopBluetooth() async => listeningFor = null;
  @override
  Future<void> openBluetoothSettings() async {}
}
