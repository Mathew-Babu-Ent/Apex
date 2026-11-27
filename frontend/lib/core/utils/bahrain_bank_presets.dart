/// Normalization helpers for Bahrain Bank CSV Exports & Messy Spreadsheet Uploads.
/// Converts regional Bahrain bank formats (NBB, BBK, AUB, KFH, ila/BenefitPay)
/// into canonical `Date,Reference,Description,Amount` CSV accepted by Apex Bank Reconciliation.
class BahrainBankPresetHelper {
  static const List<String> presetIds = [
    'AUTO',
    'NBB',
    'BBK',
    'AUB',
    'KFH',
    'ILA_BENEFIT',
  ];

  static String labelFor(String presetId) {
    switch (presetId) {
      case 'NBB':
        return 'NBB (National Bank of Bahrain)';
      case 'BBK':
        return 'BBK (Bank of Bahrain & Kuwait)';
      case 'AUB':
        return 'Ahli United Bank (AUB)';
      case 'KFH':
        return 'Kuwait Finance House (KFH)';
      case 'ILA_BENEFIT':
        return 'ila Bank / BenefitPay Settlement';
      default:
        return 'Auto-Detect (Standard CSV / OFX)';
    }
  }

  /// Parses multi-line CSV supporting quoted commas and CR/LF.
  static List<List<String>> parseCsvRows(String rawCsv) {
    final rows = <List<String>>[];
    final currentRow = <String>[];
    final currentCell = StringBuffer();
    bool inQuotes = false;

    final normalized = rawCsv.replaceFirst('\uFEFF', '');
    for (int i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < normalized.length && normalized[i + 1] == '"') {
          currentCell.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        currentRow.add(currentCell.toString().trim());
        currentCell.clear();
      } else if ((ch == '\n' || ch == '\r') && !inQuotes) {
        if (ch == '\r' && i + 1 < normalized.length && normalized[i + 1] == '\n') {
          i++;
        }
        currentRow.add(currentCell.toString().trim());
        currentCell.clear();
        if (currentRow.any((c) => c.isNotEmpty)) {
          rows.add(List<String>.from(currentRow));
        }
        currentRow.clear();
      } else {
        currentCell.write(ch);
      }
    }
    if (currentCell.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(currentCell.toString().trim());
      if (currentRow.any((c) => c.isNotEmpty)) {
        rows.add(currentRow);
      }
    }
    return rows;
  }

  /// Normalizes Bahrain date formats (`DD/MM/YYYY`, `DD-MM-YYYY`, `YYYY/MM/DD`, `YYYY-MM-DD`) to `YYYY-MM-DD`.
  static String normalizeDate(String raw) {
    final s = raw.trim().split(' ').first;
    final ymd = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(s);
    if (ymd != null) {
      return '${ymd.group(1)}-${ymd.group(2)!.padLeft(2, '0')}-${ymd.group(3)!.padLeft(2, '0')}';
    }
    final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(s);
    if (dmy != null) {
      return '${dmy.group(3)}-${dmy.group(2)!.padLeft(2, '0')}-${dmy.group(1)!.padLeft(2, '0')}';
    }
    return s;
  }

  static double parseBhdNumber(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'BHD', caseSensitive: false), '')
        .replaceAll(',', '')
        .trim();
    if (cleaned.startsWith('(') && cleaned.endsWith(')')) {
      final inner = cleaned.substring(1, cleaned.length - 1);
      return -(double.tryParse(inner) ?? 0.0);
    }
    return double.tryParse(cleaned) ?? 0.0;
  }

  /// Converts split Debit/Credit or bank-specific CSV headers into canonical `Date,Reference,Description,Amount`.
  /// Leaves OFX/QFX XML/SGML untouched when detected.
  static String normalizeStatementToCanonicalCsv(String rawContent, {String preset = 'AUTO'}) {
    final trimmed = rawContent.trim();
    if (trimmed.isEmpty) return trimmed;
    final upper = trimmed.toUpperCase();
    if (upper.contains('<OFX>') || upper.contains('OFXHEADER:') || upper.contains('<STMTTRN>')) {
      return trimmed;
    }

    final rows = parseCsvRows(trimmed);
    if (rows.length < 2) return trimmed;

    final headers = rows.first.map((h) => h.toLowerCase()).toList();
    int findCol(List<String> candidates) {
      for (final c in candidates) {
        final idx = headers.indexWhere((h) => h == c || h.contains(c));
        if (idx >= 0) return idx;
      }
      return -1;
    }

    final dateIdx = findCol(['transaction date', 'value date', 'posting date', 'date']);
    final refIdx = findCol(['reference', 'ref no', 'ref#', 'cheque', 'utr', 'id', 'ref']);
    final descIdx = findCol(['description', 'narration', 'particulars', 'details', 'merchant', 'memo']);
    final amtIdx = findCol(['amount', 'net amount', 'bhd', 'value']);
    final debitIdx = findCol(['debit', 'withdrawal', 'dr', 'paid out', 'outflow']);
    final creditIdx = findCol(['credit', 'deposit', 'cr', 'paid in', 'inflow']);

    if (dateIdx < 0 && amtIdx < 0 && debitIdx < 0 && creditIdx < 0) {
      return trimmed;
    }

    final buf = StringBuffer('Date,Reference,Description,Amount\n');
    for (int r = 1; r < rows.length; r++) {
      final row = rows[r];
      String cell(int i) => (i >= 0 && i < row.length) ? row[i] : '';

      final dateRaw = cell(dateIdx >= 0 ? dateIdx : 0);
      final dateIso = normalizeDate(dateRaw);
      final ref = cell(refIdx).replaceAll('"', '""');
      final desc = (cell(descIdx).isNotEmpty ? cell(descIdx) : 'Bank transaction ($preset)').replaceAll('"', '""');

      double signedAmt = 0.0;
      if (amtIdx >= 0 && cell(amtIdx).isNotEmpty) {
        signedAmt = parseBhdNumber(cell(amtIdx));
      } else {
        final dr = parseBhdNumber(cell(debitIdx));
        final cr = parseBhdNumber(cell(creditIdx));
        signedAmt = cr - dr;
      }

      if (dateIso.isEmpty || signedAmt == 0.0) continue;
      buf.writeln('$dateIso,"$ref","$desc",${signedAmt.toStringAsFixed(3)}');
    }
    return buf.toString().trim();
  }
}
