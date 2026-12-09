import 'package:frontend/core/database/local_repository.dart';
import 'package:frontend/core/database/outbox_repository.dart';
import 'sim_context.dart';

/// Exact integer-fils arithmetic helper (1.000 BHD = 1000 fils).
/// Never uses IEEE-754 floating-point math for BHD currency comparisons.
class Fils {
  static final RegExp _decimalPattern = RegExp(r'^([+-])?(\d+)(?:\.(\d+))?$');

  static int parse(Object? raw) {
    if (raw == null) {
      throw const FormatException('Cannot parse null as BHD fils');
    }
    if (raw is int) return raw * 1000;
    final str = raw is double ? raw.toStringAsFixed(3) : raw.toString().trim();
    if (str.isEmpty) {
      throw const FormatException('Cannot parse empty string as BHD fils');
    }
    final match = _decimalPattern.firstMatch(str);
    if (match == null) {
      throw FormatException('Malformed BHD decimal string: "$str"');
    }
    final sign = match.group(1) == '-' ? -1 : 1;
    final whole = int.parse(match.group(2)!);
    final fracRaw = match.group(3) ?? '';
    final padded = fracRaw.padRight(4, '0');
    final baseFils = int.parse(padded.substring(0, 3));
    final fourthDigit = int.parse(padded.substring(3, 4));
    final roundedFils = fourthDigit >= 5 ? baseFils + 1 : baseFils;
    return sign * (whole * 1000 + roundedFils);
  }

  static String format(int fils) {
    final sign = fils < 0 ? '-' : '';
    final abs = fils.abs();
    final whole = abs ~/ 1000;
    final rem = (abs % 1000).toString().padLeft(3, '0');
    return '$sign$whole.$rem';
  }
}

class AccountingViolation implements Exception {
  final String check;
  final String message;
  final Map<String, dynamic> expected;
  final Map<String, dynamic> actual;
  final List<Map<String, dynamic>> recentJournals;

  AccountingViolation({
    required this.check,
    required this.message,
    required this.expected,
    required this.actual,
    this.recentJournals = const [],
  });

  Map<String, dynamic> toJson() => {
        'check': check,
        'message': message,
        'expected': expected,
        'actual': actual,
        'recentJournalIds': recentJournals.map((j) => j['id'] ?? j['entryNumber']).toList(),
        'recentJournals': recentJournals,
      };

  @override
  String toString() => 'AccountingViolation[$check]: $message (expected=$expected actual=$actual)';
}

/// Continuous double-entry, sub-ledger, and SQLite parity verifier.
class AccountingOracle {
  static Future<List<Map<String, dynamic>>> fetchRecentJournals(
    MonthSimContext ctx, {
    int limit = 10,
  }) async {
    try {
      final res = await ctx.getJson('/api/v1/accounting/journal?limit=$limit');
      final raw = res['entries'] ?? res['journalEntries'] ?? [];
      if (raw is List) {
        return raw.whereType<Map<String, dynamic>>().take(limit).toList();
      }
    } catch (_) {}
    return const [];
  }

  static Future<({int cashFils, int bankFils})> snapshotCashAndBankFils(
    MonthSimContext ctx,
  ) async {
    final tb = await ctx.getJson('/api/v1/accounting/reports/trial-balance');
    final rows = ((tb['accounts'] ?? tb['rows'] ?? []) as List).whereType<Map<String, dynamic>>();
    int cash = 0;
    int bank = 0;
    for (final r in rows) {
      final code = r['code']?.toString();
      if (code == '1010' || code == '1020') {
        final d = Fils.parse(r['closingDebit'] ?? r['debit'] ?? '0');
        final c = Fils.parse(r['closingCredit'] ?? r['credit'] ?? '0');
        if (code == '1010') cash = d - c;
        if (code == '1020') bank = d - c;
      }
    }
    return (cashFils: cash, bankFils: bank);
  }

  static Future<T> assertCashBankUntouched<T>(
    MonthSimContext ctx,
    String actionLabel,
    Future<T> Function() action,
  ) async {
    final before = await snapshotCashAndBankFils(ctx);
    final result = await action();
    final after = await snapshotCashAndBankFils(ctx);
    if (before.cashFils != after.cashFils || before.bankFils != after.bankFils) {
      throw AccountingViolation(
        check: 'CASH_BANK_PURITY',
        message: '$actionLabel illegally mutated Cash/Bank',
        expected: {'1010': before.cashFils, '1020': before.bankFils},
        actual: {'1010': after.cashFils, '1020': after.bankFils},
        recentJournals: await fetchRecentJournals(ctx, limit: 5),
      );
    }
    return result;
  }

  static Future<void> assertClean(
    MonthSimContext ctx, {
    bool checkLocalSqlite = false,
    String? label,
  }) async {
    final tag = label ?? 'oracle';

    // 1. Trial Balance Equilibrium
    final tb = await ctx.getJson('/api/v1/accounting/reports/trial-balance');
    final tbDebits = Fils.parse(tb['totalDebits'] ?? '0');
    final tbCredits = Fils.parse(tb['totalCredits'] ?? '0');
    if (tbDebits != tbCredits) {
      throw AccountingViolation(
        check: 'TRIAL_BALANCE_EQUILIBRIUM',
        message: '[$tag] Trial Balance unbalanced: Debits ${Fils.format(tbDebits)} != Credits ${Fils.format(tbCredits)}',
        expected: {'totalDebitsFils': tbDebits},
        actual: {'totalCreditsFils': tbCredits, 'diffFils': tbDebits - tbCredits},
        recentJournals: await fetchRecentJournals(ctx),
      );
    }

    // 2. Balance Sheet Identity
    final bs = await ctx.getJson('/api/v1/accounting/reports/balance-sheet');
    final assets = Fils.parse(bs['totalAssets'] ?? (bs['assets'] as Map?)?['total'] ?? '0');
    final liabEq = Fils.parse(bs['totalLiabilitiesAndEquity'] ?? '0');
    if (assets != liabEq) {
      throw AccountingViolation(
        check: 'BALANCE_SHEET_IDENTITY',
        message: '[$tag] Balance Sheet out of balance: Assets ${Fils.format(assets)} != L+E ${Fils.format(liabEq)}',
        expected: {'assetsFils': assets},
        actual: {'liabEquityFils': liabEq, 'diffFils': assets - liabEq},
        recentJournals: await fetchRecentJournals(ctx),
      );
    }

    // 3. AR Control (1200) vs Subledger
    final arAging = await ctx.getJson('/api/v1/aging/receivables');
    final arRecon = arAging['reconciliation'] as Map<String, dynamic>?;
    if (arRecon != null) {
      final glAr = Fils.parse(arRecon['glControlBalance'] ?? '0');
      final subAr = Fils.parse(arRecon['subledgerBalance'] ?? '0');
      if (glAr != subAr) {
        throw AccountingViolation(
          check: 'AR_CONTROL_1200_PARITY',
          message: '[$tag] AR 1200 GL (${Fils.format(glAr)}) != Customer Subledger (${Fils.format(subAr)})',
          expected: {'glFils': glAr},
          actual: {'subledgerFils': subAr, 'diffFils': glAr - subAr},
          recentJournals: await fetchRecentJournals(ctx),
        );
      }
    }

    // 4. AP Control (2010) vs Subledger
    final apAging = await ctx.getJson('/api/v1/aging/payables');
    final apRecon = apAging['reconciliation'] as Map<String, dynamic>?;
    if (apRecon != null) {
      final glAp = Fils.parse(apRecon['glControlBalance'] ?? '0');
      final subAp = Fils.parse(apRecon['subledgerBalance'] ?? '0');
      if (glAp != subAp) {
        throw AccountingViolation(
          check: 'AP_CONTROL_2010_PARITY',
          message: '[$tag] AP 2010 GL (${Fils.format(glAp)}) != Supplier Subledger (${Fils.format(subAp)})',
          expected: {'glFils': glAp},
          actual: {'subledgerFils': subAp, 'diffFils': glAp - subAp},
          recentJournals: await fetchRecentJournals(ctx),
        );
      }
    }

    // 5. Accrued Expenses (2020) & Third-Party Liabilities (2030 / 2040)
    final tbRows = ((tb['accounts'] ?? tb['rows'] ?? []) as List).whereType<Map<String, dynamic>>();
    int gl2020 = 0;
    int gl2030 = 0;
    int gl2040 = 0;
    for (final r in tbRows) {
      final code = r['code']?.toString();
      final netCred = Fils.parse(r['closingCredit'] ?? r['credit'] ?? '0') -
          Fils.parse(r['closingDebit'] ?? r['debit'] ?? '0');
      if (code == '2020') gl2020 = netCred;
      if (code == '2030') gl2030 = netCred;
      if (code == '2040') gl2040 = netCred;
    }

    if (gl2030 < 0 || gl2040 < 0) {
      throw AccountingViolation(
        check: 'THIRD_PARTY_LIABILITY_NON_NEGATIVE',
        message: '[$tag] Negative 2030/2040 liability balance detected',
        expected: {'minFils': 0},
        actual: {'2030': gl2030, '2040': gl2040},
        recentJournals: await fetchRecentJournals(ctx),
      );
    }

    final expsRes = await ctx.getJson('/api/v1/expenses?limit=200');
    final exps = ((expsRes['expenses'] ?? []) as List).whereType<Map<String, dynamic>>();
    int open2020 = 0;
    for (final e in exps) {
      final st = (e['status'] ?? '').toString().toUpperCase();
      final supId = e['supplierId']?.toString();
      if ((st == 'PENDING' || st == 'PARTIALLY_PAID' || st == 'UNPAID' || st == 'PARTIAL') &&
          (supId == null || supId.isEmpty)) {
        open2020 += Fils.parse(e['balanceDue'] ?? '0');
      }
    }
    if (gl2020 != open2020) {
      throw AccountingViolation(
        check: 'ACCRUED_EXPENSES_2020_PARITY',
        message: '[$tag] GL 2020 (${Fils.format(gl2020)}) != supplier-less unpaid expenses (${Fils.format(open2020)})',
        expected: {'openExpensesFils': open2020},
        actual: {'gl2020Fils': gl2020, 'diffFils': gl2020 - open2020},
        recentJournals: await fetchRecentJournals(ctx),
      );
    }

    // 6. Local SQLite vs Cloud Parity (only when outbox is flushed)
    if (checkLocalSqlite && ctx.companyId.isNotEmpty) {
      final pendingOutbox = await OutboxRepository.getPendingCount();
      if (pendingOutbox == 0) {
        final localExps = await LocalRepository.loadExpenses(ctx.companyId);
        int localExpTot = 0;
        for (final le in localExps) {
          localExpTot += Fils.parse(le.amount + le.taxAmount);
        }
        int remoteExpTot = 0;
        for (final re in exps) {
          remoteExpTot += Fils.parse(re['total'] ?? re['amount'] ?? '0');
        }
        if (localExps.length == exps.length && localExpTot != remoteExpTot) {
          throw AccountingViolation(
            check: 'SQLITE_CLOUD_EXPENSE_PARITY',
            message: '[$tag] Local SQLite expense total (${Fils.format(localExpTot)}) != Cloud (${Fils.format(remoteExpTot)})',
            expected: {'remoteFils': remoteExpTot},
            actual: {'localFils': localExpTot, 'diffFils': remoteExpTot - localExpTot},
          );
        }
      }
    }
  }
}
