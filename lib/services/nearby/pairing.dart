import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'nearby_device.dart';

/// The arithmetic of pairing, which is the one Bluetooth uses to have two people
/// compare a number.
///
/// Both devices work out the same six digits from both certificates and a random
/// number from each. Somebody in between has to show each side a certificate of
/// their own, which gives the two screens different digits. The device that was
/// asked commits to its number before it sees the other, so nobody can go
/// through numbers until the digits agree: they get one guess in a million.
abstract final class Pairing {
  static final _random = Random.secure();

  /// 32 random bytes, in hex.
  static String newNonce() =>
      [for (var i = 0; i < 32; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  static String commitmentTo(String nonce) => sha256.convert(utf8.encode('marmelade commitment $nonce')).toString();

  /// The digits to compare. [asked] carries the fingerprint of the certificate
  /// its connection really has, not the one it says it has.
  static String code({
    required DeviceIntro asking,
    required DeviceIntro asked,
    required String askingNonce,
    required String askedNonce,
  }) {
    final digest = sha256.convert(utf8.encode(jsonEncode([
      'marmelade pairing 1',
      asking.id,
      asking.fingerprint,
      asked.id,
      asked.fingerprint,
      askingNonce,
      askedNonce,
    ])));
    final number = digest.bytes.take(6).fold(0, (all, byte) => all * 256 + byte) % 1000000;
    return number.toString().padLeft(6, '0');
  }

  /// Compares without giving away how much of it was right.
  static bool same(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }
}
