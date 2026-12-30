Future<String> offlineFilePathFor(String safeId) async => '';

Future<({String path, int sizeBytes})?> writeOfflineAudioBytes(
  String safeId,
  List<int> bytes,
) async =>
    null;

bool offlineFileExistsSync(String path) => false;

Future<void> deleteOfflineFile(String path) async {}

Future<void> clearOfflineDirectory() async {}
