import 'dart:io';

import 'package:flutter/services.dart';

import '../../domain/version.dart';

/// What came of asking the platform to install an update.
enum InstallOutcome {
  /// The platform has taken over, and will replace this app.
  handedOver,

  /// Android wants the person to allow this app to install apps first. Its
  /// settings page for that is open.
  needsPermission,
}

/// Puts a downloaded update in place of the running app.
abstract interface class UpdateInstaller {
  /// Why this copy of the app cannot replace itself, or null when it can.
  Future<String?> blocker(int downloadSize);

  /// Gets the checked download ready. Touches nothing that is installed.
  Future<void> prepare(File package, AppVersion version);

  /// Whether [install] closes the app, so that the person should be asked for
  /// the moment.
  bool get closesApp;

  /// Installs what [prepare] made ready.
  Future<InstallOutcome> install();
}

/// Hands the package to Android's own installer.
///
/// Android asks the person, checks that the update is signed with the same key
/// as the installed app, and keeps the app's data. It refuses the update
/// otherwise, and the installed app is left alone.
class AndroidUpdateInstaller implements UpdateInstaller {
  static const _channel = MethodChannel('marmelade/updates');

  File? _package;

  @override
  Future<String?> blocker(int downloadSize) async => null;

  @override
  bool get closesApp => false;

  @override
  Future<void> prepare(File package, AppVersion version) async {
    _package = package;
  }

  @override
  Future<InstallOutcome> install() async {
    final started = await _channel
        .invokeMethod<bool>('install', {'path': _package!.path});
    return started ?? false
        ? InstallOutcome.handedOver
        : InstallOutcome.needsPermission;
  }
}
