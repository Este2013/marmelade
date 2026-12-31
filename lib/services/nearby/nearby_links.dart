import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// A Wi-Fi network this device made for another one to join.
class OwnWifi {
  const OwnWifi({required this.name, required this.password});

  final String name;
  final String password;

  /// What a phone's camera reads as "join this network".
  String get code {
    String plain(String text) => text.replaceAllMapped(RegExp(r'[\\;,:"]'), (m) => '\\${m[0]}');
    return password.isEmpty ? 'WIFI:T:nopass;S:${plain(name)};;' : 'WIFI:T:WPA;S:${plain(name)};P:${plain(password)};;';
  }
}

enum BluetoothStatus {
  /// This device has none, or the app cannot use it.
  unsupported,
  off,

  /// The person did not let the app use it.
  denied,
  ready,
}

/// A computer or a phone that was paired in the Bluetooth settings.
class BluetoothPeer {
  const BluetoothPeer({required this.address, required this.name, this.isPhone = false});

  final String address;
  final String name;
  final bool isPhone;
}

/// Why this device could not make a network of its own.
enum OwnWifiProblem {
  denied,

  /// Up to Android 12, location has to be on for it.
  locationOff,
  failed,
}

class OwnWifiException implements Exception {
  const OwnWifiException(this.problem, [this.detail]);

  final OwnWifiProblem problem;
  final String? detail;

  @override
  String toString() => 'OwnWifiException(${problem.name}${detail == null ? '' : ': $detail'})';
}

/// Ways to a device that is on no network with this one.
///
/// Bluetooth is made to look like the network: [connectBluetooth] gives a port on
/// this device that leads to the server of the other one, so pairing, encryption
/// and everything said over it are what they are on Wi-Fi.
abstract interface class NearbyLinks {
  factory NearbyLinks.ofThisDevice() => Platform.isAndroid
      ? _AndroidLinks()
      : Platform.isWindows
          ? _WindowsLinks()
          : const _NoLinks();

  /// Whether this device can make a Wi-Fi network of its own.
  bool get canMakeWifi;

  /// Throws an [OwnWifiException]. [onStopped] is called when it ends by itself.
  Future<OwnWifi> startWifi({required void Function() onStopped});
  Future<void> stopWifi();

  bool get hasBluetooth;

  /// With [ask], the person is asked to allow it where that takes asking.
  Future<BluetoothStatus> bluetoothStatus({bool ask = false});
  Future<List<BluetoothPeer>> bluetoothDevices();

  /// Lets paired devices reach the server that listens on [port] here.
  Future<void> listenBluetooth(int port);
  Future<int> connectBluetooth(String address);
  Future<void> stopBluetooth();
  Future<void> openBluetoothSettings();
}

final nearbyLinksProvider = Provider<NearbyLinks>((ref) => NearbyLinks.ofThisDevice());

class _NoLinks implements NearbyLinks {
  const _NoLinks();

  @override
  bool get canMakeWifi => false;
  @override
  Future<OwnWifi> startWifi({required void Function() onStopped}) =>
      throw const OwnWifiException(OwnWifiProblem.failed);
  @override
  Future<void> stopWifi() async {}
  @override
  bool get hasBluetooth => false;
  @override
  Future<BluetoothStatus> bluetoothStatus({bool ask = false}) async => BluetoothStatus.unsupported;
  @override
  Future<List<BluetoothPeer>> bluetoothDevices() async => const [];
  @override
  Future<void> listenBluetooth(int port) async {}
  @override
  Future<int> connectBluetooth(String address) => throw UnsupportedError('no Bluetooth');
  @override
  Future<void> stopBluetooth() async {}
  @override
  Future<void> openBluetoothSettings() async {}
}

/// `NearbyLinks.kt`.
class _AndroidLinks implements NearbyLinks {
  static const _channel = MethodChannel('marmelade/links');

  @override
  bool get canMakeWifi => true;

  @override
  Future<OwnWifi> startWifi({required void Function() onStopped}) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'wifiStopped') onStopped();
    });
    try {
      final made = await _channel.invokeMapMethod<String, String>('startWifi');
      return OwnWifi(name: made!['name']!, password: made['password']!);
    } on PlatformException catch (error) {
      throw OwnWifiException(
        OwnWifiProblem.values.where((p) => p.name == error.code).firstOrNull ?? OwnWifiProblem.failed,
        error.message,
      );
    }
  }

  @override
  Future<void> stopWifi() => _channel.invokeMethod('stopWifi');

  @override
  bool get hasBluetooth => true;

  @override
  Future<BluetoothStatus> bluetoothStatus({bool ask = false}) async {
    final said = await _channel.invokeMethod<String>('bluetoothStatus', ask);
    return BluetoothStatus.values.where((s) => s.name == said).firstOrNull ?? BluetoothStatus.unsupported;
  }

  @override
  Future<List<BluetoothPeer>> bluetoothDevices() async => [
        for (final device in await _channel.invokeListMethod<Map<Object?, Object?>>('bluetoothDevices') ?? const [])
          BluetoothPeer(
            address: '${device['address']}',
            name: '${device['name']}',
            isPhone: device['kind'] == 'phone',
          ),
      ];

  @override
  Future<void> listenBluetooth(int port) => _channel.invokeMethod('listenBluetooth', port);

  @override
  Future<int> connectBluetooth(String address) async =>
      (await _channel.invokeMethod<int>('connectBluetooth', address))!;

  @override
  Future<void> stopBluetooth() => _channel.invokeMethod('stopBluetooth');

  @override
  Future<void> openBluetoothSettings() => _channel.invokeMethod('openBluetoothSettings');
}

/// `bluetooth_link.cpp`. Windows can wait for the radio, so none of it is called
/// on the thread that draws.
class _WindowsLinks implements NearbyLinks {
  @override
  bool get canMakeWifi => false;
  @override
  Future<OwnWifi> startWifi({required void Function() onStopped}) =>
      throw const OwnWifiException(OwnWifiProblem.failed);
  @override
  Future<void> stopWifi() async {}

  @override
  bool get hasBluetooth => true;

  @override
  Future<BluetoothStatus> bluetoothStatus({bool ask = false}) => Isolate.run(() {
        final ready = DynamicLibrary.executable().lookupFunction<Int32 Function(), int Function()>('MarmeladeBluetoothReady');
        return ready() == 0 ? BluetoothStatus.off : BluetoothStatus.ready;
      });

  @override
  Future<List<BluetoothPeer>> bluetoothDevices() async => readDevices(await Isolate.run(() {
        final list = DynamicLibrary.executable().lookupFunction<Int32 Function(Pointer<Uint8>, Int32),
            int Function(Pointer<Uint8>, int)>('MarmeladeBluetoothDevices');
        const size = 64 * 1024;
        return using((arena) {
          final out = arena<Uint8>(size);
          final length = list(out, size);
          return length > size ? '' : utf8.decode(out.asTypedList(length), allowMalformed: true);
        });
      }));

  /// A line for each: address, kind and name, with tabs in between.
  static List<BluetoothPeer> readDevices(String lines) => [
        for (final line in lines.split('\n'))
          if (line.split('\t') case [final address, final kind, final name])
            BluetoothPeer(address: address, name: name.isEmpty ? address : name, isPhone: kind == 'phone'),
      ];

  @override
  Future<void> listenBluetooth(int port) async {
    final error = await Isolate.run(() => DynamicLibrary.executable()
        .lookupFunction<Int32 Function(Int32), int Function(int)>('MarmeladeBluetoothListen')(port));
    if (error != 0) throw WindowsBluetoothException(error);
  }

  @override
  Future<int> connectBluetooth(String address) async {
    final port = await Isolate.run(() {
      final connect = DynamicLibrary.executable()
          .lookupFunction<Int32 Function(Pointer<Utf8>), int Function(Pointer<Utf8>)>('MarmeladeBluetoothConnect');
      return using((arena) => connect(address.toNativeUtf8(allocator: arena)));
    });
    if (port <= 0) throw WindowsBluetoothException(-port);
    return port;
  }

  @override
  Future<void> stopBluetooth() => Isolate.run(
        () => DynamicLibrary.executable().lookupFunction<Void Function(), void Function()>('MarmeladeBluetoothStop')(),
      );

  @override
  Future<void> openBluetoothSettings() => launchUrl(Uri.parse('ms-settings:bluetooth'));
}

/// The code Windows gave for what went wrong.
class WindowsBluetoothException implements Exception {
  const WindowsBluetoothException(this.code);

  final int code;

  @override
  String toString() => 'WindowsBluetoothException($code)';
}
