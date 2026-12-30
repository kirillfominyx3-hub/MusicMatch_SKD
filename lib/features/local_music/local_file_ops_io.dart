import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';

const _supportedAudioExts = {
  'mp3',
  'm4a',
  'wav',
  'flac',
  'ogg',
  'aac',
  'opus',
};

Future<List<({String id, String fileName, String storedPath, String extension, int sizeBytes})>>
    extractAudioFromZipToAppStorage({
  required String zipPath,
  required String idPrefix,
}) async {
  final src = File(zipPath);
  if (!await src.exists()) return const [];

  final docsDir = await getApplicationDocumentsDirectory();
  final musicDir =
      Directory('${docsDir.path}${Platform.pathSeparator}musicmatch_local_tracks');
  if (!await musicDir.exists()) {
    await musicDir.create(recursive: true);
  }

  final results =
      <({String id, String fileName, String storedPath, String extension, int sizeBytes})>[];
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    var idx = 0;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final rawName = file.name.replaceAll('\\', '/');
      if (rawName.contains('__MACOSX') || rawName.endsWith('/')) continue;
      final baseName = rawName.split('/').last.trim();
      if (baseName.isEmpty || baseName.startsWith('.')) continue;

      final dotIdx = baseName.lastIndexOf('.');
      if (dotIdx <= 0 || dotIdx == baseName.length - 1) continue;
      final ext = baseName.substring(dotIdx + 1).toLowerCase();
      if (!_supportedAudioExts.contains(ext)) continue;

      final id = '${idPrefix}_z$idx';
      idx++;
      final destPath = '${musicDir.path}${Platform.pathSeparator}$id.$ext';
      final output = OutputFileStream(destPath);
      try {
        file.writeContent(output);
      } finally {
        await output.close();
      }
      final outFile = File(destPath);
      if (!await outFile.exists()) continue;
      final stat = await outFile.stat();
      if (stat.size < 1024) {
        await outFile.delete();
        continue;
      }
      results.add((
        id: id,
        fileName: baseName,
        storedPath: destPath,
        extension: ext.toUpperCase(),
        sizeBytes: stat.size,
      ));
    }
  } finally {
    await input.close();
  }
  return results;
}

Future<({String storedPath, int sizeBytes})?> copyAudioToAppStorage({
  required String sourcePath,
  required String trackId,
  required String extension,
}) async {
  final src = File(sourcePath);
  if (!await src.exists()) return null;

  final docsDir = await getApplicationDocumentsDirectory();
  final musicDir = Directory('${docsDir.path}${Platform.pathSeparator}musicmatch_local_tracks');
  if (!await musicDir.exists()) {
    await musicDir.create(recursive: true);
  }

  final cleanExt = extension.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
  final ext = cleanExt.isEmpty ? 'mp3' : cleanExt;
  final destPath = '${musicDir.path}${Platform.pathSeparator}$trackId.$ext';
  final copied = await src.copy(destPath);
  final stat = await copied.stat();
  return (storedPath: copied.path, sizeBytes: stat.size);
}

Future<bool> localFileExists(String path) async {
  if (path.isEmpty) return false;
  return File(path).exists();
}

Future<void> deleteLocalFile(String path) async {
  if (path.isEmpty) return;
  try {
    final f = File(path);
    if (await f.exists()) {
      await f.delete();
    }
  } catch (_) {}
}
