typedef PortalRestoreHandler = void Function(String rawJson);

class BackupPortalServer {
  bool get isSupported => false;
  bool get isRunning => false;
  String get url => '';
  String get token => '';

  Future<bool> start({
    required Future<String> Function() onDownloadJson,
    required PortalRestoreHandler onUploadJson,
  }) async {
    return false;
  }

  Future<void> stop() async {}
}

Future<String> writeBackupToAppStorage(String fileName, String json) async {
  throw UnsupportedError('Local file export is unavailable on Web.');
}
