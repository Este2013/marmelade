import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' as crypto;

/// What this installation proves itself with, made once and kept.
///
/// No authority signs it. Two devices learn each other's [fingerprint] when
/// they are paired, and a connection to anything else is refused from then on.
class DeviceCertificate {
  const DeviceCertificate({required this.certificate, required this.privateKey});

  final String certificate;
  final String privateKey;

  static Future<DeviceCertificate> create() => Isolate.run(() {
        while (true) {
          final made = _make();
          try {
            made.context;
            return made;
          } on TlsException {
            // A key that starts with a zero byte, one in 256, is written a byte
            // short and does not read back. The next one will do.
          }
        }
      });

  static DeviceCertificate _make() {
    final pair = CryptoUtils.generateEcKeyPair();
    final key = pair.privateKey as ECPrivateKey;
    final request = X509Utils.generateEccCsrPem({'CN': 'Marmelade'}, key, pair.publicKey as ECPublicKey);
    return DeviceCertificate(
      certificate: X509Utils.generateSelfSignedCertificate(key, request, 36500),
      privateKey: CryptoUtils.encodeEcPrivateKeyToPem(key),
    );
  }

  static DeviceCertificate? decode(String stored) {
    try {
      final json = jsonDecode(stored);
      if (json case {'certificate': final String certificate, 'key': final String key}) {
        return DeviceCertificate(certificate: certificate, privateKey: key);
      }
    } on FormatException {
      // Nothing stored yet.
    }
    return null;
  }

  String encode() => jsonEncode({'certificate': certificate, 'key': privateKey});

  String get fingerprint => fingerprintOf(CryptoUtils.getBytesFromPEMString(certificate));

  static String fingerprintOf(List<int> der) => crypto.sha256.convert(der).toString();

  SecurityContext get context => SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(utf8.encode(certificate))
    ..usePrivateKeyBytes(utf8.encode(privateKey));
}
