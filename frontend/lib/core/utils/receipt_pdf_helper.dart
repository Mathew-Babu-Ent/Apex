import 'dart:convert';
import 'dart:typed_data';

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
  }) {
    final buf = StringBuffer();

    void drawText(double x, double y, String text, {double size = 10, bool bold = false}) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('BT $font $size Tf $x ${y.toStringAsFixed(1)} Td (${_esc(text)}) Tj ET');
    }

    double y = 785;
    drawText(48, y, companyName, size: 16, bold: true);
    drawText(400, y, documentTitle, size: 13, bold: true);
    y -= 18;
    drawText(48, y, 'CR: ${crNumber ?? "-"}   VAT TRN: ${vatNumber ?? "-"}', size: 9);
    drawText(400, y, 'Ref #: $documentNumber', size: 10, bold: true);
    y -= 14;
    drawText(48, y, 'Customer / Party: $partyLabel', size: 10);
    drawText(400, y, 'Date: $dateStr', size: 9);
    y -= 14;
    drawText(48, y, 'Payment Method: $paymentMethod', size: 9);

    y -= 14;
    buf.writeln('0.8 w 48 ${y.toStringAsFixed(1)} m 548 ${y.toStringAsFixed(1)} l S');
    y -= 16;

    // Table header
    drawText(48, y, 'ITEM / DESCRIPTION', size: 9, bold: true);
    drawText(330, y, 'QTY', size: 9, bold: true);
    drawText(400, y, 'PRICE (BHD)', size: 9, bold: true);
    drawText(485, y, 'TOTAL (BHD)', size: 9, bold: true);
    y -= 8;
    buf.writeln('0.5 w 48 ${y.toStringAsFixed(1)} m 548 ${y.toStringAsFixed(1)} l S');
    y -= 16;

    for (final line in lines.take(24)) {
      final desc = line.description.length > 42
          ? '${line.description.substring(0, 39)}...'
          : line.description;
      drawText(48, y, desc, size: 9.5);
      drawText(330, y, line.quantity.toStringAsFixed(line.quantity == line.quantity.roundToDouble() ? 0 : 2), size: 9.5);
      drawText(400, y, line.unitPrice.toStringAsFixed(3), size: 9.5);
      drawText(485, y, line.lineTotal.toStringAsFixed(3), size: 9.5);
      y -= 15;
    }

    y -= 8;
    buf.writeln('0.5 w 48 ${y.toStringAsFixed(1)} m 548 ${y.toStringAsFixed(1)} l S');
    y -= 18;

    drawText(360, y, 'Subtotal (Excl. VAT):', size: 10);
    drawText(485, y, 'BHD ${subtotal.toStringAsFixed(3)}', size: 10);
    y -= 15;
    drawText(360, y, 'VAT (10% Standard):', size: 10);
    drawText(485, y, 'BHD ${taxTotal.toStringAsFixed(3)}', size: 10);
    y -= 18;
    drawText(360, y, 'TOTAL AMOUNT:', size: 11, bold: true);
    drawText(485, y, 'BHD ${total.toStringAsFixed(3)}', size: 11, bold: true);

    if (bankDetails != null && bankDetails.trim().isNotEmpty) {
      y -= 24;
      drawText(48, y, 'Bank Wire Transfer Details:', size: 9, bold: true);
      y -= 12;
      drawText(48, y, bankDetails.trim(), size: 8.5);
    }

    if (notes != null && notes.trim().isNotEmpty) {
      y -= 22;
      drawText(48, y, 'Notes: $notes', size: 9);
    }

    final streamBytes = latin1.encode(buf.toString());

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
