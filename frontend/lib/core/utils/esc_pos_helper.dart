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

  /// Builds a complete ESC/POS raw byte stream for an 80mm (42 cols) or 58mm (32 cols) thermal receipt.
  static Uint8List buildReceiptBytes({
    required String companyName,
    String? crNumber,
    String? vatNumber,
    String? address,
    String? phone,
    String? headerTitle,
    String? headerSubtitle,
    required String receiptNumber,
    required DateTime date,
    required String cashierName,
    required List<({String name, int qty, double unitPrice, double total})> items,
    required double subtotal,
    required double taxAmount,
    required double total,
    required String paymentMethod,
    String? footerNote,
    String? termsNote,
    bool kickCashDrawer = false,
    int lineWidth = 42,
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

    // Optional Subtitle / Slogan
    if (headerSubtitle != null && headerSubtitle.isNotEmpty) {
      bytes.add(utf8.encode('$headerSubtitle\n'));
    }

    // Address & Phone
    if (address != null && address.isNotEmpty) {
      bytes.add(utf8.encode('$address\n'));
    }
    if (phone != null && phone.isNotEmpty) {
      bytes.add(utf8.encode('Tel: $phone\n'));
    }

    // CR & VAT Registration
    if (crNumber != null && crNumber.isNotEmpty) {
      bytes.add(utf8.encode('CR: $crNumber\n'));
    }
    if (vatNumber != null && vatNumber.isNotEmpty) {
      bytes.add(utf8.encode('VAT: $vatNumber\n'));
    }

    final title = (headerTitle != null && headerTitle.isNotEmpty)
        ? headerTitle.toUpperCase()
        : 'SIMPLIFIED TAX INVOICE';
    bytes.add(utf8.encode('$title\n'));
    bytes.add(utf8.encode('${'-' * lineWidth}\n'));

    // 3. Receipt Metadata
    bytes.add(cmdAlignLeft);
    final dateStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    bytes.add(utf8.encode('Receipt #: $receiptNumber\n'));
    bytes.add(utf8.encode('Date:      $dateStr\n'));
    bytes.add(utf8.encode('Cashier:   $cashierName\n'));
    bytes.add(utf8.encode('${'=' * lineWidth}\n'));

    // 4. Line Items Table Header
    bytes.add(cmdBoldOn);
    bytes.add(utf8.encode(_formatColumns('ITEM', 'QTY', 'BHD', lineWidth)));
    bytes.add(cmdBoldOff);
    bytes.add(utf8.encode('${'-' * lineWidth}\n'));

    // 5. Line Items
    final maxNameLength = lineWidth > 36 ? 20 : 14;
    for (final it in items) {
      final name = it.name.length > maxNameLength ? '${it.name.substring(0, maxNameLength - 1)}…' : it.name;
      final qtyStr = '${it.qty}x';
      final totalStr = it.total.toStringAsFixed(3);
      bytes.add(utf8.encode(_formatColumns(name, qtyStr, totalStr, lineWidth)));
    }
    bytes.add(utf8.encode('${'-' * lineWidth}\n'));

    // 6. Totals Breakdown
    bytes.add(utf8.encode(_formatKeyValue('Subtotal (Excl. VAT):', '${subtotal.toStringAsFixed(3)} BHD', lineWidth)));
    bytes.add(utf8.encode(_formatKeyValue('VAT (10%):', '${taxAmount.toStringAsFixed(3)} BHD', lineWidth)));
    bytes.add(cmdBoldOn);
    bytes.add(utf8.encode(_formatKeyValue('TOTAL DUE:', '${total.toStringAsFixed(3)} BHD', lineWidth)));
    bytes.add(cmdBoldOff);
    bytes.add(utf8.encode(_formatKeyValue('Payment:', paymentMethod, lineWidth)));
    bytes.add(utf8.encode('${'=' * lineWidth}\n'));

    // 7. Footer
    bytes.add(cmdAlignCenter);
    final footer = (footerNote != null && footerNote.isNotEmpty)
        ? footerNote
        : 'Thank you for your business!';
    bytes.add(utf8.encode('$footer\n'));

    if (termsNote != null && termsNote.isNotEmpty) {
      bytes.add(utf8.encode('$termsNote\n'));
    }
    bytes.add(utf8.encode('\n\n'));

    // 8. Feed and cut paper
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
