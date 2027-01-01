import 'dart:io';

import 'package:path_provider/path_provider.dart';

final RegExp _tempFilePattern = RegExp(r'^(.*\.m4a)\.[0-9]+\.(tmp|bak)$');
bool _tempCleanupDone = false;

bool _hasAudioSignature(List<int> bytes) {
  if (bytes.length >= 8 &&
      bytes[4] == 0x66 && // f
      bytes[5] == 0x74 && // t
      bytes[6] == 0x79 && // y
      bytes[7] == 0x70) {
    return true; // ISO BMFF / MP4 (ftyp)
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0x49 &&
      bytes[1] == 0x44 &&
      bytes[2] == 0x33) {
    return true; // ID3
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) {
    return true; // MPEG frame sync
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x1A &&
      bytes[1] == 0x45 &&
      bytes[2] == 0xDF &&
      bytes[3] == 0xA3) {
    return true; // EBML / WebM
  }
  return false;
}

Future<void> _cleanupTempFiles(Directory dir) async {
  try {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      final match = _tempFilePattern.firstMatch(name);
      if (match == null) continue;
      final destFile = File('${dir.path}${Platform.pathSeparator}${match.group(1)}');
      if (match.group(2) == 'bak') {
        if (await destFile.exists()) {
          try {
            await entity.delete();
          } catch (_) {}
        } else {
          try {
            await entity.rename(destFile.path);
          } catch (_) {}
        }
      } else {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  } catch (_) {}
}

Future<Directory> _ensureOfflineDir() async {
  final docsDir = await getApplicationDocumentsDirectory();
  final dir = Directory('${docsDir.path}${Platform.pathSeparator}offline_audio');
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  if (!_tempCleanupDone) {
    _tempCleanupDone = true;
    await _cleanupTempFiles(dir);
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
  if (!_hasAudioSignature(bytes)) return null;
  final destPath = await offlineFilePathFor(safeId);
  final token = DateTime.now().microsecondsSinceEpoch;
  final tmpFile = File('$destPath.$token.tmp');
  final bakFile = File('$destPath.$token.bak');
  final destFile = File(destPath);
  try {
    await tmpFile.writeAsBytes(bytes, flush: true);
    if (await destFile.exists()) {
      await destFile.rename(bakFile.path);
    }
    try {
      await tmpFile.rename(destPath);
    } catch (_) {
      if (await bakFile.exists()) {
        try {
          await bakFile.rename(destPath);
        } catch (_) {}
      }
      rethrow;
    }
    if (await bakFile.exists()) {
      try {
        await bakFile.delete();
      } catch (_) {}
    }
    return (path: destPath, sizeBytes: bytes.length);
  } catch (_) {
    try {
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
    } catch (_) {}
    return null;
  }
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
