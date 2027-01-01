import 'dart:convert';

/// A device this one has been paired with.
class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.fingerprint,
    required this.secret,
    required this.isMine,
    this.address,
  });

  final String id;
  final String name;

  /// `windows`, `android`...
  final String platform;

  /// Of its certificate. What tells it from a device that only says it is it.
  final String fingerprint;

  /// Known to the two devices only, and shown by whichever one connects.
  final String secret;

  /// Whether it belongs to the same person, as opposed to somebody they share
  /// music with. Hearts, ratings and play counts only go to one's own.
  final bool isMine;

  /// Where it was last reached, as `host:port`.
  final String? address;

  PairedDevice at(String? address, {String? name}) => PairedDevice(
        id: id,
        name: name ?? this.name,
        platform: platform,
        fingerprint: fingerprint,
        secret: secret,
        isMine: isMine,
        address: address,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'platform': platform,
        'fingerprint': fingerprint,
        'secret': secret,
        'isMine': isMine,
        'address': ?address,
      };

  static List<PairedDevice> decodeAll(String stored) {
    try {
      return [
        for (final json in jsonDecode(stored) as List)
          if (json
              case {
                'id': final String id,
                'name': final String name,
                'platform': final String platform,
                'fingerprint': final String fingerprint,
                'secret': final String secret,
                'isMine': final bool isMine,
              })
            PairedDevice(
              id: id,
              name: name,
              platform: platform,
              fingerprint: fingerprint,
              secret: secret,
              isMine: isMine,
              address: json['address'] as String?,
            ),
      ];
    } on FormatException {
      return const [];
    }
  }

  static String encodeAll(Iterable<PairedDevice> devices) => jsonEncode([for (final d in devices) d.toJson()]);
}

/// How a device introduces itself. The [fingerprint] is only what it says.
class DeviceIntro {
  const DeviceIntro({
    required this.id,
    required this.name,
    required this.platform,
    this.fingerprint = '',
    this.settles = false,
    this.edits = false,
  });

  final String id;
  final String name;
  final String platform;
  final String fingerprint;

  /// Whether somebody's other device may have it replace what they picked.
  /// Versions before 0.6.0-beta.5 cannot.
  final bool settles;

  /// Whether somebody's other device may correct and delete single songs on it.
  /// Versions before 0.6.0-beta.6 cannot.
  final bool edits;

  static DeviceIntro? fromJson(Object? json) {
    if (json case {'id': final String id, 'name': final String name, 'platform': final String platform}
        when id.isNotEmpty && id.length <= 64) {
      final clean = name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
      return DeviceIntro(
        id: id,
        name: clean.isEmpty ? id : String.fromCharCodes(clean.runes.take(40)),
        platform: platform,
        fingerprint: json['fingerprint'] is String ? json['fingerprint'] as String : '',
        settles: json['settles'] == true,
        edits: json['edits'] == true,
      );
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'platform': platform,
        'fingerprint': fingerprint,
        if (settles) 'settles': true,
        if (edits) 'edits': true,
      };
}
