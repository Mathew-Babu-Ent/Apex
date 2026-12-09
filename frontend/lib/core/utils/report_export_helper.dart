import 'dart:convert';
import 'dart:typed_data';
import 'xlsx_export_helper.dart';

class ReportExportColumn {
  final String title;
  final bool isNumeric;

  const ReportExportColumn(this.title, {this.isNumeric = false});
}

class ReportExportRow {
  final List<String> labelAndValues;
  final List<double?> numericValues;
  final int indentLevel;
  final bool isGroup;
  final bool isTotal;
  final bool isGrandTotal;

  const ReportExportRow({
    required this.labelAndValues,
    this.numericValues = const [],
    this.indentLevel = 0,
    this.isGroup = false,
    this.isTotal = false,
    this.isGrandTotal = false,
  });
}

class ReportExportDocument {
  final String companyName;
  final String? crNumber;
  final String? vatNumber;
  final String reportTitle;
  final String periodLabel;
  final String? subtitle;
  final String? verificationBanner;
  final List<ReportExportColumn> columns;
  final List<ReportExportRow> rows;

  const ReportExportDocument({
    required this.companyName,
    this.crNumber,
    this.vatNumber,
    required this.reportTitle,
    required this.periodLabel,
    this.subtitle,
    this.verificationBanner,
    required this.columns,
    required this.rows,
  });
}

/// Builds clean RFC-4180 CSV, native `.xlsx`, and multi-page PDF 1.4 exports
/// for Profit & Loss, Trial Balance, and Balance Sheet.
class ReportExportHelper {
  static String _csvCell(String raw) {
    final safe = raw.replaceAll('"', '""');
    return '"$safe"';
  }

  /// Generates a UTF-8 CSV document preserving hierarchy indentation and totals.
  static String buildCsv(ReportExportDocument doc) {
    final buf = StringBuffer();
    buf.writeln(_csvCell(doc.companyName));
    buf.writeln(_csvCell(doc.reportTitle));
    buf.writeln(_csvCell('Period / As Of: ${doc.periodLabel}'));
    if (doc.subtitle != null && doc.subtitle!.isNotEmpty) {
      buf.writeln(_csvCell(doc.subtitle!));
    }
    if (doc.verificationBanner != null && doc.verificationBanner!.isNotEmpty) {
      buf.writeln(_csvCell(doc.verificationBanner!));
    }
    buf.writeln('');

    buf.writeln(doc.columns.map((c) => _csvCell(c.title)).join(','));
    for (final row in doc.rows) {
      final padded = List<String>.from(row.labelAndValues);
      if (padded.isNotEmpty && row.indentLevel > 0) {
        padded[0] = '${'  ' * row.indentLevel}${padded[0]}';
      }
      buf.writeln(padded.map(_csvCell).join(','));
    }
    return buf.toString();
  }

  /// Generates a native OpenXML `.xlsx` workbook preserving numeric BHD formatting and totals.
  static Uint8List buildXlsx(ReportExportDocument doc) {
    final rows = <List<XlsxCell>>[
      [XlsxCell(doc.companyName, styleIndex: 1)],
      [XlsxCell(doc.reportTitle, styleIndex: 1)],
      [XlsxCell('Period / As Of: ${doc.periodLabel}', styleIndex: 0)],
      if (doc.subtitle != null && doc.subtitle!.isNotEmpty)
        [XlsxCell(doc.subtitle!, styleIndex: 0)],
      if (doc.verificationBanner != null && doc.verificationBanner!.isNotEmpty)
        [XlsxCell(doc.verificationBanner!, styleIndex: 1)],
      [],
      doc.columns.map((c) => XlsxCell(c.title, styleIndex: 1)).toList(),
    ];

    for (final row in doc.rows) {
      final cells = <XlsxCell>[];
      for (int i = 0; i < doc.columns.length; i++) {
        final isBold = row.isGroup || row.isTotal || row.isGrandTotal;
        final textVal = i < row.labelAndValues.length ? row.labelAndValues[i] : '';
        if (i == 0) {
          final prefix = row.indentLevel > 0 ? '  ' * row.indentLevel : '';
          cells.add(XlsxCell('$prefix$textVal', styleIndex: isBold ? 1 : 0));
        } else if (doc.columns[i].isNumeric &&
            i - 1 < row.numericValues.length &&
            row.numericValues[i - 1] != null) {
          cells.add(XlsxCell(row.numericValues[i - 1], styleIndex: isBold ? 1 : 2));
        } else {
          cells.add(XlsxCell(textVal, styleIndex: isBold ? 1 : 0));
        }
      }
      rows.add(cells);
    }

    final widths = <double>[
      42,
      for (int i = 1; i < doc.columns.length; i++) 18,
    ];

    return XlsxExportHelper.buildWorkbook([
      XlsxSheetSpec(
        name: doc.reportTitle.replaceAll('&', 'and').substring(0, doc.reportTitle.replaceAll('&', 'and').length.clamp(1, 31)),
        rows: rows,
        columnWidths: widths,
      ),
    ]);
  }

  static String _pdfEsc(String raw) {
    final ascii = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '?');
    return ascii
        .replaceAll('\\', r'\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }

  /// Generates a multi-page, print-ready PDF 1.4 binary document.
  static Uint8List buildPdf(ReportExportDocument doc) {
    final colCount = doc.columns.length.clamp(2, 7);
    const double left = 40;
    const double right = 555;
    const double labelWidth = 225;
    final double numericColWidth = (right - left - labelWidth) / (colCount - 1);

    final pages = <String>[];
    var buf = StringBuffer();
    double y = 785;
    int pageNum = 1;

    void drawText(double x, double yPos, String text, {double size = 8.5, bool bold = false}) {
      final font = bold ? '/F2' : '/F1';
      buf.writeln('BT $font $size Tf ${x.toStringAsFixed(1)} ${yPos.toStringAsFixed(1)} Td (${_pdfEsc(text)}) Tj ET');
    }

    void drawLine(double x1, double y1, double x2, double y2, {double width = 0.5}) {
      buf.writeln('$width w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
    }

    void startHeader({required bool firstPage}) {
      y = 788;
      drawText(left, y, doc.companyName, size: 14, bold: true);
      drawText(365, y, doc.reportTitle.toUpperCase(), size: 12, bold: true);
      y -= 15;
      drawText(left, y, 'CR: ${doc.crNumber ?? "-"}  |  VAT TRN: ${doc.vatNumber ?? "-"}', size: 8);
      drawText(365, y, doc.periodLabel, size: 8.5, bold: true);
      y -= 12;
      if (firstPage && doc.subtitle != null && doc.subtitle!.isNotEmpty) {
        drawText(left, y, doc.subtitle!, size: 8);
        y -= 12;
      }
      if (firstPage && doc.verificationBanner != null && doc.verificationBanner!.isNotEmpty) {
        drawText(left, y, doc.verificationBanner!, size: 8, bold: true);
        y -= 12;
      }
      drawLine(left, y, right, y, width: 0.9);
      y -= 14;

      // Table column headers
      drawText(left, y, doc.columns[0].title, size: 8, bold: true);
      for (int c = 1; c < colCount; c++) {
        final colX = left + labelWidth + (c - 1) * numericColWidth;
        final headerText = doc.columns[c].title;
        final truncated = headerText.length > 16 ? '${headerText.substring(0, 15)}.' : headerText;
        drawText(colX, y, truncated, size: 7.5, bold: true);
      }
      y -= 6;
      drawLine(left, y, right, y, width: 0.6);
      y -= 13;
    }

    void finishPage() {
      drawLine(left, 38, right, 38, width: 0.4);
      drawText(left, 26, 'Generated by Apex Financial OS', size: 7.5);
      drawText(505, 26, 'Page $pageNum', size: 7.5);
      pages.add(buf.toString());
      buf = StringBuffer();
      pageNum++;
    }

    startHeader(firstPage: true);

    for (final row in doc.rows) {
      if (y < 58) {
        finishPage();
        startHeader(firstPage: false);
      }
      final bold = row.isGroup || row.isTotal || row.isGrandTotal;
      if (row.isTotal || row.isGrandTotal) {
        drawLine(left, y + 9, right, y + 9, width: row.isGrandTotal ? 0.9 : 0.4);
      }
      final indent = (row.indentLevel * 9).toDouble();
      final rawLabel = row.labelAndValues.isNotEmpty ? row.labelAndValues[0] : '';
      final maxChars = (46 - row.indentLevel * 2).clamp(16, 46);
      final label = rawLabel.length > maxChars ? '${rawLabel.substring(0, maxChars - 2)}..' : rawLabel;
      drawText(left + indent, y, label, size: bold ? 8.2 : 8.0, bold: bold);

      for (int c = 1; c < colCount; c++) {
        final colX = left + labelWidth + (c - 1) * numericColWidth;
        final val = c < row.labelAndValues.length ? row.labelAndValues[c] : '';
        drawText(colX, y, val, size: bold ? 8.2 : 8.0, bold: bold);
      }

      if (row.isGrandTotal) {
        drawLine(left, y - 4, right, y - 4, width: 1.0);
      }
      y -= row.isGrandTotal ? 16 : 13;
    }

    finishPage();

    // Assemble multi-page PDF 1.4 objects
    final out = StringBuffer();
    out.writeln('%PDF-1.4');
    final offsets = <int>[0];

    void writeObj(int id, String body) {
      offsets.add(utf8.encode(out.toString()).length);
      out.writeln('$id 0 obj');
      out.writeln(body);
      out.writeln('endobj');
    }

    final pageObjIds = <int>[];
    // Object 1: Catalog, 2: Pages, 3: F1, 4: F2, then 2 objects per page (page + content)
    for (int i = 0; i < pages.length; i++) {
      pageObjIds.add(5 + i * 2);
    }

    writeObj(1, '<< /Type /Catalog /Pages 2 0 R >>');
    writeObj(2, '<< /Type /Pages /Kids [${pageObjIds.map((id) => '$id 0 R').join(' ')}] /Count ${pages.length} >>');
    writeObj(3, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    writeObj(4, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>');

    for (int i = 0; i < pages.length; i++) {
      final pageId = 5 + i * 2;
      final contentId = pageId + 1;
      final stream = pages[i];
      writeObj(
        pageId,
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents $contentId 0 R >>',
      );
      writeObj(contentId, '<< /Length ${utf8.encode(stream).length} >>\nstream\n$stream\nendstream');
    }

    final xrefStart = utf8.encode(out.toString()).length;
    out.writeln('xref');
    out.writeln('0 ${offsets.length}');
    out.writeln('0000000000 65535 f ');
    for (int i = 1; i < offsets.length; i++) {
      out.writeln('${offsets[i].toString().padLeft(10, '0')} 00000 n ');
    }
    out.writeln('trailer');
    out.writeln('<< /Size ${offsets.length} /Root 1 0 R >>');
    out.writeln('startxref');
    out.writeln('$xrefStart');
    out.writeln('%%EOF');

    return Uint8List.fromList(utf8.encode(out.toString()));
  }
}
