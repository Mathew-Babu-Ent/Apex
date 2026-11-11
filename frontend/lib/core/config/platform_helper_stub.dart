/// Web fallback stub (browser tabs are updated directly via server deploys).
class PlatformHelper {
  static String get platformName => 'web';

  static bool get supportsSelfUpdateInstaller => false;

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
}
