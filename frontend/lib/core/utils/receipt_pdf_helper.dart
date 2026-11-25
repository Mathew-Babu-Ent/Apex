import 'dart:convert';
import 'dart:typed_data';
import '../models/apex_models.dart';

class PdfReceiptLine {
  final String description;
  final double quantity;
  final double unitPrice;
  final double lineTotal;

  const PdfReceiptLine({
    required this.description,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
  });
}

/// Generates a standards-compliant PDF 1.4 binary document natively in pure Dart
/// using standard Helvetica Type1 fonts (zero third-party package dependencies).
///
/// Supports 5 distinct commercial document template families:
/// - APEX_MODERN: Contemporary SaaS layout with subtle slate dividers and royal blue accents.
/// - CLASSIC_EXEC: Formal corporate border, centered masthead, and burgundy accents with double underlines.
/// - MINIMAL_STUDIO: Swiss monochrome design with maximal whitespace and ultra-thin hairlines.
/// - INDUSTRIAL_COMPACT: High-density zebra layout with steel/amber tones for technical catalogs.
/// - EMERALD_COMMERCIAL: Statutory NBR compliance design with emerald ribbons and shaded tax total cards.
class ReceiptPdfHelper {
  static String _esc(String raw) {
    final ascii = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');
    return ascii
        .replaceAll('\\', r'\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }

  static Uint8List buildReceiptPdf({
    required String companyName,
    String? crNumber,
    String? vatNumber,
    required String documentTitle,
    required String documentNumber,
    required String dateStr,
    required String partyLabel,
    required String paymentMethod,
    required List<PdfReceiptLine> lines,
    required double subtotal,
    required double taxTotal,
    required double total,
    String? notes,
    String? bankDetails,
    String templateFamily = 'APEX_MODERN',
  }) {
    final buf = StringBuffer();
    final family = templateFamily.toUpperCase();

    void drawText(
      double x,
      double y,
      String text, {
      double size = 10,
      bool bold = false,
      String rgb = '0 0 0',
    }) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('$rgb rg BT $font $size Tf $x ${y.toStringAsFixed(1)} Td (${_esc(text)}) Tj ET');
    }

    void drawLine(double x1, double y1, double x2, double y2, {double width = 0.5, String rgb = '0.8 0.8 0.8'}) {
      buf.writeln('$rgb RG $width w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
    }

    void drawRect(double x, double y, double w, double h, {String? fillRgb, String? strokeRgb, double strokeWidth = 0.5}) {
      if (fillRgb != null) {
        buf.writeln('$fillRgb rg ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} ${w.toStringAsFixed(1)} ${h.toStringAsFixed(1)} re f');
      }
      if (strokeRgb != null) {
        buf.writeln('$strokeRgb RG $strokeWidth w ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} ${w.toStringAsFixed(1)} ${h.toStringAsFixed(1)} re S');
      }
    }

    // 1. Template-Specific Outer Borders and Header Badges
    if (family == 'CLASSIC_EXEC') {
      // Formal double page border
      drawRect(24, 24, 547, 794, strokeRgb: '0.1 0.15 0.25', strokeWidth: 1.5);
      drawRect(28, 28, 539, 786, strokeRgb: '0.4 0.45 0.55', strokeWidth: 0.5);
    } else if (family == 'EMERALD_COMMERCIAL') {
      // Top statutory emerald header ribbon
      drawRect(48, 804, 500, 6, fillRgb: '0.02 0.59 0.41');
      drawText(48, 814, 'STATUTORY TAX INVOICE — KINGDOM OF BAHRAIN (NBR)', size: 7.5, bold: true, rgb: '0.02 0.59 0.41');
    } else if (family == 'INDUSTRIAL_COMPACT') {
      // Technical barcode box mockup in top right
      drawRect(470, 775, 78, 28, strokeRgb: '0.3 0.35 0.4', strokeWidth: 0.8);
      drawText(476, 785, '*$documentNumber*', size: 7.5, bold: true, rgb: '0.2 0.25 0.3');
    }

    double y = 780;

    // 2. Masthead and Header Row
    if (family == 'CLASSIC_EXEC') {
      // Centered formal corporate masthead
      drawText(180, y, companyName, size: 15, bold: true, rgb: '0.53 0.07 0.22');
      y -= 14;
      drawText(160, y, 'CR: ${crNumber ?? "-"}   •   VAT TRN: ${vatNumber ?? "-"}', size: 8.5, rgb: '0.3 0.3 0.3');
      y -= 16;
      drawLine(120, y, 475, y, width: 0.8, rgb: '0.53 0.07 0.22');
      y -= 18;
      drawText(230, y, documentTitle, size: 12, bold: true, rgb: '0.1 0.15 0.25');
      y -= 16;
      drawText(48, y, 'Customer / Party: $partyLabel', size: 9.5, bold: true);
      drawText(390, y, 'Ref #: $documentNumber', size: 9.5, bold: true);
      y -= 13;
      drawText(48, y, 'Payment Method: $paymentMethod', size: 8.5, rgb: '0.35 0.35 0.35');
      drawText(390, y, 'Date of Supply: $dateStr', size: 8.5, rgb: '0.35 0.35 0.35');
    } else if (family == 'MINIMAL_STUDIO') {
      // Ultra-clean Swiss monochrome minimal header
      drawText(48, y, companyName.toUpperCase(), size: 13, bold: true, rgb: '0 0 0');
      drawText(390, y, documentTitle.split('').join(' '), size: 10, bold: true, rgb: '0 0 0');
      y -= 14;
      drawText(48, y, 'CR ${crNumber ?? "-"}  /  TRN ${vatNumber ?? "-"}', size: 8, rgb: '0.45 0.45 0.45');
      drawText(390, y, 'NO. $documentNumber', size: 8.5, rgb: '0.45 0.45 0.45');
      y -= 14;
      drawText(48, y, 'CLIENT: $partyLabel', size: 9, rgb: '0.2 0.2 0.2');
      drawText(390, y, 'DATE: $dateStr', size: 8.5, rgb: '0.2 0.2 0.2');
    } else if (family == 'EMERALD_COMMERCIAL') {
      // Emerald Commercial banking layout
      drawText(48, y, companyName, size: 16, bold: true, rgb: '0.06 0.37 0.27');
      drawText(390, y, documentTitle, size: 13, bold: true, rgb: '0.02 0.59 0.41');
      y -= 16;
      drawText(48, y, 'CR: ${crNumber ?? "-"}   VAT TRN: ${vatNumber ?? "-"}', size: 9, rgb: '0.3 0.3 0.3');
      drawText(390, y, 'Ref #: $documentNumber', size: 10, bold: true, rgb: '0.06 0.37 0.27');
      y -= 14;
      drawText(48, y, 'Customer / Party: $partyLabel', size: 9.5);
      drawText(390, y, 'Date: $dateStr', size: 9);
      y -= 14;
      drawText(48, y, 'Terms / Payment: $paymentMethod', size: 8.5, rgb: '0.4 0.4 0.4');
    } else if (family == 'INDUSTRIAL_COMPACT') {
      // Industrial Compact technical layout
      drawText(48, y, companyName, size: 14, bold: true, rgb: '0.2 0.25 0.33');
      drawText(340, y, '$documentTitle [$documentNumber]', size: 10, bold: true, rgb: '0.85 0.47 0.04');
      y -= 14;
      drawText(48, y, 'REG CR: ${crNumber ?? "-"} | NBR TRN: ${vatNumber ?? "-"}', size: 8, rgb: '0.4 0.45 0.5');
      drawText(340, y, 'DATE: $dateStr | TERMS: $paymentMethod', size: 8, rgb: '0.4 0.45 0.5');
      y -= 12;
      drawText(48, y, 'ACCOUNT / CONSIGNEE: $partyLabel', size: 8.5, bold: true, rgb: '0.2 0.25 0.3');
    } else {
      // APEX_MODERN (Default)
      drawText(48, y, companyName, size: 16, bold: true, rgb: '0.06 0.09 0.16');
      drawText(390, y, documentTitle, size: 13, bold: true, rgb: '0.11 0.31 0.85');
      y -= 18;
      drawText(48, y, 'CR: ${crNumber ?? "-"}   VAT TRN: ${vatNumber ?? "-"}', size: 9, rgb: '0.39 0.45 0.55');
      drawText(390, y, 'Ref #: $documentNumber', size: 10, bold: true, rgb: '0.06 0.09 0.16');
      y -= 14;
      drawText(48, y, 'Customer / Party: $partyLabel', size: 9.5);
      drawText(390, y, 'Date: $dateStr', size: 9);
      y -= 14;
      drawText(48, y, 'Payment Method: $paymentMethod', size: 8.5, rgb: '0.39 0.45 0.55');
    }

    y -= 14;

    // 3. Table Header Section
    if (family == 'CLASSIC_EXEC') {
      drawRect(48, y - 4, 500, 18, fillRgb: '0.53 0.07 0.22');
      drawText(56, y + 1, 'ITEM / DESCRIPTION', size: 8.5, bold: true, rgb: '1 1 1');
      drawText(330, y + 1, 'QTY', size: 8.5, bold: true, rgb: '1 1 1');
      drawText(400, y + 1, 'PRICE (BHD)', size: 8.5, bold: true, rgb: '1 1 1');
      drawText(485, y + 1, 'TOTAL (BHD)', size: 8.5, bold: true, rgb: '1 1 1');
      y -= 18;
    } else if (family == 'EMERALD_COMMERCIAL') {
      drawRect(48, y - 4, 500, 18, fillRgb: '0.92 0.99 0.96', strokeRgb: '0.02 0.59 0.41', strokeWidth: 0.5);
      drawText(56, y + 1, 'ITEM / DESCRIPTION', size: 8.5, bold: true, rgb: '0.06 0.37 0.27');
      drawText(330, y + 1, 'QTY', size: 8.5, bold: true, rgb: '0.06 0.37 0.27');
      drawText(400, y + 1, 'PRICE (BHD)', size: 8.5, bold: true, rgb: '0.06 0.37 0.27');
      drawText(485, y + 1, 'TOTAL (BHD)', size: 8.5, bold: true, rgb: '0.06 0.37 0.27');
      y -= 18;
    } else if (family == 'INDUSTRIAL_COMPACT') {
      drawRect(48, y - 3, 500, 16, fillRgb: '0.2 0.25 0.33');
      drawText(54, y + 1, 'CATALOG SKU / SPECIFICATIONS', size: 8, bold: true, rgb: '1 1 1');
      drawText(330, y + 1, 'QTY', size: 8, bold: true, rgb: '1 1 1');
      drawText(400, y + 1, 'UNIT (BHD)', size: 8, bold: true, rgb: '1 1 1');
      drawText(485, y + 1, 'LINE TOTAL', size: 8, bold: true, rgb: '1 1 1');
      y -= 16;
    } else if (family == 'MINIMAL_STUDIO') {
      drawLine(48, y + 8, 548, y + 8, width: 0.4, rgb: '0 0 0');
      drawText(48, y, 'DESCRIPTION', size: 8, bold: true, rgb: '0 0 0');
      drawText(330, y, 'QTY', size: 8, bold: true, rgb: '0 0 0');
      drawText(400, y, 'RATE', size: 8, bold: true, rgb: '0 0 0');
      drawText(485, y, 'AMOUNT (BHD)', size: 8, bold: true, rgb: '0 0 0');
      y -= 6;
      drawLine(48, y, 548, y, width: 0.4, rgb: '0 0 0');
      y -= 14;
    } else {
      // APEX_MODERN
      drawRect(48, y - 4, 500, 18, fillRgb: '0.97 0.98 0.99', strokeRgb: '0.88 0.91 0.94', strokeWidth: 0.5);
      drawText(56, y + 1, 'ITEM / DESCRIPTION', size: 8.5, bold: true, rgb: '0.28 0.33 0.41');
      drawText(330, y + 1, 'QTY', size: 8.5, bold: true, rgb: '0.28 0.33 0.41');
      drawText(400, y + 1, 'PRICE (BHD)', size: 8.5, bold: true, rgb: '0.28 0.33 0.41');
      drawText(485, y + 1, 'TOTAL (BHD)', size: 8.5, bold: true, rgb: '0.28 0.33 0.41');
      y -= 18;
    }

    // 4. Line Items with Indented Specs and Alternate Zebra Rows
    int rowIdx = 0;
    for (final line in lines.take(24)) {
      rowIdx++;
      if (family == 'INDUSTRIAL_COMPACT' && rowIdx % 2 == 0) {
        drawRect(48, y - 4, 500, 15, fillRgb: '0.96 0.97 0.98');
      }

      final desc = line.description.length > 44
          ? '${line.description.substring(0, 41)}...'
          : line.description;
      drawText(48, y, desc, size: family == 'INDUSTRIAL_COMPACT' ? 8.5 : 9.5, rgb: '0.1 0.1 0.1');
      drawText(330, y, line.quantity.toStringAsFixed(line.quantity == line.quantity.roundToDouble() ? 0 : 2), size: 9);
      drawText(400, y, line.unitPrice.toStringAsFixed(3), size: 9);
      drawText(485, y, line.lineTotal.toStringAsFixed(3), size: 9, bold: true);
      y -= (family == 'INDUSTRIAL_COMPACT' ? 14 : 16);
    }

    y -= 4;
    drawLine(48, y, 548, y, width: 0.5, rgb: family == 'CLASSIC_EXEC' ? '0.53 0.07 0.22' : '0.88 0.91 0.94');
    y -= 16;

    // 5. Financial Summary & Total Box
    if (family == 'EMERALD_COMMERCIAL') {
      drawRect(340, y - 46, 208, 62, fillRgb: '0.92 0.99 0.96', strokeRgb: '0.02 0.59 0.41', strokeWidth: 0.8);
      drawText(350, y, 'Subtotal (Excl. VAT):', size: 9, rgb: '0.06 0.37 0.27');
      drawText(475, y, 'BHD ${subtotal.toStringAsFixed(3)}', size: 9);
      y -= 14;
      drawText(350, y, 'VAT (10% Standard):', size: 9, rgb: '0.06 0.37 0.27');
      drawText(475, y, 'BHD ${taxTotal.toStringAsFixed(3)}', size: 9);
      y -= 16;
      drawText(350, y, 'TOTAL AMOUNT:', size: 10.5, bold: true, rgb: '0.02 0.59 0.41');
      drawText(475, y, 'BHD ${total.toStringAsFixed(3)}', size: 10.5, bold: true, rgb: '0.02 0.59 0.41');
    } else if (family == 'CLASSIC_EXEC') {
      drawText(350, y, 'Subtotal (Excl. VAT):', size: 9.5);
      drawText(475, y, 'BHD ${subtotal.toStringAsFixed(3)}', size: 9.5);
      y -= 14;
      drawText(350, y, 'VAT (10% Standard):', size: 9.5);
      drawText(475, y, 'BHD ${taxTotal.toStringAsFixed(3)}', size: 9.5);
      y -= 16;
      drawText(350, y, 'TOTAL AMOUNT:', size: 11, bold: true, rgb: '0.53 0.07 0.22');
      drawText(475, y, 'BHD ${total.toStringAsFixed(3)}', size: 11, bold: true, rgb: '0.53 0.07 0.22');
      // Classic double underline
      drawLine(350, y - 3, 548, y - 3, width: 0.6, rgb: '0.53 0.07 0.22');
      drawLine(350, y - 5, 548, y - 5, width: 0.6, rgb: '0.53 0.07 0.22');
    } else {
      drawText(350, y, 'Subtotal (Excl. VAT):', size: 9.5, rgb: '0.3 0.3 0.3');
      drawText(475, y, 'BHD ${subtotal.toStringAsFixed(3)}', size: 9.5);
      y -= 14;
      drawText(350, y, 'VAT (10% Standard):', size: 9.5, rgb: '0.3 0.3 0.3');
      drawText(475, y, 'BHD ${taxTotal.toStringAsFixed(3)}', size: 9.5);
      y -= 16;
      drawText(350, y, 'TOTAL AMOUNT:', size: 11, bold: true, rgb: family == 'APEX_MODERN' ? '0.11 0.31 0.85' : '0 0 0');
      drawText(475, y, 'BHD ${total.toStringAsFixed(3)}', size: 11, bold: true, rgb: family == 'APEX_MODERN' ? '0.11 0.31 0.85' : '0 0 0');
    }

    // 6. Notes & Bank Wire Details
    if (bankDetails != null && bankDetails.trim().isNotEmpty) {
      y -= 24;
      drawText(48, y, 'Bank Wire Transfer Details:', size: 8.5, bold: true, rgb: '0.2 0.2 0.2');
      y -= 11;
      drawText(48, y, bankDetails.trim(), size: 8, rgb: '0.35 0.35 0.35');
    }

    if (notes != null && notes.trim().isNotEmpty) {
      y -= 18;
      drawText(48, y, 'Notes / Conditions: $notes', size: 8, rgb: '0.4 0.4 0.4');
    }

    return _assemblePdf(buf.toString());
  }

  /// Generates a standardized Receipt Voucher (`RV-*`) or Payment Voucher (`PV-*`) PDF
  /// featuring BHD tender breakdown, ledger posting reference, and triple authorized signature blocks.
  static Uint8List buildVoucherPdf({
    required String companyName,
    String? crNumber,
    String? vatNumber,
    required bool isReceiptVoucher,
    required String voucherNumber,
    required String dateStr,
    required String partyLabel,
    required String paymentMethod,
    required double amount,
    double cashAmount = 0.0,
    double bankAmount = 0.0,
    String? linkedDocNumber,
    String? reference,
    String? journalEntryNumber,
    String? notes,
    String status = 'POSTED',
  }) {
    final buf = StringBuffer();
    final title = isReceiptVoucher ? 'OFFICIAL RECEIPT VOUCHER' : 'OFFICIAL PAYMENT VOUCHER';
    final accentRgb = isReceiptVoucher ? '0.02 0.47 0.34' : '0.11 0.31 0.85';
    final partyPrefix = isReceiptVoucher ? 'Received From' : 'Paid To';

    void drawText(double x, double y, String text, {double size = 10, bool bold = false, String rgb = '0 0 0'}) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('$rgb rg BT $font $size Tf ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} Td (${_esc(text)}) Tj ET');
    }

    void drawLine(double x1, double y1, double x2, double y2, {double width = 0.6, String rgb = '0.75 0.78 0.82'}) {
      buf.writeln('$rgb RG $width w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
    }

    void drawRect(double x, double y, double w, double h, {String? fillRgb, String? strokeRgb}) {
      if (fillRgb != null) buf.writeln('$fillRgb rg $x $y $w $h re f');
      if (strokeRgb != null) buf.writeln('$strokeRgb RG 0.8 w $x $y $w $h re S');
    }

    // Formal bordered voucher card (top half of A4)
    drawRect(36, 420, 523, 385, strokeRgb: '0.2 0.25 0.35');
    drawRect(36, 755, 523, 50, fillRgb: '0.96 0.97 0.99', strokeRgb: '0.2 0.25 0.35');

    drawText(52, 783, companyName, size: 13, bold: true, rgb: '0.06 0.09 0.16');
    drawText(52, 767, 'CR: ${crNumber ?? "-"}   |   TRN: ${vatNumber ?? "-"}', size: 8, rgb: '0.35 0.4 0.48');
    drawText(365, 783, title, size: 11, bold: true, rgb: accentRgb);
    drawText(365, 767, 'Voucher #: $voucherNumber  [$status]', size: 9, bold: true);

    double y = 730;
    drawText(52, y, '$partyPrefix: $partyLabel', size: 10.5, bold: true);
    drawText(385, y, 'Date: $dateStr', size: 9.5);
    y -= 18;
    drawText(52, y, 'Payment Method: $paymentMethod', size: 9.5);
    if (linkedDocNumber != null && linkedDocNumber.isNotEmpty) {
      drawText(260, y, 'Linked Document: $linkedDocNumber', size: 9.5, bold: true);
    }
    if (journalEntryNumber != null && journalEntryNumber.isNotEmpty) {
      drawText(430, y, 'GL Ref: $journalEntryNumber', size: 8.5, rgb: '0.35 0.4 0.48');
    }

    y -= 24;
    drawRect(52, y - 34, 491, 44, fillRgb: '0.94 0.97 1.0', strokeRgb: accentRgb);
    drawText(64, y - 8, 'TOTAL VOUCHER AMOUNT (BHD)', size: 9, bold: true, rgb: accentRgb);
    drawText(64, y - 24, 'BHD ${amount.toStringAsFixed(3)}', size: 16, bold: true, rgb: '0.06 0.09 0.16');
    if (cashAmount > 0 || bankAmount > 0) {
      drawText(320, y - 16, 'Cash: BHD ${cashAmount.toStringAsFixed(3)}   |   Bank: BHD ${bankAmount.toStringAsFixed(3)}', size: 8.5, rgb: '0.25 0.3 0.38');
    }

    y -= 58;
    if (reference != null && reference.trim().isNotEmpty) {
      drawText(52, y, 'Cheque / Wire Reference: ${reference.trim()}', size: 9);
      y -= 16;
    }
    if (notes != null && notes.trim().isNotEmpty) {
      drawText(52, y, 'Particulars / Narration: ${notes.trim()}', size: 9, rgb: '0.25 0.3 0.38');
      y -= 16;
    }

    // Signature Blocks
    const sigY = 468.0;
    drawLine(52, sigY, 182, sigY);
    drawText(75, sigY - 14, 'Prepared By (Cashier)', size: 8.5, rgb: '0.35 0.4 0.48');

    drawLine(230, sigY, 360, sigY);
    drawText(252, sigY - 14, 'Approved By (Accountant)', size: 8.5, rgb: '0.35 0.4 0.48');

    drawLine(408, sigY, 543, sigY);
    drawText(430, sigY - 14, isReceiptVoucher ? 'Customer Signature' : 'Receiver Signature', size: 8.5, rgb: '0.35 0.4 0.48');

    return _assemblePdf(buf.toString());
  }

  /// Generates a strictly Price-Redacted Warehouse Delivery Note (`DN-*`) packing checklist
  /// with quantities, technical specifications, driver details, and recipient sign-off.
  static Uint8List buildDeliveryNotePdf({
    required String companyName,
    String? crNumber,
    required String dnNumber,
    required String deliveryDateStr,
    required String customerName,
    String? invoiceNumber,
    String? shippingAddress,
    String? driverName,
    String? vehicleNumber,
    String? notes,
    required List<({String description, String? specifications, double orderedQty, double dispatchedQty})> items,
  }) {
    final buf = StringBuffer();

    void drawText(double x, double y, String text, {double size = 10, bool bold = false, String rgb = '0 0 0'}) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('$rgb rg BT $font $size Tf ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} Td (${_esc(text)}) Tj ET');
    }

    void drawLine(double x1, double y1, double x2, double y2, {double width = 0.5, String rgb = '0.78 0.8 0.85'}) {
      buf.writeln('$rgb RG $width w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
    }

    void drawRect(double x, double y, double w, double h, {String? fillRgb, String? strokeRgb}) {
      if (fillRgb != null) buf.writeln('$fillRgb rg $x $y $w $h re f');
      if (strokeRgb != null) buf.writeln('$strokeRgb RG 0.6 w $x $y $w $h re S');
    }

    double y = 785;
    drawText(48, y, companyName, size: 15, bold: true, rgb: '0.06 0.09 0.16');
    drawText(395, y, 'DELIVERY NOTE / PACKING SLIP', size: 11, bold: true, rgb: '0.11 0.31 0.85');
    y -= 16;
    drawText(48, y, 'CR: ${crNumber ?? "-"}   (Non-Financial Warehouse Dispatch)', size: 8.5, rgb: '0.4 0.45 0.52');
    drawText(395, y, 'DN #: $dnNumber', size: 10, bold: true);
    y -= 14;
    drawText(395, y, 'Dispatch Date: $deliveryDateStr', size: 8.5, rgb: '0.35 0.4 0.48');

    y -= 14;
    drawLine(48, y, 547, y, width: 1.0, rgb: '0.11 0.31 0.85');
    y -= 18;
    drawText(48, y, 'Deliver To: $customerName', size: 10, bold: true);
    if (invoiceNumber != null && invoiceNumber.isNotEmpty) {
      drawText(395, y, 'Order / Invoice Ref: $invoiceNumber', size: 9, bold: true);
    }
    y -= 14;
    if (shippingAddress != null && shippingAddress.trim().isNotEmpty) {
      drawText(48, y, 'Shipping Address: ${shippingAddress.trim()}', size: 8.5, rgb: '0.25 0.3 0.38');
      y -= 13;
    }
    if ((driverName != null && driverName.isNotEmpty) || (vehicleNumber != null && vehicleNumber.isNotEmpty)) {
      drawText(48, y, 'Driver: ${driverName ?? "-"}   |   Vehicle / Plate: ${vehicleNumber ?? "-"}', size: 8.5, rgb: '0.25 0.3 0.38');
      y -= 14;
    }

    // Packing Checklist Header (Explicitly ZERO pricing columns)
    y -= 8;
    drawRect(48, y - 5, 499, 18, fillRgb: '0.94 0.96 0.98');
    drawText(54, y, 'ITEM DESCRIPTION & SPECIFICATIONS', size: 8.5, bold: true, rgb: '0.2 0.25 0.35');
    drawText(370, y, 'ORDERED', size: 8.5, bold: true, rgb: '0.2 0.25 0.35');
    drawText(435, y, 'DISPATCHED', size: 8.5, bold: true, rgb: '0.2 0.25 0.35');
    drawText(510, y, 'CHECK', size: 8.5, bold: true, rgb: '0.2 0.25 0.35');
    y -= 20;

    for (final it in items) {
      final desc = it.description.length > 52 ? '${it.description.substring(0, 49)}...' : it.description;
      drawText(54, y, desc, size: 9.5, bold: true);
      drawText(376, y, it.orderedQty.toStringAsFixed(it.orderedQty == it.orderedQty.roundToDouble() ? 0 : 2), size: 9.5);
      drawText(445, y, it.dispatchedQty.toStringAsFixed(it.dispatchedQty == it.dispatchedQty.roundToDouble() ? 0 : 2), size: 9.5, bold: true);
      drawRect(518, y - 1, 9, 9, strokeRgb: '0.35 0.4 0.5');

      if (it.specifications != null && it.specifications!.trim().isNotEmpty) {
        y -= 12;
        final spec = it.specifications!.trim();
        final trimmedSpec = spec.length > 74 ? '${spec.substring(0, 71)}...' : spec;
        drawText(62, y, trimmedSpec, size: 8, rgb: '0.4 0.45 0.52');
      }
      y -= 16;
      drawLine(48, y + 6, 547, y + 6);
    }

    if (notes != null && notes.trim().isNotEmpty) {
      y -= 14;
      drawText(48, y, 'Dispatch Instructions: ${notes.trim()}', size: 8.5, rgb: '0.35 0.4 0.48');
    }

    // Receiver Confirmation Sign-Off
    y = (y - 60).clamp(90.0, 400.0);
    drawText(48, y + 26, 'Goods received in complete order and good condition:', size: 8.5, bold: true);
    drawLine(48, y, 220, y);
    drawText(48, y - 13, 'Recipient Full Name & Signature', size: 8, rgb: '0.4 0.45 0.5');

    drawLine(290, y, 420, y);
    drawText(290, y - 13, 'Date & Time Received', size: 8, rgb: '0.4 0.45 0.5');

    drawLine(445, y, 547, y);
    drawText(445, y - 13, 'Warehouse Dispatcher', size: 8, rgb: '0.4 0.45 0.5');

    return _assemblePdf(buf.toString());
  }

  /// Generates a Bank Reconciliation Audit Summary A4 PDF (Phase 5).
  static Uint8List buildReconciliationPdf({
    required String companyName,
    String? crNumber,
    required BankReconciliationModel reconciliation,
  }) {
    final buf = StringBuffer();

    void drawText(double x, double y, String text, {double size = 10, bool bold = false, String rgb = '0 0 0'}) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('$rgb rg BT $font $size Tf ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} Td (${_esc(text)}) Tj ET');
    }

    void drawLine(double x1, double y1, double x2, double y2, {double width = 0.5, String rgb = '0.78 0.8 0.85'}) {
      buf.writeln('$rgb RG $width w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
    }

    void drawRect(double x, double y, double w, double h, {String? fillRgb, String? strokeRgb}) {
      if (fillRgb != null) buf.writeln('$fillRgb rg $x $y $w $h re f');
      if (strokeRgb != null) buf.writeln('$strokeRgb RG 0.6 w $x $y $w $h re S');
    }

    double y = 785;
    drawText(48, y, companyName, size: 15, bold: true, rgb: '0.06 0.09 0.16');
    drawText(355, y, 'BANK RECONCILIATION REPORT', size: 11, bold: true, rgb: '0.11 0.31 0.85');
    y -= 16;
    drawText(48, y, 'Account: ${reconciliation.bankAccountCode} ${reconciliation.bankAccountName}  |  CR: ${crNumber ?? "-"}', size: 8.5, rgb: '0.4 0.45 0.52');
    drawText(355, y, 'Ref #: ${reconciliation.reconciliationNumber}  (${reconciliation.status})', size: 9.5, bold: true);
    y -= 14;
    final stDate = reconciliation.statementDate.toIso8601String().split('T').first;
    drawText(355, y, 'Statement Cutoff Date: $stDate', size: 8.5, rgb: '0.35 0.4 0.48');

    y -= 14;
    drawLine(48, y, 547, y, width: 1.0, rgb: '0.11 0.31 0.85');
    y -= 20;

    drawRect(48, y - 40, 499, 52, fillRgb: '0.96 0.97 0.99', strokeRgb: '0.84 0.88 0.94');
    drawText(60, y, 'Statement Ending Balance:', size: 9, bold: true);
    drawText(210, y, 'BHD ${reconciliation.statementBalance.toStringAsFixed(3)}', size: 9.5, bold: true);
    drawText(315, y, 'Cleared Match Net:', size: 9, bold: true);
    drawText(435, y, 'BHD ${reconciliation.clearedBalance.toStringAsFixed(3)}', size: 9.5);
    y -= 16;
    drawText(60, y, 'Book GL (${reconciliation.bankAccountCode}) Balance:', size: 9, bold: true);
    drawText(210, y, 'BHD ${reconciliation.ledgerBalance.toStringAsFixed(3)}', size: 9.5, bold: true);
    drawText(315, y, 'Discrepancy:', size: 9, bold: true);
    drawText(435, y, 'BHD ${reconciliation.difference.toStringAsFixed(3)}', size: 9.5, bold: true, rgb: reconciliation.difference.abs() < 0.001 ? '0.02 0.47 0.34' : '0.8 0.15 0.15');
    y -= 36;

    drawRect(48, y - 5, 499, 18, fillRgb: '0.94 0.96 0.98');
    drawText(54, y, 'DATE', size: 8.5, bold: true);
    drawText(120, y, 'REFERENCE / DESCRIPTION', size: 8.5, bold: true);
    drawText(340, y, 'GL LINK', size: 8.5, bold: true);
    drawText(430, y, 'AMOUNT (BHD)', size: 8.5, bold: true);
    drawText(505, y, 'STATE', size: 8.5, bold: true);
    y -= 20;

    for (final line in reconciliation.lines.take(24)) {
      final d = line.transactionDate.toIso8601String().split('T').first;
      final desc = [if (line.reference != null) line.reference, if (line.description != null) line.description].join(' - ');
      final shortDesc = desc.length > 36 ? '${desc.substring(0, 33)}...' : (desc.isEmpty ? 'Statement Item' : desc);
      drawText(54, y, d, size: 8.5);
      drawText(120, y, shortDesc, size: 8.5);
      drawText(340, y, line.matchedEntryNumber ?? '-', size: 8.5);
      drawText(430, y, line.amount.toStringAsFixed(3), size: 8.5, bold: true);
      drawText(505, y, line.isMatched ? 'MATCHED' : 'OPEN', size: 8, bold: true, rgb: line.isMatched ? '0.02 0.47 0.34' : '0.75 0.4 0.05');
      y -= 15;
      drawLine(48, y + 4, 547, y + 4);
      if (y < 95) break;
    }

    y = (y - 45).clamp(70.0, 260.0);
    drawLine(48, y, 210, y);
    drawText(48, y - 13, 'Prepared By (Accountant)', size: 8, rgb: '0.4 0.45 0.5');
    drawLine(340, y, 520, y);
    drawText(340, y - 13, 'Reviewed & Approved By', size: 8, rgb: '0.4 0.45 0.5');

    return _assemblePdf(buf.toString());
  }

  static Uint8List _assemblePdf(String contentStream) {
    final streamBytes = latin1.encode(contentStream);

    // Assemble PDF objects and exact byte-offset xref table
    final out = StringBuffer();
    final offsets = <int>[];

    void addObj(int id, String body) {
      offsets.add(out.length);
      out.write('$id 0 obj\n$body\nendobj\n');
    }

    out.write('%PDF-1.4\n');
    addObj(1, '<< /Type /Catalog /Pages 2 0 R >>');
    addObj(2, '<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
    addObj(
      3,
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
      '/Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >>',
    );
    addObj(4, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    addObj(5, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>');
    addObj(
      6,
      '<< /Length ${streamBytes.length} >>\nstream\n${latin1.decode(streamBytes)}\nendstream',
    );

    final xrefPos = out.length;
    out.write('xref\n0 ${offsets.length + 1}\n');
    out.write('0000000000 65535 f \n');
    for (final off in offsets) {
      out.write('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    out.write('trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\nstartxref\n$xrefPos\n%%EOF\n');

    return Uint8List.fromList(latin1.encode(out.toString()));
  }
}
