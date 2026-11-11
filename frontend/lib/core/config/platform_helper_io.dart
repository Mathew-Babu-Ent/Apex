import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Native desktop/mobile implementation for platform detection, temp file I/O, and installer launch.
class PlatformHelper {
  static String get platformName {
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'mobile';
  }

  static bool get supportsSelfUpdateInstaller => Platform.isWindows;

  static Future<String> writeTempInstallerFile(
    String filename,
    List<int> bytes,
  ) async {
    final dir = await getTemporaryDirectory();
    final sanitized = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final file = File('${dir.path}${Platform.pathSeparator}$sanitized');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  static Future<String> writeBackupJsonFile(
    String filename,
    String contents,
  ) async {
    final dir = await getApplicationDocumentsDirectory();
    final sanitized = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final file = File('${dir.path}${Platform.pathSeparator}$sanitized');
    await file.writeAsString(contents, flush: true);
    return file.path;
  }

  static Future<bool> launchInstallerAndExit(String installerPath) async {
    if (!Platform.isWindows) return false;
    await Process.start(
      installerPath,
      const ['/SILENT', '/CLOSEAPPLICATIONS'],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}
