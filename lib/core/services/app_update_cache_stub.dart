import 'package:dio/dio.dart';

/// Web-заглушка: скачивание APK в кэш на Web не используется.
String apkCacheFileName(String version, int expectedSize) {
  final safeVer = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
  if (expectedSize > 0) {
    return 'musicmatch_update_${safeVer}_$expectedSize.apk';
  }
  return 'musicmatch_update_$safeVer.apk';
}

Future<bool> isValidApkFile(String path, {int? expectedSize}) async => false;

Future<String?> findCachedApkFile(String path, {int? expectedSize}) async =>
    null;

Future<void> deleteApkFile(String path) async {}

Future<void> pruneOldUpdateCaches(String dirPath, String keepFileName) async {}

Future<String> downloadApkFile({
  required Dio dio,
  required String url,
  required String destPath,
  int expectedSize = 0,
  CancelToken? cancelToken,
  void Function(int received, int total)? onProgress,
}) async {
  throw UnsupportedError('Скачивание APK в кэш недоступно на Web');
}
