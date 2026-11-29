class PickedSpreadsheetFile {
  final String fileName;
  final String csvOrTextContent;

  const PickedSpreadsheetFile({
    required this.fileName,
    required this.csvOrTextContent,
  });
}

class PickedAttachmentFile {
  final String fileName;
  final String dataUri;
  final int byteLength;

  const PickedAttachmentFile({
    required this.fileName,
    required this.dataUri,
    required this.byteLength,
  });
}

/// Web fallback stub (browser tabs are updated directly via server deploys).
class PlatformHelper {
  static const int maxAttachmentBytes = 500 * 1024;

  static String get platformName => 'web';

  static bool get supportsSelfUpdateInstaller => false;

  static Future<String> getDefaultReceiptsFolder() async => 'Downloads/Apex/Receipts/';

  static Future<String?> pickDirectory({String? initialDirectory}) async => null;

  static Future<String> saveFileToDirectory(
    String directoryPath,
    String filename,
    List<int> bytes,
  ) async =>
      filename;

  static Future<PickedAttachmentFile?> pickAttachmentFile() async {
    throw UnsupportedError('File Explorer picker is available in the desktop app.');
  }

  static Future<PickedSpreadsheetFile?> pickSpreadsheetFile() async {
    throw UnsupportedError('Spreadsheet file picker is available in the desktop app.');
  }

  static Future<String> writeTempAttachmentAndOpen(String filename, List<int> bytes) async {
    return filename;
  }

  static Future<String> writeTempInstallerFile(
    String filename,
    List<int> bytes,
  ) async {
    throw UnsupportedError('Installer files are only supported on desktop builds.');
  }

  static Future<String> writeBackupJsonFile(
    String filename,
    String contents,
  ) async {
    return filename;
  }

  static Future<bool> launchInstallerAndExit(String installerPath) async {
    return false;
  }

  /// Runs CPU-intensive JSON/model work asynchronously (real OS thread on desktop, direct async on web).
  static Future<T> runOffMainThread<T>(T Function() computation) async {
    return computation();
  }
}
