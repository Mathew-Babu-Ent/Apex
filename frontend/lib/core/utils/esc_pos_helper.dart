import 'dart:convert';
import 'dart:typed_data';

/// Hardware-level ESC/POS thermal receipt formatting engine for 80mm and 58mm retail printers.
/// Implements Epson ESC/POS standard control sequences, cash drawer pulse, and paper cut.
class EscPosHelper {
  // ESC/POS Command Constants
  static const List<int> cmdInit = [0x1B, 0x40];
  static const List<int> cmdAlignLeft = [0x1B, 0x61, 0x00];
  static const List<int> cmdAlignCenter = [0x1B, 0x61, 0x01];
  static const List<int> cmdAlignRight = [0x1B, 0x61, 0x02];
  static const List<int> cmdBoldOn = [0x1B, 0x45, 0x01];
  static const List<int> cmdBoldOff = [0x1B, 0x45, 0x00];
  static const List<int> cmdDoubleSize = [0x1D, 0x21, 0x11];
  static const List<int> cmdNormalSize = [0x1D, 0x21, 0x00];
  static const List<int> cmdFeedAndCut = [0x1D, 0x56, 0x41, 0x03];
  static const List<int> cmdDrawerKick = [0x1B, 0x70, 0x00, 0x19, 0xFA];

  /// Generates the raw hardware byte stream for kicking open the physical cash drawer.
  static Uint8List getCashDrawerKickCommand() {
    return Uint8List.fromList([...cmdInit, ...cmdDrawerKick]);
  }

  /// Builds a complete ESC/POS raw byte stream for an 80mm (48 characters/line) thermal receipt.
  static Uint8List buildReceiptBytes({
    required String companyName,
    String? crNumber,
    String? vatNumber,
    required String receiptNumber,
    required DateTime date,
    required String cashierName,
    required List<({String name, int qty, double unitPrice, double total})> items,
    required double subtotal,
    required double taxAmount,
    required double total,
    required String paymentMethod,
    bool kickCashDrawer = false,
  }) {
    final bytes = BytesBuilder();

    // 1. Initialize Printer
    bytes.add(cmdInit);

    // Optional Cash Drawer Kick
    if (kickCashDrawer) {
      bytes.add(cmdDrawerKick);
    }

    // 2. Header: Company Name (Centered, Double Size, Bold)
    bytes.add(cmdAlignCenter);
    bytes.add(cmdBoldOn);
    bytes.add(cmdDoubleSize);
    bytes.add(utf8.encode('$companyName\n'));
    bytes.add(cmdNormalSize);
    bytes.add(cmdBoldOff);

    // CR & VAT Registration
    if (crNumber != null && crNumber.isNotEmpty) {
      bytes.add(utf8.encode('CR: $crNumber\n'));
    }
    if (vatNumber != null && vatNumber.isNotEmpty) {
      bytes.add(utf8.encode('VAT: $vatNumber\n'));
    }
    bytes.add(utf8.encode('SIMPLIFIED TAX INVOICE\n'));
    bytes.add(utf8.encode('${'-' * 42}\n'));

    // 3. Receipt Metadata
    bytes.add(cmdAlignLeft);
    final dateStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    bytes.add(utf8.encode('Receipt #: $receiptNumber\n'));
    bytes.add(utf8.encode('Date:      $dateStr\n'));
    bytes.add(utf8.encode('Cashier:   $cashierName\n'));
    bytes.add(utf8.encode('${'=' * 42}\n'));

    // 4. Line Items Table Header
    bytes.add(cmdBoldOn);
    bytes.add(utf8.encode(_formatColumns('ITEM', 'QTY', 'BHD', 42)));
    bytes.add(cmdBoldOff);
    bytes.add(utf8.encode('${'-' * 42}\n'));

    // 5. Line Items
    for (final it in items) {
      final name = it.name.length > 20 ? '${it.name.substring(0, 19)}…' : it.name;
      final qtyStr = '${it.qty}x';
      final totalStr = it.total.toStringAsFixed(3);
      bytes.add(utf8.encode(_formatColumns(name, qtyStr, totalStr, 42)));
    }
    bytes.add(utf8.encode('${'-' * 42}\n'));

    // 6. Totals Breakdown
    bytes.add(utf8.encode(_formatKeyValue('Subtotal:', '${subtotal.toStringAsFixed(3)} BHD', 42)));
    bytes.add(utf8.encode(_formatKeyValue('VAT (10%):', '${taxAmount.toStringAsFixed(3)} BHD', 42)));
    bytes.add(cmdBoldOn);
    bytes.add(utf8.encode(_formatKeyValue('TOTAL DUE:', '${total.toStringAsFixed(3)} BHD', 42)));
    bytes.add(cmdBoldOff);
    bytes.add(utf8.encode(_formatKeyValue('Payment:', paymentMethod, 42)));
    bytes.add(utf8.encode('${'=' * 42}\n'));

    // 7. Footer
    bytes.add(cmdAlignCenter);
    bytes.add(utf8.encode('Thank you for your business!\n'));
    bytes.add(utf8.encode('Goods returnable within 3 days with receipt.\n\n'));

    // 8. Feed 3 lines and cut paper
    bytes.add(cmdFeedAndCut);

    return bytes.toBytes();
  }

  static String _formatColumns(String col1, String col2, String col3, int totalWidth) {
    const w1 = 22;
    const w2 = 8;
    final w3 = totalWidth - w1 - w2;

    final c1 = col1.padRight(w1);
    final c2 = col2.padLeft(w2);
    final c3 = col3.padLeft(w3);
    return '$c1$c2$c3\n';
  }

  static String _formatKeyValue(String key, String value, int totalWidth) {
    final spaces = totalWidth - key.length - value.length;
    if (spaces < 1) return '$key $value\n';
    return '$key${' ' * spaces}$value\n';
  }
}
