import 'dart:io';

Future<String?> findCachedApkFile(String path) async {
  try {
    final file = File(path);
    if (await file.exists() && await file.length() > 1024 * 100) {
      return file.path;
    }
  } catch (_) {}
  return null;
}