import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<Directory> _ensureOfflineDir() async {
  final docsDir = await getApplicationDocumentsDirectory();
  final dir = Directory('${docsDir.path}${Platform.pathSeparator}offline_audio');
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}

Future<String> offlineFilePathFor(String safeId) async {
  final dir = await _ensureOfflineDir();
  return '${dir.path}${Platform.pathSeparator}$safeId.m4a';
}

Future<({String path, int sizeBytes})?> writeOfflineAudioBytes(
  String safeId,
  List<int> bytes,
) async {
  if (bytes.length < 10000) return null;
  final destPath = await offlineFilePathFor(safeId);
  final tmpFile = File('$destPath.tmp');
  await tmpFile.writeAsBytes(bytes, flush: true);
  final destFile = File(destPath);
  if (await destFile.exists()) {
    await destFile.delete();
  }
  await tmpFile.rename(destPath);
  return (path: destPath, sizeBytes: bytes.length);
}

bool offlineFileExistsSync(String path) {
  if (path.isEmpty) return false;
  try {
    final f = File(path);
    return f.existsSync() && f.lengthSync() > 10000;
  } catch (_) {
    return false;
  }
}

Future<void> deleteOfflineFile(String path) async {
  if (path.isEmpty) return;
  try {
    final f = File(path);
    if (await f.exists()) {
      await f.delete();
    }
  } catch (_) {}
}

Future<void> clearOfflineDirectory() async {
  try {
    final dir = await _ensureOfflineDir();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  } catch (_) {}
}
