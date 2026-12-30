Future<List<({String id, String fileName, String storedPath, String extension, int sizeBytes})>>
    extractAudioFromZipToAppStorage({
  required String zipPath,
  required String idPrefix,
}) async =>
    const [];

Future<({String storedPath, int sizeBytes})?> copyAudioToAppStorage({
  required String sourcePath,
  required String trackId,
  required String extension,
}) async =>
    null;

Future<bool> localFileExists(String path) async => false;

Future<void> deleteLocalFile(String path) async {}
