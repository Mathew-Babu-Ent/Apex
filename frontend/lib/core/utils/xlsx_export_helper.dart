import 'dart:convert';
import 'dart:typed_data';
import 'statement_pdf_helper.dart';

/// Represents a tabular worksheet for native `.xlsx` workbook generation.
class XlsxSheetSpec {
  final String name;
  final List<List<XlsxCell>> rows;
  final List<double>? columnWidths;

  const XlsxSheetSpec({
    required this.name,
    required this.rows,
    this.columnWidths,
  });
}

class XlsxCell {
  final Object? value;
  final int styleIndex;

  const XlsxCell(this.value, {this.styleIndex = 0});
}

/// Pure-Dart OpenXML (`.xlsx`) workbook builder & XML spreadsheet row parser.
/// Generates native multi-sheet Excel `.xlsx` files with bold header styling,
/// 3-decimal BHD numeric cells (`#,##0.000`), and full Unicode/Arabic UTF-8 support.
class XlsxExportHelper {
  static final List<int> _crcTable = _buildCrc32Table();

  static List<int> _buildCrc32Table() {
    final table = List<int>.filled(256, 0);
    for (int i = 0; i < 256; i++) {
      int c = i;
      for (int k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[i] = c;
    }
    return table;
  }

  static int _crc32(List<int> bytes) {
    int crc = 0xFFFFFFFF;
    for (final b in bytes) {
      crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static String _escapeXml(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static String _colName(int colIndex) {
    var n = colIndex + 1;
    final sb = StringBuffer();
    while (n > 0) {
      final rem = (n - 1) % 26;
      sb.writeCharCode(65 + rem);
      n = (n - 1) ~/ 26;
    }
    return sb.toString().split('').reversed.join();
  }

  static String _sanitizeSheetName(String raw, int index) {
    final cleaned = raw.replaceAll(RegExp(r'[:\\/?*\[\]]'), ' ').trim();
    if (cleaned.isEmpty) return 'Sheet${index + 1}';
    return cleaned.length > 31 ? cleaned.substring(0, 31).trim() : cleaned;
  }

  /// Generates a valid `.xlsx` workbook byte array from one or more sheets.
  static Uint8List buildWorkbook(List<XlsxSheetSpec> sheets) {
    assert(sheets.isNotEmpty, 'At least one worksheet is required.');
    final files = <({String path, Uint8List bytes})>[];

    final sheetOverrides = StringBuffer();
    final workbookSheets = StringBuffer();
    final workbookRels = StringBuffer();

    for (int i = 0; i < sheets.length; i++) {
      final sheetNum = i + 1;
      final safeName = _escapeXml(_sanitizeSheetName(sheets[i].name, i));
      sheetOverrides.writeln(
        '  <Override PartName="/xl/worksheets/sheet$sheetNum.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
      );
      workbookSheets.writeln(
        '    <sheet name="$safeName" sheetId="$sheetNum" r:id="rId$sheetNum"/>',
      );
      workbookRels.writeln(
        '  <Relationship Id="rId$sheetNum" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$sheetNum.xml"/>',
      );
      files.add((
        path: 'xl/worksheets/sheet$sheetNum.xml',
        bytes: utf8.encode(_buildSheetXml(sheets[i])),
      ));
    }

    final stylesRelId = 'rId${sheets.length + 1}';
    workbookRels.writeln(
      '  <Relationship Id="$stylesRelId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
    );

    final contentTypes = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
$sheetOverrides</Types>''';

    const rootRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''';

    final wbXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
$workbookSheets  </sheets>
</workbook>''';

    final wbRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
$workbookRels</Relationships>''';

    const stylesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <numFmts count="1">
    <numFmt numFmtId="164" formatCode="#,##0.000"/>
  </numFmts>
  <fonts count="3">
    <font><sz val="11"/><name val="Calibri"/></font>
    <font><b/><sz val="13"/><color rgb="FF0F172A"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
  </fonts>
  <fills count="4">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF0F172A"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFF1F5F9"/></patternFill></fill>
  </fills>
  <borders count="2">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border><top style="thin"><color rgb="FFCBD5E1"/></top><bottom style="double"><color rgb="FF0F172A"/></bottom></border>
  </borders>
  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
  <cellXfs count="5">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>
    <xf numFmtId="0" fontId="2" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>
    <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyAlignment="1"><alignment horizontal="right"/></xf>
    <xf numFmtId="164" fontId="1" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right"/></xf>
  </cellXfs>
</styleSheet>''';

    files.insertAll(0, [
      (path: '[Content_Types].xml', bytes: utf8.encode(contentTypes)),
      (path: '_rels/.rels', bytes: utf8.encode(rootRels)),
      (path: 'xl/workbook.xml', bytes: utf8.encode(wbXml)),
      (path: 'xl/_rels/workbook.xml.rels', bytes: utf8.encode(wbRelsXml)),
      (path: 'xl/styles.xml', bytes: utf8.encode(stylesXml)),
    ]);

    return _buildZipStoreArchive(files);
  }

  static String _buildSheetXml(XlsxSheetSpec sheet) {
    final sb = StringBuffer();
    sb.writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    sb.writeln('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');

    if (sheet.columnWidths != null && sheet.columnWidths!.isNotEmpty) {
      sb.writeln('  <cols>');
      for (int i = 0; i < sheet.columnWidths!.length; i++) {
        final col = i + 1;
        final w = sheet.columnWidths![i].toStringAsFixed(1);
        sb.writeln('    <col min="$col" max="$col" width="$w" customWidth="1"/>');
      }
      sb.writeln('  </cols>');
    }

    sb.writeln('  <sheetData>');
    for (int r = 0; r < sheet.rows.length; r++) {
      final rowNum = r + 1;
      final rowCells = sheet.rows[r];
      sb.writeln('    <row r="$rowNum">');
      for (int c = 0; c < rowCells.length; c++) {
        final cell = rowCells[c];
        final ref = '${_colName(c)}$rowNum';
        final val = cell.value;
        if (val == null) continue;
        if (val is num && val.isFinite) {
          final styleAttr = cell.styleIndex > 0 ? ' s="${cell.styleIndex}"' : '';
          sb.write('      <c r="$ref"$styleAttr><v>$val</v></c>');
        } else {
          final styleAttr = cell.styleIndex > 0 ? ' s="${cell.styleIndex}"' : '';
          final safeText = _escapeXml(val.toString());
          sb.write('      <c r="$ref" t="inlineStr"$styleAttr><is><t xml:space="preserve">$safeText</t></is></c>');
        }
        sb.writeln();
      }
      sb.writeln('    </row>');
    }
    sb.writeln('  </sheetData>');
    sb.writeln('</worksheet>');
    return sb.toString();
  }

  /// Packs entries into a valid ZIP archive using uncompressed Store (method 0) with CRC-32.
  static Uint8List _buildZipStoreArchive(List<({String path, Uint8List bytes})> entries) {
    final out = BytesBuilder();
    final centralDir = BytesBuilder();

    for (final entry in entries) {
      final nameBytes = utf8.encode(entry.path);
      final data = entry.bytes;
      final crc = _crc32(data);
      final localOffset = out.length;

      // Local File Header (30 bytes + filename)
      final lh = ByteData(30);
      lh.setUint32(0, 0x04034B50, Endian.little);
      lh.setUint16(4, 20, Endian.little); // version needed 2.0
      lh.setUint16(6, 0x0800, Endian.little); // UTF-8 flag
      lh.setUint16(8, 0, Endian.little); // Store method
      lh.setUint16(10, 0, Endian.little);
      lh.setUint16(12, 0x5421, Endian.little);
      lh.setUint32(14, crc, Endian.little);
      lh.setUint32(18, data.length, Endian.little);
      lh.setUint32(22, data.length, Endian.little);
      lh.setUint16(26, nameBytes.length, Endian.little);
      lh.setUint16(28, 0, Endian.little);
      out.add(lh.buffer.asUint8List());
      out.add(nameBytes);
      out.add(data);

      // Central Directory File Header (46 bytes + filename)
      final cd = ByteData(46);
      cd.setUint32(0, 0x02014B50, Endian.little);
      cd.setUint16(4, 20, Endian.little);
      cd.setUint16(6, 20, Endian.little);
      cd.setUint16(8, 0x0800, Endian.little);
      cd.setUint16(10, 0, Endian.little);
      cd.setUint16(12, 0, Endian.little);
      cd.setUint16(14, 0x5421, Endian.little);
      cd.setUint32(16, crc, Endian.little);
      cd.setUint32(20, data.length, Endian.little);
      cd.setUint32(24, data.length, Endian.little);
      cd.setUint16(28, nameBytes.length, Endian.little);
      cd.setUint16(30, 0, Endian.little);
      cd.setUint16(32, 0, Endian.little);
      cd.setUint16(34, 0, Endian.little);
      cd.setUint16(36, 0, Endian.little);
      cd.setUint32(38, 0, Endian.little);
      cd.setUint32(42, localOffset, Endian.little);
      centralDir.add(cd.buffer.asUint8List());
      centralDir.add(nameBytes);
    }

    final cdOffset = out.length;
    final cdBytes = centralDir.toBytes();
    out.add(cdBytes);

    final eocd = ByteData(22);
    eocd.setUint32(0, 0x06054B50, Endian.little);
    eocd.setUint16(4, 0, Endian.little);
    eocd.setUint16(6, 0, Endian.little);
    eocd.setUint16(8, entries.length, Endian.little);
    eocd.setUint16(10, entries.length, Endian.little);
    eocd.setUint32(12, cdBytes.length, Endian.little);
    eocd.setUint32(16, cdOffset, Endian.little);
    eocd.setUint16(20, 0, Endian.little);
    out.add(eocd.buffer.asUint8List());

    return out.toBytes();
  }

  /// Generates a native `.xlsx` Customer Statement of Accounts workbook.
  static Uint8List buildStatementXlsx({
    required String companyName,
    required String customerName,
    required String dateRangeLabel,
    required double openingBalance,
    required double totalInvoiced,
    required double totalPaid,
    required double closingBalance,
    required List<StatementTransactionItem> transactions,
  }) {
    final rows = <List<XlsxCell>>[
      [XlsxCell('STATEMENT OF ACCOUNTS — $companyName', styleIndex: 1)],
      [const XlsxCell('Customer'), XlsxCell(customerName)],
      [const XlsxCell('Period'), XlsxCell(dateRangeLabel)],
      [const XlsxCell('Opening Balance (BHD)'), XlsxCell(openingBalance, styleIndex: 3)],
      [const XlsxCell('Total Invoiced (BHD)'), XlsxCell(totalInvoiced, styleIndex: 3)],
      [const XlsxCell('Total Paid (BHD)'), XlsxCell(totalPaid, styleIndex: 3)],
      [const XlsxCell('Closing Balance (BHD)'), XlsxCell(closingBalance, styleIndex: 4)],
      const [],
      const [
        XlsxCell('Date', styleIndex: 2),
        XlsxCell('Reference #', styleIndex: 2),
        XlsxCell('Description', styleIndex: 2),
        XlsxCell('Invoiced / Debit (BHD)', styleIndex: 2),
        XlsxCell('Paid / Credit (BHD)', styleIndex: 2),
        XlsxCell('Running Balance (BHD)', styleIndex: 2),
        XlsxCell('Status', styleIndex: 2),
      ],
    ];

    for (final t in transactions) {
      final dateStr = t.date.length >= 10 ? t.date.substring(0, 10) : t.date;
      rows.add([
        XlsxCell(dateStr),
        XlsxCell(t.reference),
        XlsxCell(t.description),
        XlsxCell(t.debit, styleIndex: 3),
        XlsxCell(t.credit, styleIndex: 3),
        XlsxCell(t.runningBalance, styleIndex: 3),
        XlsxCell(t.status),
      ]);
    }

    rows.add(const []);
    rows.add([
      const XlsxCell('TOTALS', styleIndex: 1),
      const XlsxCell(''),
      const XlsxCell(''),
      XlsxCell(totalInvoiced, styleIndex: 4),
      XlsxCell(totalPaid, styleIndex: 4),
      XlsxCell(closingBalance, styleIndex: 4),
      const XlsxCell(''),
    ]);

    return buildWorkbook([
      XlsxSheetSpec(
        name: 'Statement of Accounts',
        rows: rows,
        columnWidths: const [14, 18, 36, 20, 20, 22, 14],
      ),
    ]);
  }

  /// Extracts sheet rows from OpenXML `sheetXml` (and optional `sharedStringsXml`) into CSV lines.
  static String sheetXmlToCsv({
    required String sheetXml,
    String? sharedStringsXml,
  }) {
    final sharedStrings = <String>[];
    if (sharedStringsXml != null && sharedStringsXml.isNotEmpty) {
      final siReg = RegExp(r'<si\b[^>]*>(.*?)</si>', dotAll: true);
      final tReg = RegExp(r'<t\b[^>]*>(.*?)</t>', dotAll: true);
      for (final si in siReg.allMatches(sharedStringsXml)) {
        final combined = tReg.allMatches(si.group(1) ?? '').map((m) => _unescapeXml(m.group(1) ?? '')).join();
        sharedStrings.add(combined);
      }
    }

    final out = StringBuffer();
    final rowReg = RegExp(r'<row\b[^>]*>(.*?)</row>', dotAll: true);
    final cellReg = RegExp(r'<c\b([^>]*)>(.*?)</c>', dotAll: true);

    for (final rowMatch in rowReg.allMatches(sheetXml)) {
      final cells = <int, String>{};
      int maxCol = -1;
      for (final cMatch in cellReg.allMatches(rowMatch.group(1) ?? '')) {
        final attrs = cMatch.group(1) ?? '';
        final body = cMatch.group(2) ?? '';
        final refMatch = RegExp(r'r="([A-Z]+)\d+"').firstMatch(attrs);
        final colIdx = refMatch != null ? _colRefToIndex(refMatch.group(1)!) : (maxCol + 1);
        if (colIdx > maxCol) maxCol = colIdx;

        final typeMatch = RegExp(r't="([^"]+)"').firstMatch(attrs);
        final cellType = typeMatch?.group(1) ?? '';

        String value = '';
        if (cellType == 'inlineStr') {
          final tMatch = RegExp(r'<t\b[^>]*>(.*?)</t>', dotAll: true).firstMatch(body);
          value = _unescapeXml(tMatch?.group(1) ?? '');
        } else {
          final vMatch = RegExp(r'<v\b[^>]*>(.*?)</v>', dotAll: true).firstMatch(body);
          final rawV = vMatch?.group(1) ?? '';
          if (cellType == 's') {
            final idx = int.tryParse(rawV) ?? -1;
            value = (idx >= 0 && idx < sharedStrings.length) ? sharedStrings[idx] : '';
          } else {
            value = _unescapeXml(rawV);
          }
        }
        cells[colIdx] = value;
      }

      if (maxCol < 0) continue;
      final rowValues = List<String>.generate(maxCol + 1, (idx) {
        final v = (cells[idx] ?? '').replaceAll('"', '""');
        return v.contains(',') || v.contains('"') || v.contains('\n') ? '"$v"' : v;
      });
      if (rowValues.any((cell) => cell.trim().isNotEmpty)) {
        out.writeln(rowValues.join(','));
      }
    }

    return out.toString();
  }

  static int _colRefToIndex(String colLetters) {
    int sum = 0;
    for (int i = 0; i < colLetters.length; i++) {
      sum = sum * 26 + (colLetters.codeUnitAt(i) - 64);
    }
    return sum - 1;
  }

  static String _unescapeXml(String raw) {
    return raw
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }
}
