import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../../l10n/tr.dart';
import '../../services/nearby/nearby_links.dart';
import '../../services/nearby/nearby_service.dart';

/// Why this phone made no network, for somebody who can do something about it.
String describeWifiProblem(OwnWifiException error) => switch (error.problem) {
      OwnWifiProblem.denied => tr('Android has to let Marmelade do that first. You can allow it in the settings of the app.'),
      OwnWifiProblem.locationOff => tr('Android only allows it with location on. Turn it on for a moment, and try again.'),
      OwnWifiProblem.failed => tr('The phone could not make a network. If its hotspot is on, turn that off first.'),
    };

/// The ways to a device that shares no Wi-Fi with this one: a network this phone
/// makes, and Bluetooth.
class NearbyWithoutWifi extends StatelessWidget {
  const NearbyWithoutWifi({
    super.key,
    required this.state,
    required this.canMakeWifi,
    required this.hasBluetooth,
    required this.busyWith,
    required this.onWifi,
    required this.onStopWifi,
    required this.onBluetooth,
    required this.onSettings,
    required this.onPeer,
  });

  final NearbyState state;
  final bool canMakeWifi;
  final bool hasBluetooth;

  /// `wifi`, `bluetooth`, the address of a device over Bluetooth, or something
  /// else on the page.
  final String? busyWith;
  final VoidCallback onWifi;
  final VoidCallback onStopWifi;
  final VoidCallback onBluetooth;
  final VoidCallback onSettings;
  final void Function(BluetoothPeer) onPeer;

  static const _spinner =
      SizedBox(width: 24, height: 24, child: Padding(padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2)));

  @override
  Widget build(BuildContext context) {
    final free = state.isReady && busyWith == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canMakeWifi)
          if (state.wifi case final wifi?)
            OwnWifiCard(wifi, onStop: onStopWifi)
          else
            ListTile(
              leading: const Icon(Icons.wifi_tethering),
              title: Text(tr('Connect directly')),
              subtitle: Text(tr('No shared Wi-Fi? This phone makes its own, just for the two.')),
              trailing: busyWith == 'wifi' ? _spinner : null,
              enabled: free,
              onTap: onWifi,
            ),
        if (hasBluetooth) ...[
          ListTile(
            leading: const Icon(Icons.bluetooth),
            title: Text(tr('Use Bluetooth')),
            subtitle: Text(tr('Works without any Wi-Fi, but slowly: most of a minute for a song.')),
            trailing: busyWith == 'bluetooth' ? _spinner : null,
            enabled: free,
            onTap: onBluetooth,
          ),
          if (state.bluetooth case final status?) ..._bluetooth(status, free),
        ],
      ],
    );
  }

  List<Widget> _bluetooth(BluetoothStatus status, bool free) {
    const inset = EdgeInsetsDirectional.only(start: 56, end: 16);
    Widget say(String text, {bool settings = false}) => ListTile(
          contentPadding: inset,
          title: Text(text),
          trailing: settings ? TextButton(onPressed: onSettings, child: Text(tr('Settings'))) : null,
        );
    return switch (status) {
      BluetoothStatus.unsupported => [say(tr('This device has no Bluetooth.'))],
      BluetoothStatus.off => [say(tr('Bluetooth is off.'), settings: true)],
      BluetoothStatus.denied => [
          say(tr('Android has to let Marmelade do that first. You can allow it in the settings of the app.')),
        ],
      BluetoothStatus.ready => [
          for (final peer in state.peers)
            ListTile(
              key: ValueKey('bluetooth ${peer.address}'),
              contentPadding: inset,
              leading: Icon(peer.isPhone ? Icons.smartphone_outlined : Icons.computer_outlined),
              title: Text(peer.name),
              trailing: busyWith == peer.address ? _spinner : null,
              enabled: free,
              onTap: () => onPeer(peer),
            ),
          say(
            state.peers.isEmpty
                ? tr('Pair the two devices in their Bluetooth settings first.')
                : tr('Not in the list? Pair it in the Bluetooth settings first.'),
            settings: true,
          ),
        ],
    };
  }
}

/// The network this phone made, and how to join it.
class OwnWifiCard extends StatelessWidget {
  const OwnWifiCard(this.wifi, {super.key, required this.onStop});

  final OwnWifi wifi;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mono = theme.textTheme.titleMedium?.copyWith(fontFamily: 'monospace', letterSpacing: 1);
    Widget line(String label, String value) => Column(
          children: [
            Text(label, style: theme.textTheme.bodySmall),
            SelectableText(value, style: mono, textAlign: TextAlign.center),
          ],
        );
    return Card.filled(
      color: theme.colorScheme.surfaceContainerLowest,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(tr('Join this Wi-Fi with the other device'), style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(
              tr('Point the camera of a phone at the code. On a computer, pick the network and type the password.'),
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            QrCodeView(wifi.code, size: 180),
            const SizedBox(height: 16),
            line(tr('Network'), wifi.name),
            if (wifi.password.isNotEmpty) ...[const SizedBox(height: 8), line(tr('Password'), wifi.password)],
            const SizedBox(height: 12),
            Text(
              tr('Then open Nearby devices there. This network has no internet, and is gone when you close this page.'),
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            TextButton(onPressed: onStop, child: Text(tr('Stop'))),
          ],
        ),
      ),
    );
  }
}

/// A QR code, dark on light whatever the theme, since not every camera reads the
/// other way round.
class QrCodeView extends StatelessWidget {
  const QrCodeView(this.data, {super.key, required this.size});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: tr('QR code'),
        image: true,
        child: CustomPaint(size: Size.square(size), painter: _QrPainter(data)),
      );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data) : _code = QrImage(QrCode(payload: QrPayload.fromString(data)));

  final String data;
  final QrImage _code;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8)),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    // The light border is part of the code.
    final count = _code.moduleCount;
    final module = size.width / (count + 8);
    final dark = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var column = 0; column < count; column++) {
        if (_code.isDark(row, column)) {
          canvas.drawRect(Rect.fromLTWH((column + 4) * module, (row + 4) * module, module, module), dark);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}
