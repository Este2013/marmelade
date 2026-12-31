import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/services/control/mcp_adapter.dart';
import 'package:marmelade/services/updates/update_controller.dart' show updateDownloaderProvider;
import 'package:marmelade/services/updates/update_download.dart';
import 'package:marmelade/services/updates/update_service.dart';
import 'package:path/path.dart' as p;

void main() {
  const version = '0.6.0-beta.3';
  const assetName = 'marmelade_mcp-0.6.0-beta.3-windows-x64.exe';
  final published = utf8.encode('the adapter of $version');

  late Directory folder;
  late String path;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('mm adapter é');
    path = p.join(folder.path, 'marmelade_mcp.exe');
  });
  tearDown(() async {
    // Windows holds on to a program for a moment after it has run.
    for (var attempt = 1; ; attempt++) {
      try {
        await folder.delete(recursive: true);
        return;
      } on FileSystemException {
        if (attempt == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });

  test('installed versions do not take it for an update', () {
    for (final platform in UpdatePlatform.values) {
      expect(assetName.endsWith(platform.assetSuffix), isFalse);
    }
    expect(mcpAdapterAssetName(version), assetName);
  });

  group('what is beside the app', () {
    Future<McpAdapterStatus> check(Future<ProcessResult> Function() run) async {
      await File(path).writeAsString('');
      return checkMcpAdapter(path, Future.value(version), run: (exe, arguments) {
        expect((exe, arguments.single), (path, '--version'));
        return run();
      });
    }

    ProcessResult said(String output, {int code = 0}) => ProcessResult(1, code, output, '');

    test('nothing', () async {
      expect(await checkMcpAdapter(path, Future.value(version)), McpAdapterStatus.missing);
    });

    test('one for this version, or made by hand', () async {
      expect(await check(() async => said('marmelade_mcp $version\r\n')), McpAdapterStatus.ready);
      expect(await check(() async => said('marmelade_mcp source\r\n')), McpAdapterStatus.ready);
    });

    test('one for another version, or from before it could say', () async {
      expect(await check(() async => said('marmelade_mcp 0.6.0-beta.2\r\n')), McpAdapterStatus.outdated);
      expect(await check(() async => said('', code: 64)), McpAdapterStatus.outdated);
    });

    test('one that Windows does not start', () async {
      expect(await check(() async => throw ProcessException(path, const [])), McpAdapterStatus.broken);
    });
  });

  group('downloading it', () {
    final requests = <Uri>[];

    ProviderContainer containerFor({
      List<int>? served,
      List<String> files = const [assetName],
      int status = 200,
      Future<ProcessResult> Function(String, List<String>)? run,
    }) {
      requests.clear();
      final container = ProviderContainer(overrides: [
        appVersionProvider.overrideWith((ref) async => version),
        mcpAdapterPathProvider.overrideWithValue(path),
        runMcpAdapterProvider.overrideWithValue(
          run ?? (_, _) async => ProcessResult(1, 0, 'marmelade_mcp $version', ''),
        ),
        updateServiceProvider.overrideWith((ref) async => UpdateService(
              repository: 'Este2013/marmelade',
              currentVersion: version,
              client: MockClient((request) async {
                requests.add(request.url);
                return http.Response(
                  jsonEncode({
                    'assets': [
                      for (final name in files)
                        {
                          'name': name,
                          'state': 'uploaded',
                          'size': published.length,
                          'digest': 'sha256:${sha256.convert(published)}',
                          'browser_download_url': 'https://example.invalid/$name',
                        },
                    ],
                  }),
                  status,
                );
              }),
            )),
        updateDownloaderProvider.overrideWithValue(
          UpdateDownloader(client: MockClient((request) async => http.Response.bytes(served ?? published, 200))),
        ),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    Future<McpAdapterDownload> download(ProviderContainer container) async {
      await container.read(mcpAdapterDownloadProvider.notifier).download();
      return container.read(mcpAdapterDownloadProvider);
    }

    Future<List<String>> left() async => [await for (final e in folder.list()) p.basename(e.path)];

    test('takes it from the release of this very version', () async {
      final result = await download(containerFor(files: ['marmelade-$version-windows-x64.zip', assetName]));
      expect(result.problem, isNull);
      expect(result.done, isTrue);
      expect(requests.single.path, '/repos/Este2013/marmelade/releases/tags/v$version');
      expect(await File(path).readAsBytes(), published);
      expect(await left(), ['marmelade_mcp.exe'], reason: 'nothing else is left behind');
    });

    test('replaces an old one', () async {
      await File(path).writeAsString('old');
      expect((await download(containerFor())).done, isTrue);
      expect(await File(path).readAsBytes(), published);
      expect(await left(), ['marmelade_mcp.exe']);
    });

    test('a file that is not the published one never gets there', () async {
      await File(path).writeAsString('old');
      final result = await download(containerFor(served: [...published]..[3] ^= 1));
      expect(result.problem, contains('does not match'));
      expect(await File(path).readAsString(), 'old');
      expect(await left(), ['marmelade_mcp.exe']);
    });

    test('a version without the file, or without a release, says so', () async {
      for (final container in [containerFor(files: const []), containerFor(status: 404)]) {
        expect((await download(container)).problem, contains(version));
        expect(await left(), isEmpty);
      }
      expect((await download(containerFor(status: 403))).problem, contains('403'));
    });

    test('one that does not run here is not called done', () async {
      final result = await download(containerFor(run: (exe, _) => throw ProcessException(exe, const [])));
      expect(result.done, isFalse);
      expect(result.problem, contains('antivirus'));
    });

    test('leaves alone what the updater keeps in the same folder', () async {
      final kept = await File(p.join(folder.path, '.marmelade_update', 'run', 'a.dll')).create(recursive: true);
      expect((await download(containerFor())).done, isTrue);
      expect(await kept.exists(), isTrue);
    });
  });

  test('one that an AI app has running is replaced all the same', () async {
    final system32 = p.join(Platform.environment['SystemRoot']!, 'System32');
    // Says something, then waits for more on its input, as the adapter does.
    await File(p.join(system32, 'cmd.exe')).copy(path);
    final running = await Process.start(path, const ['/q', '/k', 'echo up']);
    addTearDown(() async {
      running.kill();
      await running.exitCode;
    });
    await running.stdout.first;
    await expectLater(File(path).writeAsString('over it'), throwsA(isA<FileSystemException>()),
        reason: 'or this test proves nothing');

    final work = await Directory(p.join(folder.path, 'work')).create();
    final download = await File(p.join(work.path, 'new.exe')).writeAsString('new');
    await placeMcpAdapter(download, path);
    expect(await File(path).readAsString(), 'new');
  }, testOn: 'windows');
}
