import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicmatch/core/services/app_update_cache_io.dart';
import 'package:musicmatch/core/services/app_update_service.dart';

List<int> _buildFakeApk({int size = 200 * 1024, String comment = ''}) {
  final bodyLen = size - 22 - comment.length;
  final bytes = <int>[0x50, 0x4B, 0x03, 0x04];
  while (bytes.length < bodyLen) {
    bytes.add(0x41);
  }
  bytes.addAll(<int>[
    0x50, 0x4B, 0x05, 0x06, // EOCD signature
    0, 0, 0, 0, 0, 0, 0, 0, // disk/entries fields
    0, 0, 0, 0, 0, 0, 0, 0, // cd size/offset
    comment.length & 0xFF, (comment.length >> 8) & 0xFF,
  ]);
  if (comment.isNotEmpty) {
    bytes.addAll(comment.codeUnits);
  }
  return bytes;
}

void main() {
  test('compareSemver and isNewerVersion handle standard and prefixed versions', () {
    expect(compareSemver('1.1.0', '1.1.0'), 0);
    expect(isNewerVersion('1.1.1', '1.1.0'), isTrue);
    expect(isNewerVersion('v1.2.0', '1.1.9'), isTrue);
    expect(isNewerVersion('2.0.0', '1.9.9'), isTrue);
    expect(isNewerVersion('1.0.9', '1.1.0'), isFalse);
    expect(isNewerVersion('1.1.0+5', '1.1.0'), isFalse);
  });

  test('kAppVersion matches pubspec.yaml version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)', multiLine: true)
        .firstMatch(pubspec);
    expect(match, isNotNull);
    expect(kAppVersion, match!.group(1));
  });

  group('APK cache validation', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_apk_cache_test');
    });

    tearDown(() async {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    test('apkCacheFileName is bound to version and size', () {
      expect(apkCacheFileName('1.3.1', 0), 'musicmatch_update_1.3.1.apk');
      expect(
        apkCacheFileName('1.3.1', 12345),
        'musicmatch_update_1.3.1_12345.apk',
      );
      expect(
        apkCacheFileName('1.3.1+20', 12345),
        'musicmatch_update_1.3.1_20_12345.apk',
      );
    });

    test('accepts a complete APK-like ZIP of expected size', () async {
      final bytes = _buildFakeApk();
      final path = '${tmp.path}/ok.apk';
      await File(path).writeAsBytes(bytes);
      expect(await isValidApkFile(path, expectedSize: bytes.length), isTrue);
      expect(await isValidApkFile(path), isTrue);
      expect(await findCachedApkFile(path, expectedSize: bytes.length), path);
    });

    test('rejects a truncated file and deletes it from cache', () async {
      final bytes = _buildFakeApk();
      final truncated = bytes.sublist(0, bytes.length - 2048);
      final path = '${tmp.path}/truncated.apk';
      await File(path).writeAsBytes(truncated);
      expect(await isValidApkFile(path), isFalse);
      expect(await findCachedApkFile(path), isNull);
      expect(await File(path).exists(), isFalse);
    });

    test('rejects wrong size, wrong magic and non-ZIP content', () async {
      final bytes = _buildFakeApk();
      final sized = '${tmp.path}/sized.apk';
      await File(sized).writeAsBytes(bytes);
      expect(await isValidApkFile(sized, expectedSize: bytes.length + 1), isFalse);

      final html = '${tmp.path}/page.apk';
      await File(html).writeAsBytes(List<int>.filled(200 * 1024, 0x3C));
      expect(await isValidApkFile(html), isFalse);

      final tiny = '${tmp.path}/tiny.apk';
      await File(tiny).writeAsBytes(_buildFakeApk(size: 1024));
      expect(await isValidApkFile(tiny, expectedSize: 1024), isFalse);
    });
  });

  group('APK download (streaming + atomic commit)', () {
    late Directory tmp;
    late HttpServer server;

    setUpAll(() {
      // flutter_test может подменять HttpClient; для локального сервера нужен реальный.
      HttpOverrides.global = null;
    });

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_apk_dl_test');
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    Future<void> startServer(List<int> body, {required int contentLength}) async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.headers.contentType =
            ContentType('application', 'vnd.android.package-archive');
        req.response.headers.contentLength = contentLength;
        req.response.add(body);
        try {
          await req.response.close();
        } catch (_) {}
      });
    }

    test('commits valid file without leaving .part', () async {
      final payload = _buildFakeApk(comment: 'release');
      await startServer(payload, contentLength: payload.length);
      final dest = '${tmp.path}/update.apk';
      final received = <int>[];
      final path = await downloadApkFile(
        dio: Dio(),
        url: 'http://127.0.0.1:${server.port}/app.apk',
        destPath: dest,
        expectedSize: payload.length,
        onProgress: (r, total) => received.add(r),
      );
      expect(path, dest);
      expect(await File(dest).exists(), isTrue);
      expect(await File('$dest.part').exists(), isFalse);
      expect(await File(dest).length(), payload.length);
      expect(received, isNotEmpty);
      expect(await isValidApkFile(dest, expectedSize: payload.length), isTrue);
    });

    test('truncated stream fails and leaves no cache or .part', () async {
      final payload = _buildFakeApk();
      final truncated = payload.sublist(0, payload.length - 4096);
      await startServer(truncated, contentLength: payload.length);
      final dest = '${tmp.path}/update.apk';
      await expectLater(
        downloadApkFile(
          dio: Dio(),
          url: 'http://127.0.0.1:${server.port}/app.apk',
          destPath: dest,
          expectedSize: payload.length,
        ),
        throwsA(isA<DioException>()),
      );
      expect(await File(dest).exists(), isFalse);
      expect(await File('$dest.part').exists(), isFalse);
    });
  });
}
