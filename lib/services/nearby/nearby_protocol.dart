import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

/// What the two devices say to each other, beside what they send.
abstract final class NearbyProtocol {
  /// Goes up when a version could not talk to the ones before it.
  static const version = 1;

  /// Where a device listens unless something else is there already, and where
  /// it is looked for.
  static const port = 47831;
  static const versionHeader = 'x-marmelade-nearby';
  static const deviceHeader = 'x-marmelade-device';

  /// Which visit of a device a request belongs to, with `;slow` over Bluetooth.
  static const visitHeader = 'x-marmelade-visit';

  /// How long nothing at all may arrive before a connection counts as lost.
  static const silence = Duration(seconds: 20);

  /// The same over Bluetooth. What is sent there can wait in line for a while
  /// before it leaves, and reaching a device takes seconds.
  static const slowSilence = Duration(minutes: 2);
}

/// Why something could not be done, for the screen to say in words.
enum NearbyProblem {
  /// Nobody answers there.
  unreachable,

  /// Somebody answers and is not who they were.
  notTheSame,

  /// The other device does not know this one any more.
  notPaired,

  /// The codes were not confirmed, or not in time.
  declined,

  /// Another transfer is running there.
  busy,

  /// The other device has no folder to put music in.
  noFolder,
  otherVersion,

  /// No room left on the device that receives.
  full,
  cancelled,

  /// Somebody at the other device ended the connection.
  stopped,
  other,
}

class NearbyException implements Exception {
  const NearbyException(this.problem, [this.detail]);

  final NearbyProblem problem;
  final String? detail;

  @override
  String toString() => 'NearbyException(${problem.name}${detail == null ? '' : ': $detail'})';
}

/// Whether an error is a disk with no room left, on Linux and on Windows.
bool isDiskFull(Object error) =>
    error is FileSystemException && const {28, 112, 39}.contains(error.osError?.errorCode);

/// Reads at most [most] bytes, so nobody can fill the memory from outside.
Future<List<int>> readBytes(Stream<List<int>> stream, {required int most}) async {
  final out = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    out.add(chunk);
    if (out.length > most) throw const FormatException('too long');
  }
  return out.takeBytes();
}

Future<Map<String, Object?>> readJson(Stream<List<int>> stream, {int most = 64 * 1024}) async {
  final decoded = jsonDecode(utf8.decode(await readBytes(stream, most: most)));
  if (decoded is! Map<String, Object?>) throw const FormatException('not an object');
  return decoded;
}
