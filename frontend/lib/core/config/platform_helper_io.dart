import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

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

/// Native desktop/mobile implementation for platform detection, temp file I/O, native File Explorer picker, folder picker, and installer launch.
class PlatformHelper {
  static const int maxAttachmentBytes = 500 * 1024; // 500 KB max so payload fits server Fastify bodyLimit

  static String get platformName {
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'mobile';
  }

  static bool get supportsSelfUpdateInstaller => Platform.isWindows;

  /// Resolves a guaranteed-writable default folder for saving POS receipts and invoices.
  static Future<String> getDefaultReceiptsFolder() async {
    final docs = await getApplicationDocumentsDirectory();
    final sep = Platform.pathSeparator;
    final dir = Directory('${docs.path}${sep}Apex${sep}Receipts');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return '${dir.path}$sep';
  }

  /// Opens the native OS Folder Picker dialog so users can choose where invoices/receipts are saved.
  static Future<String?> pickDirectory({String? initialDirectory}) async {
    String? chosenPath;
    if (Platform.isWindows) {
      final safeInitial = (initialDirectory ?? '').replaceAll("'", "''");
      final script = '''
Add-Type -AssemblyName System.Windows.Forms
\$dlg = New-Object System.Windows.Forms.FolderBrowserDialog
\$dlg.Description = 'Select Default Folder to Save POS Receipts & Invoices'
\$dlg.ShowNewFolderButton = \$true
if ('$safeInitial' -ne '' -and (Test-Path '$safeInitial')) {
  \$dlg.SelectedPath = '$safeInitial'
}
if (\$dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
  Write-Output \$dlg.SelectedPath
}
''';
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-STA', '-Command', script],
      );
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim();
        if (raw.isNotEmpty) {
          chosenPath = raw.split(RegExp(r'\r?\n')).last.trim();
        }
      }
    } else if (Platform.isMacOS) {
      final result = await Process.run('osascript', [
        '-e',
        'POSIX path of (choose folder with prompt "Select Invoices Save Folder")',
      ]);
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim();
        if (raw.isNotEmpty) chosenPath = raw;
      }
    } else if (Platform.isLinux) {
      final result = await Process.run('zenity', [
        '--file-selection',
        '--directory',
        '--title=Select Invoices Save Folder',
      ]);
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim();
        if (raw.isNotEmpty) chosenPath = raw;
      }
    }
    if (chosenPath == null || chosenPath.isEmpty) return null;
    final sep = Platform.pathSeparator;
    return chosenPath.endsWith(sep) ? chosenPath : '$chosenPath$sep';
  }

  /// Saves binary bytes (e.g., generated PDF receipt) to the chosen directory, creating it if needed.
  static Future<String> saveFileToDirectory(
    String directoryPath,
    String filename,
    List<int> bytes,
  ) async {
    final trimmed = directoryPath.trim();
    final dir = trimmed.isNotEmpty
        ? Directory(trimmed)
        : Directory(await getDefaultReceiptsFolder());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final sanitized = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final cleanDir = dir.path.endsWith(Platform.pathSeparator)
        ? dir.path
        : '${dir.path}${Platform.pathSeparator}';
    final file = File('$cleanDir$sanitized');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Opens the native OS File Explorer dialog to select an invoice/bill image or PDF.
  /// Returns null if cancelled; throws FormatException if file exceeds 500 KB.
  static Future<PickedAttachmentFile?> pickAttachmentFile() async {
    String? chosenPath;

    if (Platform.isWindows) {
      const script = r'''
Add-Type -AssemblyName System.Windows.Forms
$dlg = New-Object System.Windows.Forms.OpenFileDialog
$dlg.Title = 'Select Invoice or Receipt Attachment (Max 500 KB)'
$dlg.Filter = 'Images and PDF (*.png;*.jpg;*.jpeg;*.webp;*.pdf)|*.png;*.jpg;*.jpeg;*.webp;*.pdf|All files (*.*)|*.*'
$dlg.Multiselect = $false
if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
  Write-Output $dlg.FileName
}
''';
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-STA', '-Command', script],
      );
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim();
        if (raw.isNotEmpty) {
          chosenPath = raw.split(RegExp(r'\r?\n')).last.trim();
        }
      }
    } else if (Platform.isMacOS) {
      final result = await Process.run('osascript', [
        '-e',
        'POSIX path of (choose file with prompt "Select Invoice or Receipt Attachment")',
      ]);
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim();
        if (raw.isNotEmpty) chosenPath = raw;
      }
    } else if (Platform.isLinux) {
      final result = await Process.run('zenity', [
        '--file-selection',
        '--title=Select Invoice or Receipt Attachment',
        '--file-filter=Images and PDF | *.png *.jpg *.jpeg *.webp *.pdf',
      ]);
      if (result.exitCode == 0) {
        final raw = result.stdout.toString().trim();
        if (raw.isNotEmpty) chosenPath = raw;
      }
    }

    if (chosenPath == null || chosenPath.isEmpty) return null;

    final file = File(chosenPath);
    if (!await file.exists()) return null;

    final bytes = await file.readAsBytes();
    if (bytes.length > maxAttachmentBytes) {
      final kb = (bytes.length / 1024).toStringAsFixed(0);
      throw FormatException(
        'Selected file is $kb KB. Please choose an image or PDF under 500 KB.',
      );
    }

    final fileName = chosenPath.split(RegExp(r'[/\\]')).last;
    final lower = fileName.toLowerCase();
    final mime = lower.endsWith('.pdf')
        ? 'application/pdf'
        : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
            ? 'image/jpeg'
            : lower.endsWith('.webp')
                ? 'image/webp'
                : 'image/png';

    return PickedAttachmentFile(
      fileName: fileName,
      dataUri: 'data:$mime;base64,${base64Encode(bytes)}',
      byteLength: bytes.length,
    );
  }

  static Future<String> writeTempAttachmentAndOpen(String filename, List<int> bytes) async {
    final path = await writeTempInstallerFile(filename, bytes);
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', path], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.start('open', [path], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
    }
    return path;
  }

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
