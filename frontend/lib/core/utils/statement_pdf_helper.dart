import 'dart:convert';
import 'dart:typed_data';
import 'currency_formatter.dart';

class StatementTransactionItem {
  final String date;
  final String reference;
  final String description;
  final double debit;
  final double credit;
  final double runningBalance;
  final String status;

  const StatementTransactionItem({
    required this.date,
    required this.reference,
    required this.description,
    required this.debit,
    required this.credit,
    required this.runningBalance,
    required this.status,
  });
}

/// Generates Statement of Accounts documents in pure Dart PDF 1.4 binary and Excel-ready CSV format.
class StatementExportHelper {
  static String _esc(String raw) {
    final ascii = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');
    return ascii
        .replaceAll('\\', r'\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }

  /// Builds a professional, print-ready Statement of Accounts PDF.
  static Uint8List buildStatementPdf({
    required String companyName,
    String? crNumber,
    String? vatNumber,
    required String customerName,
    String? customerPhone,
    String? customerEmail,
    String? customerCr,
    String? customerVat,
    required String dateRangeLabel,
    required double openingBalance,
    required double totalInvoiced,
    required double totalPaid,
    required double closingBalance,
    required List<StatementTransactionItem> transactions,
  }) {
    final buf = StringBuffer();

    void drawText(double x, double y, String text, {double size = 9, bool bold = false}) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('BT $font $size Tf $x ${y.toStringAsFixed(1)} Td (${_esc(text)}) Tj ET');
    }

    void drawLine(double x1, double y1, double x2, double y2, {double width = 0.5}) {
      buf.writeln('$width w $x1 ${y1.toStringAsFixed(1)} m $x2 ${y2.toStringAsFixed(1)} l S');
    }

    double y = 785;

    // Header
    drawText(48, y, companyName, size: 16, bold: true);
    drawText(380, y, 'STATEMENT OF ACCOUNTS', size: 13, bold: true);
    y -= 18;

    drawText(48, y, 'CR: ${crNumber ?? "-"}  |  VAT TRN: ${vatNumber ?? "-"}', size: 9);
    drawText(380, y, 'Period: $dateRangeLabel', size: 9);
    y -= 16;

    drawLine(48, y, 548, y, width: 1.0);
    y -= 18;

    // Customer Information Box
    drawText(48, y, 'Account / Customer Details:', size: 10, bold: true);
    drawText(320, y, 'Statement Summary (BHD):', size: 10, bold: true);
    y -= 14;

    drawText(48, y, 'Name: $customerName', size: 9);
    drawText(320, y, 'Opening Balance: ${CurrencyFormatter.formatBHD(openingBalance)}', size: 9);
    y -= 12;

    if (customerCr != null && customerCr.isNotEmpty) {
      drawText(48, y, 'CR: $customerCr   VAT: ${customerVat ?? "-"}', size: 9);
    } else if (customerPhone != null && customerPhone.isNotEmpty) {
      drawText(48, y, 'Phone: $customerPhone', size: 9);
    }
    drawText(320, y, 'Total Invoiced: ${CurrencyFormatter.formatBHD(totalInvoiced)}', size: 9);
    y -= 12;

    if (customerEmail != null && customerEmail.isNotEmpty) {
      drawText(48, y, 'Email: $customerEmail', size: 9);
    }
    drawText(320, y, 'Total Paid: ${CurrencyFormatter.formatBHD(totalPaid)}', size: 9);
    y -= 14;

    drawText(320, y, 'Net Balance Due: ${CurrencyFormatter.formatBHD(closingBalance)}', size: 10, bold: true);
    y -= 18;

    drawLine(48, y, 548, y, width: 1.0);
    y -= 16;

    // Table Header
    drawText(48, y, 'Date', size: 8.5, bold: true);
    drawText(110, y, 'Reference #', size: 8.5, bold: true);
    drawText(185, y, 'Description / Type', size: 8.5, bold: true);
    drawText(340, y, 'Invoiced (Dr)', size: 8.5, bold: true);
    drawText(420, y, 'Paid (Cr)', size: 8.5, bold: true);
    drawText(490, y, 'Balance (BHD)', size: 8.5, bold: true);
    y -= 8;
    drawLine(48, y, 548, y, width: 0.5);
    y -= 14;

    // Transactions list
    final displayList = transactions.take(35).toList();
    for (final t in displayList) {
      if (y < 60) break;
      drawText(48, y, t.date.length >= 10 ? t.date.substring(0, 10) : t.date, size: 8);
      drawText(110, y, t.reference, size: 8);
      drawText(185, y, t.description.length > 28 ? '${t.description.substring(0, 26)}..' : t.description, size: 8);
      drawText(340, y, t.debit > 0 ? CurrencyFormatter.formatBHD(t.debit, includeSymbol: false) : '-', size: 8);
      drawText(420, y, t.credit > 0 ? CurrencyFormatter.formatBHD(t.credit, includeSymbol: false) : '-', size: 8);
      drawText(490, y, CurrencyFormatter.formatBHD(t.runningBalance, includeSymbol: false), size: 8, bold: true);
      y -= 14;
    }

    y -= 6;
    drawLine(48, y, 548, y, width: 1.0);
    y -= 16;

    // Final Balance Footer
    drawText(48, y, 'Official Customer Statement of Accounts - Apex OS', size: 8);
    drawText(380, y, 'Final Outstanding Balance: ${CurrencyFormatter.formatBHD(closingBalance)}', size: 10, bold: true);

    final streamContent = buf.toString();
    final streamBytes = latin1.encode(streamContent);

    final pdf = StringBuffer();
    pdf.writeln('%PDF-1.4');
    pdf.writeln('1 0 obj');
    pdf.writeln('<< /Type /Catalog /Pages 2 0 R >>');
    pdf.writeln('endobj');
    pdf.writeln('2 0 obj');
    pdf.writeln('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
    pdf.writeln('endobj');
    pdf.writeln('3 0 obj');
    pdf.writeln('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842]');
    pdf.writeln('   /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> >>');
    pdf.writeln('endobj');
    pdf.writeln('4 0 obj');
    pdf.writeln('<< /Length ${streamBytes.length} >>');
    pdf.writeln('stream');
    pdf.write(streamContent);
    pdf.writeln('endstream');
    pdf.writeln('endobj');
    pdf.writeln('5 0 obj');
    pdf.writeln('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    pdf.writeln('endobj');
    pdf.writeln('6 0 obj');
    pdf.writeln('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>');
    pdf.writeln('endobj');

    final bodyStr = pdf.toString();
    final bodyBytes = latin1.encode(bodyStr);

    final offsets = <int>[];
    int cursor = 0;
    final lines = bodyStr.split('\n');
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (RegExp(r'^\d+ 0 obj').hasMatch(line)) {
        offsets.add(cursor);
      }
      cursor += latin1.encode('$line\n').length;
    }

    final xrefBuf = StringBuffer();
    final xrefOffset = bodyBytes.length;
    xrefBuf.writeln('xref');
    xrefBuf.writeln('0 ${offsets.length + 1}');
    xrefBuf.writeln('0000000000 65535 f ');
    for (final off in offsets) {
      xrefBuf.writeln('${off.toString().padLeft(10, '0')} 00000 n ');
    }
    xrefBuf.writeln('trailer');
    xrefBuf.writeln('<< /Size ${offsets.length + 1} /Root 1 0 R >>');
    xrefBuf.writeln('startxref');
    xrefBuf.writeln(xrefOffset);
    xrefBuf.writeln('%%EOF');

    final fullBytes = <int>[
      ...bodyBytes,
      ...latin1.encode(xrefBuf.toString()),
    ];
    return Uint8List.fromList(fullBytes);
  }

  /// Builds an Excel-compatible CSV statement with proper quoting and summary rows.
  static String buildStatementCsv({
    required String companyName,
    required String customerName,
    required String dateRangeLabel,
    required double openingBalance,
    required double totalInvoiced,
    required double totalPaid,
    required double closingBalance,
    required List<StatementTransactionItem> transactions,
  }) {
    final sb = StringBuffer();
    sb.writeln('"STATEMENT OF ACCOUNTS - $companyName"');
    sb.writeln('"Customer:","$customerName"');
    sb.writeln('"Period:","$dateRangeLabel"');
    sb.writeln('"Opening Balance (BHD):","${openingBalance.toStringAsFixed(3)}"');
    sb.writeln('"Total Invoiced (BHD):","${totalInvoiced.toStringAsFixed(3)}"');
    sb.writeln('"Total Paid (BHD):","${totalPaid.toStringAsFixed(3)}"');
    sb.writeln('"Closing Balance (BHD):","${closingBalance.toStringAsFixed(3)}"');
    sb.writeln('');
    sb.writeln('"Date","Reference #","Description","Invoiced / Debit (BHD)","Paid / Credit (BHD)","Running Balance (BHD)","Status"');

    for (final t in transactions) {
      final dateStr = t.date.length >= 10 ? t.date.substring(0, 10) : t.date;
      final debitStr = t.debit > 0 ? t.debit.toStringAsFixed(3) : '0.000';
      final creditStr = t.credit > 0 ? t.credit.toStringAsFixed(3) : '0.000';
      final balStr = t.runningBalance.toStringAsFixed(3);
      final desc = t.description.replaceAll('"', '""');
      sb.writeln('"$dateStr","${t.reference}","$desc","$debitStr","$creditStr","$balStr","${t.status}"');
    }

    sb.writeln('');
    sb.writeln('"TOTALS","","","${totalInvoiced.toStringAsFixed(3)}","${totalPaid.toStringAsFixed(3)}","${closingBalance.toStringAsFixed(3)}",""');

    return '\uFEFF${sb.toString()}';
  }
}
