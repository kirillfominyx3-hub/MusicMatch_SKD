import 'dart:io';

import 'package:dio/dio.dart';

/// Минимальный правдоподобный размер APK: отсекает пустые и обрезанные файлы.
const int kMinApkFileSize = 100 * 1024;

/// Имя файла кэша обновления, привязанное к версии и ожидаемому размеру APK.
/// Размер в имени гарантирует инвалидацию кэша, если на сервере подменили сборку.
String apkCacheFileName(String version, int expectedSize) {
  final safeVer = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
  if (expectedSize > 0) {
    return 'musicmatch_update_${safeVer}_$expectedSize.apk';
  }
  return 'musicmatch_update_$safeVer.apk';
}

/// Проверяет, что файл является целым ZIP-архивом (APK):
/// - размер не меньше минимума и (если известен) совпадает с ожидаемым;
/// - начинается с локального заголовка ZIP (PK\x03\x04);
/// - содержит корректную запись End Of Central Directory в самом конце файла.
/// Обрезанный при обрыве загрузки APK не имеет EOCD в конце и будет отбракован.
Future<bool> isValidApkFile(String path, {int? expectedSize}) async {
  try {
    final file = File(path);
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length < kMinApkFileSize) return false;
    if (expectedSize != null && expectedSize > 0 && length != expectedSize) {
      return false;
    }

    final raf = await file.open();
    try {
      final head = await raf.read(4);
      if (head.length < 4 ||
          head[0] != 0x50 ||
          head[1] != 0x4B ||
          head[2] != 0x03 ||
          head[3] != 0x04) {
        return false;
      }

      const eocdSize = 22;
      const maxComment = 65535;
      const maxTail = eocdSize + maxComment;
      final tailLen = length < maxTail ? length : maxTail;
      await raf.setPosition(length - tailLen);
      final tail = await raf.read(tailLen);
      for (var i = tail.length - eocdSize; i >= 0; i--) {
        if (tail[i] == 0x50 &&
            tail[i + 1] == 0x4B &&
            tail[i + 2] == 0x05 &&
            tail[i + 3] == 0x06) {
          final commentLen = tail[i + 20] | (tail[i + 21] << 8);
          if (i + eocdSize + commentLen == tail.length) {
            return true;
          }
        }
      }
      return false;
    } finally {
      await raf.close();
    }
  } catch (_) {
    return false;
  }
}

/// Возвращает путь к файлу, только если он прошёл проверку целостности.
/// Битый файл удаляется, чтобы его нельзя было «установить» повторно.
Future<String?> findCachedApkFile(String path, {int? expectedSize}) async {
  final valid = await isValidApkFile(path, expectedSize: expectedSize);
  if (valid) return path;
  await deleteApkFile(path);
  return null;
}

/// Удаляет файл APK и незавершённую загрузку `<path>.part`.
Future<void> deleteApkFile(String path) async {
  for (final p in [path, '$path.part']) {
    try {
      final file = File(p);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// Удаляет устаревшие кэши обновлений (другие версии/размеры), кроме [keepFileName].
Future<void> pruneOldUpdateCaches(String dirPath, String keepFileName) async {
  try {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      if (!name.startsWith('musicmatch_update_')) continue;
      if (!name.endsWith('.apk') && !name.endsWith('.part')) continue;
      if (name == keepFileName || name == '$keepFileName.part') continue;
      try {
        await entity.delete();
      } catch (_) {}
    }
  } catch (_) {}
}

/// Скачивает APK во временный `<destPath>.part`, проверяет размер и целостность
/// и только потом атомарно переименовывает в [destPath].
/// При любом обрыве/ошибке/отмене частичный файл удаляется.
Future<String> downloadApkFile({
  required Dio dio,
  required String url,
  required String destPath,
  int expectedSize = 0,
  CancelToken? cancelToken,
  void Function(int received, int total)? onProgress,
}) async {
  final partFile = File('$destPath.part');
  try {
    if (await partFile.exists()) await partFile.delete();
  } catch (_) {}

  Response<ResponseBody> response;
  try {
    response = await dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: true,
        maxRedirects: 8,
        receiveTimeout: const Duration(minutes: 5),
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
        headers: const {
          'Accept':
              'application/vnd.android.package-archive, application/octet-stream, */*',
        },
      ),
      cancelToken: cancelToken,
    );
  } catch (_) {
    try {
      if (await partFile.exists()) await partFile.delete();
    } catch (_) {}
    rethrow;
  }

  final body = response.data;
  final requestOptions = response.requestOptions;
  if (body == null) {
    throw DioException(
      requestOptions: requestOptions,
      type: DioExceptionType.badResponse,
      error: 'Сервер вернул пустой ответ вместо APK',
    );
  }

  final contentType =
      (response.headers.value(Headers.contentTypeHeader) ?? '').toLowerCase();
  if (contentType.contains('text/html')) {
    throw DioException(
      requestOptions: requestOptions,
      type: DioExceptionType.badResponse,
      error: 'Сервер вернул HTML-страницу вместо APK',
    );
  }

  final contentLength =
      int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '') ??
          -1;
  final encoding =
      (response.headers.value(Headers.contentEncodingHeader) ?? '')
          .toLowerCase();
  final isCompressed = encoding.isNotEmpty && encoding != 'identity';
  final total = expectedSize > 0
      ? expectedSize
      : (contentLength > 0 ? contentLength : 0);

  var received = 0;
  final sink = partFile.openWrite(mode: FileMode.writeOnly);
  try {
    await for (final chunk in body.stream) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: requestOptions,
          type: DioExceptionType.cancel,
        );
      }
      sink.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }
    await sink.flush();
    await sink.close();
  } on DioException {
    try {
      await sink.close();
    } catch (_) {}
    try {
      if (await partFile.exists()) await partFile.delete();
    } catch (_) {}
    rethrow;
  } catch (e) {
    try {
      await sink.close();
    } catch (_) {}
    try {
      if (await partFile.exists()) await partFile.delete();
    } catch (_) {}
    throw DioException(
      requestOptions: requestOptions,
      type: DioExceptionType.unknown,
      error: e,
    );
  }

  if (cancelToken?.isCancelled ?? false) {
    await deleteApkFile(partFile.path);
    throw DioException(
      requestOptions: requestOptions,
      type: DioExceptionType.cancel,
    );
  }

  // Обрыв потока с «успешным» завершением: объём не совпал с Content-Length.
  if (!isCompressed && contentLength > 0 && received != contentLength) {
    await deleteApkFile(partFile.path);
    throw DioException(
      requestOptions: requestOptions,
      type: DioExceptionType.badResponse,
      error: 'Загрузка прервана: получено $received из $contentLength байт',
    );
  }

  final verifySize = expectedSize > 0
      ? expectedSize
      : (!isCompressed && contentLength > 0 ? contentLength : null);
  final valid = await isValidApkFile(partFile.path, expectedSize: verifySize);
  if (!valid) {
    await deleteApkFile(partFile.path);
    throw DioException(
      requestOptions: requestOptions,
      type: DioExceptionType.badResponse,
      error: 'Скачанный файл обновления повреждён',
    );
  }

  final dest = File(destPath);
  try {
    if (await dest.exists()) await dest.delete();
  } catch (_) {}
  await partFile.rename(destPath);
  return destPath;
}
