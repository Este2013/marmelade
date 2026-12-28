import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marmelade/services/updates/update_download.dart';
import 'package:marmelade/services/updates/update_service.dart';
import 'package:path/path.dart' as p;

/// The rule here: a file that is not exactly what was published never comes
/// back, and never stays on the disk.
void main() {
  late Directory folder;
  final published = List.generate(5000, (i) => i % 251);

  setUp(() async => folder = await Directory.systemTemp.createTemp('mm_dl'));
  tearDown(() => folder.delete(recursive: true));

  UpdateAsset assetFor(List<int> bytes) => UpdateAsset(
        name: 'marmelade-1.1.0-windows-x64.zip',
        url: Uri.parse('https://example.invalid/a.zip'),
        size: bytes.length,
        sha256: '${sha256.convert(bytes)}',
      );

  UpdateDownloader serving(List<int> bytes, {int status = 200, void Function()? onRequest}) =>
      UpdateDownloader(
        client: MockClient.streaming((request, _) async {
          onRequest?.call();
          return http.StreamedResponse(
            Stream.fromIterable([
              for (var i = 0; i < bytes.length; i += 1000)
                bytes.sublist(i, i + 1000 > bytes.length ? bytes.length : i + 1000),
            ]),
            status,
          );
        }),
      );

  Future<void> leavesNothing() async =>
      expect(await folder.list().toList(), isEmpty);

  test('the published file is kept, and progress reaches the end', () async {
    final progress = <double>[];
    final file = await serving(published)
        .fetch(assetFor(published), folder, onProgress: progress.add);

    expect(await file.readAsBytes(), published);
    expect(progress, [0.2, 0.4, 0.6, 0.8, 1.0]);
    expect(await folder.list().length, 1);
  });

  test('a file with one byte changed is thrown away', () async {
    final changed = [...published]..[2500] ^= 1;
    await expectLater(
      serving(changed).fetch(assetFor(published), folder),
      throwsA(isA<UpdateException>()),
    );
    await leavesNothing();
  });

  test('a file cut short is thrown away', () async {
    await expectLater(
      serving(published.sublist(0, 3000)).fetch(assetFor(published), folder),
      throwsA(isA<UpdateException>()),
    );
    await leavesNothing();
  });

  test('a file longer than published is thrown away', () async {
    await expectLater(
      serving([...published, 1]).fetch(assetFor(published), folder),
      throwsA(isA<UpdateException>()),
    );
    await leavesNothing();
  });

  test('a refusal says so', () async {
    await expectLater(
      serving(const [], status: 404).fetch(assetFor(published), folder),
      throwsA(isA<UpdateException>()
          .having((e) => e.message, 'message', contains('404'))),
    );
    await leavesNothing();
  });

  test('stopping it leaves nothing behind', () async {
    var chunks = 0;
    await expectLater(
      serving(published).fetch(assetFor(published), folder,
          onProgress: (_) => chunks++, isCancelled: () => chunks >= 2),
      throwsA(isA<UpdateCancelled>()),
    );
    await leavesNothing();
  });

  test('a finished download is used again, a spoiled one is not', () async {
    var requests = 0;
    final downloader = serving(published, onRequest: () => requests++);
    final file = await downloader.fetch(assetFor(published), folder);
    await downloader.fetch(assetFor(published), folder);
    expect(requests, 1);

    await file.writeAsBytes([1, 2, 3]);
    final again = await downloader.fetch(assetFor(published), folder);
    expect(requests, 2);
    expect(await again.readAsBytes(), published);
    expect(p.basename(again.path), 'marmelade-1.1.0-windows-x64.zip');
  });
}
