import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'web_actions_types.dart';

const MethodChannel _androidDownloadsChannel = MethodChannel('musicmatch/downloads');

String _inferMimeType(String filename) {
  final lower = filename.toLowerCase();
  if (lower.endsWith('.m4a') || lower.endsWith('.mp4')) return 'audio/mp4';
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.pdf')) return 'application/pdf';
  return 'application/octet-stream';
}

String _sanitizeFilename(String raw) {
  var safe = raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  if (safe.isEmpty) safe = 'track.m4a';
  if (safe.length <= 120) return safe;
  final dot = safe.lastIndexOf('.');
  if (dot > 0 && safe.length - dot <= 10) {
    final ext = safe.substring(dot);
    return '${safe.substring(0, 120 - ext.length)}$ext';
  }
  return safe.substring(0, 120);
}

Future<bool> triggerFileDownload(String url, String filename) async {
  final safeName = _sanitizeFilename(filename);
  if (Platform.isAndroid) {
    final notifId = DateTime.now().millisecondsSinceEpoch & 0x7FFFFFFF;
    File? tmpFile;
    try {
      await _androidDownloadsChannel.invokeMethod('ensureNotificationPermission');
      await _androidDownloadsChannel.invokeMethod('showDownloadProgress', {
        'id': notifId,
        'title': safeName,
        'progress': 0,
        'indeterminate': true,
      });

      final tmpDir = await getTemporaryDirectory();
      tmpFile = File('${tmpDir.path}${Platform.pathSeparator}mm_dl_${DateTime.now().millisecondsSinceEpoch}_$safeName');
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
      int lastPct = -1;
      var lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
      await dio.download(
        url,
        tmpFile.path,
        onReceiveProgress: (received, total) {
          if (total <= 0) return;
          final pct = ((received * 100) / total).round().clamp(0, 99);
          final now = DateTime.now();
          if (pct != lastPct && (pct - lastPct >= 5 || now.difference(lastUpdate).inMilliseconds >= 400)) {
            lastPct = pct;
            lastUpdate = now;
            _androidDownloadsChannel.invokeMethod('showDownloadProgress', {
              'id': notifId,
              'title': safeName,
              'progress': pct,
              'indeterminate': false,
            }).catchError((_) {});
          }
        },
      );
      if (!await tmpFile.exists() || await tmpFile.length() == 0) {
        throw Exception('Empty downloaded file');
      }
      await _androidDownloadsChannel.invokeMethod<String>('saveToDownloads', {
        'id': notifId,
        'path': tmpFile.path,
        'filename': safeName,
        'mimeType': _inferMimeType(safeName),
      });
      return true;
    } catch (e) {
      await _androidDownloadsChannel.invokeMethod('showDownloadError', {
        'id': notifId,
        'title': safeName,
        'error': 'Передаём в браузер...',
      }).catchError((_) {});
      // Резервный вариант: передаём ссылку системному загрузчику / браузеру Android
      try {
        final uri = Uri.parse(url);
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        return false;
      }
    } finally {
      if (tmpFile != null) {
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
      }
    }
  }

  try {
    final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
    final savePath = '${dir.path}${Platform.pathSeparator}$safeName';
    await Dio().download(url, savePath);
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> triggerBytesDownload(Uint8List bytes, String filename) async {
  final safeName = _sanitizeFilename(filename);
  if (Platform.isAndroid) {
    final notifId = DateTime.now().millisecondsSinceEpoch & 0x7FFFFFFF;
    File? tmpFile;
    try {
      final tmpDir = await getTemporaryDirectory();
      tmpFile = File('${tmpDir.path}${Platform.pathSeparator}mm_bytes_${DateTime.now().millisecondsSinceEpoch}_$safeName');
      await tmpFile.writeAsBytes(bytes);
      await _androidDownloadsChannel.invokeMethod<String>('saveToDownloads', {
        'id': notifId,
        'path': tmpFile.path,
        'filename': safeName,
        'mimeType': _inferMimeType(safeName),
      });
      return true;
    } catch (_) {
      return false;
    } finally {
      if (tmpFile != null) {
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
      }
    }
  }

  try {
    final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
    final savePath = '${dir.path}${Platform.pathSeparator}$safeName';
    await File(savePath).writeAsBytes(bytes);
    return true;
  } catch (_) {
    return false;
  }
}

Future<PickedFileResult?> pickFileBytes({required String accept}) async {
  try {
    final isImageOnly = accept.contains('image/*') && !accept.contains('.pdf');
    final result = await FilePicker.platform.pickFiles(
      type: isImageOnly ? FileType.image : FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;
    Uint8List? bytes = file.bytes;
    if (bytes == null && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null) return null;
    final ext = (file.extension ?? '').toLowerCase();
    final mimeType = switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'pdf' => 'application/pdf',
      'mp3' => 'audio/mpeg',
      'm4a' => 'audio/mp4',
      _ => 'application/octet-stream',
    };
    return PickedFileResult(
      name: file.name,
      bytes: bytes,
      mimeType: mimeType,
    );
  } catch (_) {
    return null;
  }
}

void registerOwnerConsoleCommand(void Function(String? key) onOpen) {}
