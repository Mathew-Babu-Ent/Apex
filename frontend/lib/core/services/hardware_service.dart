import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/esc_pos_helper.dart';
import 'token_store.dart';

/// POS Hardware & Peripherals Manager for Apex Financial OS.
/// Supports Windows thermal receipt printers (Epson TM-T20, Star Micronics, Generic POS-80/58),
/// raw ESC/POS binary spooling, RJ11 cash drawer kick solenoid pulse, and barcode scanning integration.
class HardwareService {
  final TokenStore tokenStore;

  HardwareService({required this.tokenStore});

  /// Cached PowerShell raw printing script path
  static String? _cachedScriptPath;

  /// Returns the list of installed Windows printers via PowerShell `Get-Printer`.
  Future<List<String>> getAvailablePrinters() async {
    if (!Platform.isWindows) {
      return const [];
    }

    try {
      final res = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Get-Printer | Select-Object -ExpandProperty Name',
      ]);

      if (res.exitCode == 0) {
        final lines = res.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        return lines;
      }
      return const [];
    } catch (e) {
      debugPrint('HardwareService: Failed to query Windows printers: $e');
      return const [];
    }
  }

  /// Gets the currently selected printer name.
  Future<String?> getSelectedPrinter() => tokenStore.readSelectedPrinter();

  /// Sets the currently selected printer name.
  Future<void> setSelectedPrinter(String? name) => tokenStore.saveSelectedPrinter(name);

  /// Checks if auto-print receipt upon checkout completion is enabled.
  Future<bool> isAutoPrintEnabled() => tokenStore.readAutoPrintOnCheckout();

  /// Toggles auto-print receipt on checkout.
  Future<void> setAutoPrintEnabled(bool enabled) => tokenStore.saveAutoPrintOnCheckout(enabled);

  /// Checks if auto-kick cash drawer on cash checkout is enabled.
  Future<bool> isAutoKickDrawerEnabled() => tokenStore.readAutoKickDrawer();

  /// Toggles auto-kick cash drawer on cash checkout.
  Future<void> setAutoKickDrawerEnabled(bool enabled) => tokenStore.saveAutoKickDrawer(enabled);

  /// Sends raw ESC/POS binary bytes directly to a Windows printer queue via `winspool.drv`.
  Future<bool> sendRawBytes(Uint8List bytes, {String? printerName}) async {
    if (!Platform.isWindows) {
      debugPrint('HardwareService: sendRawBytes is only supported on Windows Desktop.');
      return false;
    }

    final targetPrinter = printerName ?? await getSelectedPrinter();
    if (targetPrinter == null || targetPrinter.isEmpty) {
      debugPrint('HardwareService: No printer specified or selected in settings.');
      return false;
    }

    try {
      final scriptPath = await _ensureRawPrintScript();
      final tempDir = await getTemporaryDirectory();
      final tempBin = File('${tempDir.path}\\apex_pos_${DateTime.now().millisecondsSinceEpoch}.bin');
      await tempBin.writeAsBytes(bytes, flush: true);

      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptPath,
        '-PrinterName',
        targetPrinter,
        '-FilePath',
        tempBin.path,
      ]);

      // Safely delete temp binary file
      try {
        if (await tempBin.exists()) {
          await tempBin.delete();
        }
      } catch (_) {}

      final success = result.exitCode == 0 && result.stdout.toString().contains('SUCCESS');
      if (!success) {
        debugPrint('HardwareService: Raw print execution failed: ${result.stderr} / ${result.stdout}');
      }
      return success;
    } catch (e) {
      debugPrint('HardwareService: Error during sendRawBytes: $e');
      return false;
    }
  }

  /// Pulses the RJ11 cash drawer solenoid open via the Epson TM-T20 printer DK port.
  Future<bool> kickCashDrawer({String? printerName}) async {
    final kickBytes = EscPosHelper.getCashDrawerKickCommand();
    return sendRawBytes(kickBytes, printerName: printerName);
  }

  /// Sends a formatted diagnostic test receipt to the Epson TM-T20 printer and cuts the paper roll.
  Future<bool> printTestReceipt({
    String? printerName,
    String companyName = 'Zygard Inc.',
    String crNumber = '121212',
    String vatNumber = '123123123',
    String cashierName = 'Store Manager',
  }) async {
    final now = DateTime.now();
    final testBytes = EscPosHelper.buildReceiptBytes(
      companyName: companyName,
      crNumber: crNumber,
      vatNumber: vatNumber,
      receiptNumber: 'TEST-${now.millisecondsSinceEpoch.toString().substring(7)}',
      date: now,
      cashierName: cashierName,
      items: [
        (name: 'Hardware Diagnostic Test', qty: 1, unitPrice: 1.000, total: 1.000),
        (name: 'Auto-Cutter Verification', qty: 1, unitPrice: 0.500, total: 0.500),
      ],
      subtotal: 1.500,
      taxAmount: 0.150,
      total: 1.650,
      paymentMethod: 'Hardware Diagnostic',
      kickCashDrawer: false,
    );

    return sendRawBytes(testBytes, printerName: printerName);
  }

  /// Alias for [printTestReceipt] targeting Epson TM-T20 diagnostic test.
  Future<bool> testEpsonPrinter({
    String? printerName,
    String companyName = 'Zygard Inc.',
    String crNumber = '121212',
    String vatNumber = '123123123',
    String cashierName = 'Store Manager',
  }) {
    return printTestReceipt(
      printerName: printerName,
      companyName: companyName,
      crNumber: crNumber,
      vatNumber: vatNumber,
      cashierName: cashierName,
    );
  }

  /// Ensures the C# WinSpool raw printer script exists in the temporary directory.
  Future<String> _ensureRawPrintScript() async {
    if (_cachedScriptPath != null && await File(_cachedScriptPath!).exists()) {
      return _cachedScriptPath!;
    }

    final tempDir = await getTemporaryDirectory();
    final scriptFile = File('${tempDir.path}\\apex_raw_spooler.ps1');

    const scriptContent = r'''param(
    [Parameter(Mandatory=$true)]
    [string]$PrinterName,
    [Parameter(Mandatory=$true)]
    [string]$FilePath
)

$code = @"
using System;
using System.IO;
using System.Runtime.InteropServices;

public class RawPrinterHelper {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public class DOCINFOA {
        [MarshalAs(UnmanagedType.LPStr)] public string pDocName;
        [MarshalAs(UnmanagedType.LPStr)] public string pOutputFile;
        [MarshalAs(UnmanagedType.LPStr)] public string pDataType;
    }

    [DllImport("winspool.Drv", EntryPoint = "OpenPrinterA", SetLastError = true, CharSet = CharSet.Ansi, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool OpenPrinter([MarshalAs(UnmanagedType.LPStr)] string szPrinter, out IntPtr hPrinter, IntPtr pd);

    [DllImport("winspool.Drv", EntryPoint = "ClosePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool ClosePrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "StartDocPrinterA", SetLastError = true, CharSet = CharSet.Ansi, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool StartDocPrinter(IntPtr hPrinter, Int32 level, [In, MarshalAs(UnmanagedType.LPStruct)] DOCINFOA di);

    [DllImport("winspool.Drv", EntryPoint = "EndDocPrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool EndDocPrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "StartPagePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool StartPagePrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "EndPagePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool EndPagePrinter(IntPtr hPrinter);

    [DllImport("winspool.Drv", EntryPoint = "WritePrinter", SetLastError = true, ExactSpelling = true, CallingConvention = CallingConvention.StdCall)]
    public static extern bool WritePrinter(IntPtr hPrinter, IntPtr pBytes, Int32 dwCount, out Int32 dwWritten);

    public static bool SendFileToPrinter(string szPrinterName, string szFileName) {
        if (!File.Exists(szFileName)) return false;
        byte[] bytes = File.ReadAllBytes(szFileName);
        IntPtr pUnmanagedBytes = Marshal.AllocCoTaskMem(bytes.Length);
        Marshal.Copy(bytes, 0, pUnmanagedBytes, bytes.Length);
        IntPtr hPrinter;
        if (!OpenPrinter(szPrinterName.Normalize(), out hPrinter, IntPtr.Zero)) {
            Marshal.FreeCoTaskMem(pUnmanagedBytes);
            return false;
        }
        DOCINFOA di = new DOCINFOA();
        di.pDocName = "Apex POS Receipt Spool";
        di.pDataType = "RAW";
        bool bSuccess = false;
        if (StartDocPrinter(hPrinter, 1, di)) {
            if (StartPagePrinter(hPrinter)) {
                int dwWritten = 0;
                bSuccess = WritePrinter(hPrinter, pUnmanagedBytes, bytes.Length, out dwWritten);
                EndPagePrinter(hPrinter);
            }
            EndDocPrinter(hPrinter);
        }
        ClosePrinter(hPrinter);
        Marshal.FreeCoTaskMem(pUnmanagedBytes);
        return bSuccess;
    }
}
"@

try {
    Add-Type -TypeDefinition $code -ErrorAction Stop
} catch {
    # If type is already added in current session, ignore duplicate type error
}

$result = [RawPrinterHelper]::SendFileToPrinter($PrinterName, $FilePath)
if ($result) {
    Write-Output "SUCCESS"
} else {
    Write-Error "FAILED_TO_PRINT"
    exit 1
}
''';

    await scriptFile.writeAsString(scriptContent);
    _cachedScriptPath = scriptFile.path;
    return scriptFile.path;
  }
}
