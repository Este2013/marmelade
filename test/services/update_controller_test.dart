import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart';
import 'package:marmelade/data/repositories/settings_repository.dart';
import 'package:marmelade/domain/version.dart';
import 'package:marmelade/services/updates/update_controller.dart';
import 'package:marmelade/services/updates/update_download.dart';
import 'package:marmelade/services/updates/update_installer.dart';
import 'package:marmelade/services/updates/update_service.dart';

/// When the app looks for an update by itself, and what happens between
/// pressing Update and the installer taking over.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MarmeladeDatabase db;
  late SettingsRepository settings;
  late Directory support;
  late _Installer installer;
  late ProviderContainer container;
  late int checks;
  late int downloads;
  final package = utf8.encode('the new version');

  setUp(() async {
    db = MarmeladeDatabase.memory();
    settings = SettingsRepository(db);
    support = await Directory.systemTemp.createTemp('mm_ctl');
    installer = _Installer();
    checks = downloads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => support.path,
    );

    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        updateInstallerProvider.overrideWith((ref) async => installer),
        updateDownloaderProvider.overrideWithValue(
          UpdateDownloader(
            client: MockClient((_) async {
              downloads++;
              return http.Response.bytes(package, 200);
            }),
          ),
        ),
        updateServiceProvider.overrideWith(
          (ref) async => UpdateService(
            repository: 'Este2013/marmelade',
            currentVersion: '1.0.0',
            client: MockClient((_) async {
              checks++;
              return http.Response(
                jsonEncode([
                  {
                    'tag_name': 'v1.1.0',
                    'assets': [
                      {
                        'name': 'marmelade-1.1.0-windows-x64.zip',
                        'size': package.length,
                        'digest': 'sha256:${sha256.convert(package)}',
                        'browser_download_url': 'https://example.invalid/a.zip',
                      }
                    ],
                  }
                ]),
                200,
              );
            }),
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await support.delete(recursive: true);
  });

  UpdateController updates() => container.read(updateControllerProvider.notifier);
  UpdateState state() => container.read(updateControllerProvider);

  group('looking by itself', () {
    test('finds the new version, and does not ask again the same day', () async {
      expect('${await updates().checkQuietly()}', '1.1.0');
      expect(await updates().checkQuietly(), isNull);
      expect(checks, 1);
    });

    test('asks again the next day', () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      await settings.set(SettingKeys.lastUpdateCheck, yesterday.toUtc().toIso8601String());
      expect(await updates().checkQuietly(), isNotNull);
    });

    test('as the app starts, asks again after an hour, and offers a version once a day', () async {
      expect(await updates().checkQuietly(starting: true), isNotNull);
      final earlier = DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String();
      await settings.set(SettingKeys.lastUpdateCheck, earlier);
      expect(await updates().checkQuietly(starting: true), isNull);
      expect(checks, 2);

      final yesterday = DateTime.now().subtract(const Duration(days: 1)).toUtc().toIso8601String();
      await settings.set(SettingKeys.lastUpdateCheck, earlier);
      await settings.set(SettingKeys.offeredVersion, '1.1.0 $yesterday');
      expect(await updates().checkQuietly(starting: true), isNotNull);
    });

    test('does not ask at all when switched off', () async {
      await settings.set(SettingKeys.checkForUpdates, false);
      expect(await updates().checkQuietly(), isNull);
      expect(checks, 0);
    });

    test('says nothing about a skipped version, which can still be asked for', () async {
      await updates().check();
      await updates().skip();
      await settings.remove(SettingKeys.lastUpdateCheck);
      expect(await updates().checkQuietly(), isNull);

      await updates().check();
      expect(state().available, isNotNull);
    });
  });

  test('looks again when betas are switched on during a check', () async {
    final checking = updates().check();
    await container.read(updateServiceProvider.future);
    final saved = container.read(updateChannelProvider.notifier).set(true);
    await Future.wait([checking, saved]);
    expect(checks, 2);
    expect(state().phase, UpdatePhase.idle);
  });

  group('updating', () {
    setUp(() => updates().check());

    test('downloads, prepares, and waits for the word', () async {
      await updates().download();
      expect(state().phase, UpdatePhase.ready);
      expect(installer.prepared, package);
      expect(installer.installs, 0);

      await updates().install();
      expect(installer.installs, 1);
    });

    test('where the system asks, goes straight on, and can be tried again', () async {
      installer
        ..closesApp = false
        ..outcome = InstallOutcome.needsPermission;
      await updates().download();
      expect(installer.installs, 1);
      expect(state().phase, UpdatePhase.ready);
      expect(state().problem, contains('Allow Marmelade'));

      installer.outcome = InstallOutcome.handedOver;
      await updates().install();
      expect(installer.installs, 2);
      expect(state().problem, isNull);
      expect(downloads, 1);
    });

    test('a copy that cannot be replaced says why, before downloading', () async {
      installer.reason = 'It is in use.';
      await updates().download();
      expect(state().phase, UpdatePhase.idle);
      expect(state().problem, 'It is in use.');
      expect(downloads, 0);
    });

    test('a new version that does not work is not installed', () async {
      installer.fault = const UpdateException('It does not start.');
      await updates().download();
      expect(state().phase, UpdatePhase.idle);
      expect(state().problem, 'It does not start.');
      await updates().install();
      expect(installer.installs, 0);
    });
  });
}

class _Installer implements UpdateInstaller {
  String? reason;
  UpdateException? fault;
  List<int>? prepared;
  var outcome = InstallOutcome.handedOver;
  var installs = 0;

  @override
  bool closesApp = true;

  @override
  Future<String?> blocker(int downloadSize) async => reason;

  @override
  Future<void> prepare(File package, AppVersion version) async {
    if (fault case final fault?) throw fault;
    prepared = await package.readAsBytes();
  }

  @override
  Future<InstallOutcome> install() async {
    installs++;
    return outcome;
  }
}
