import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'nearby_device.dart';
import 'nearby_protocol.dart';

/// A device that can be reached now. Who it really is shows when connecting.
class FoundDevice {
  const FoundDevice(this.intro, this.host, this.port, this.lastHeard, {this.isSlow = false});

  final DeviceIntro intro;
  final String host;
  final int port;
  final DateTime lastHeard;

  /// Whether the way there is Bluetooth, and [host] and [port] only lead to it.
  final bool isSlow;
}

/// Finds the devices on this network that have the "Nearby devices" page open.
///
/// Each one calls out every few seconds and answers whoever it hears. The answer
/// goes to the caller alone, which matters: a phone may never see what is sent to
/// everybody, but it does see an answer to what it asked. One that hears the
/// other is enough for both to know.
class NearbyDiscovery {
  NearbyDiscovery({
    required this.me,
    required this.port,
    required this.onChange,
    this.listenOn = NearbyProtocol.port,
    this.every = const Duration(seconds: 3),
    this.interfaces,
  });

  final DeviceIntro me;

  /// Where this device's server is.
  final int port;
  final void Function(List<FoundDevice>) onChange;

  /// The port everybody is called on.
  final int listenOn;
  final Duration every;

  /// The addresses to call from. Looked up unless a test says.
  final Future<List<InternetAddress>> Function()? interfaces;

  final _found = <String, FoundDevice>{};
  final _callers = <String, RawDatagramSocket>{};
  RawDatagramSocket? _listener;
  Timer? _timer;
  var _stopped = false;

  Future<void> start() async {
    try {
      _listener = await RawDatagramSocket.bind(InternetAddress.anyIPv4, listenOn, reuseAddress: true);
      _listener!.listen((_) => _read(_listener!), onError: (Object _) {});
    } on SocketException {
      // Something else has the port. Calling out still works.
    }
    if (_stopped) return stop();
    await _call();
    if (!_stopped) _timer = Timer.periodic(every, (_) => unawaited(_call()));
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _listener?.close();
    for (final socket in _callers.values) {
      socket.close();
    }
    _callers.clear();
  }

  static Future<List<InternetAddress>> addresses() async => [
        for (final interface in await NetworkInterface.list(type: InternetAddressType.IPv4))
          for (final address in interface.addresses)
            if (!address.isLoopback && !address.isLinkLocal) address,
      ];

  List<int> _message(String type) => utf8.encode(jsonEncode({
        'marmelade': NearbyProtocol.version,
        'type': type,
        'port': port,
        ...me.toJson(),
      }));

  Future<void> _call() async {
    final here = await (interfaces ?? addresses)();
    if (_stopped) return;
    // A network that was left, or joined, while the page is open.
    _callers.removeWhere((address, socket) {
      final gone = !here.any((a) => a.address == address);
      if (gone) socket.close();
      return gone;
    });
    for (final address in here) {
      try {
        var socket = _callers[address.address];
        if (socket == null) {
          socket = await RawDatagramSocket.bind(address, 0);
          if (_stopped) return socket.close();
          socket.broadcastEnabled = true;
          final reader = socket;
          socket.listen((_) => _read(reader), onError: (Object _) {});
          _callers[address.address] = socket;
        }
        final message = _message('looking');
        // Both, since some routers pass on only one of them. The second is right
        // for nearly every home network.
        socket.send(message, InternetAddress('255.255.255.255'), listenOn);
        final parts = address.address.split('.')..[3] = '255';
        socket.send(message, InternetAddress(parts.join('.')), listenOn);
      } on SocketException {
        // A network that takes no such calls. There may be others.
      }
    }

    final before = _found.length;
    final old = DateTime.now().subtract(every * 4);
    _found.removeWhere((_, device) => device.lastHeard.isBefore(old));
    if (_found.length != before) _tell();
  }

  void _read(RawDatagramSocket socket) {
    final Datagram? packet;
    try {
      packet = socket.receive();
    } on SocketException {
      return;
    }
    if (packet == null || packet.data.length > 2048) return;
    try {
      final json = jsonDecode(utf8.decode(packet.data));
      final intro = DeviceIntro.fromJson(json);
      if (intro == null || intro.id == me.id) return;
      if (json case {'marmelade': NearbyProtocol.version, 'type': final String type, 'port': final int port}
          when port > 0 && port < 65536) {
        if (type == 'looking') socket.send(_message('here'), packet.address, packet.port);
        final known = _found[intro.id];
        // Stays with an address that works, where a device has several.
        final moved = known == null || known.host != packet.address.address || known.port != port;
        if (moved && known != null && DateTime.now().difference(known.lastHeard) < every * 2) return;
        _found[intro.id] = FoundDevice(intro, packet.address.address, port, DateTime.now());
        if (moved) _tell();
      }
    } on FormatException {
      // Something else that uses this port.
    }
  }

  void _tell() => onChange(_found.values.toList()..sort((a, b) => a.intro.name.compareTo(b.intro.name)));
}
