import 'package:flutter_test/flutter_test.dart';
import 'sim_context.dart';

/// Phase 4 (Days 17–24): Operating expenses, custom expense categories, recurring
/// schedules & process-due, Cash->Bank transfers, Bank Reconciliation (CSV import,
/// rule post-and-match, auto-match, manual match, complete, delete draft),
/// and Manual Journals + edit audit history + reversal + account ledger.
Future<void> runPhase4FinanceBankRec(MonthSimContext ctx) async {
  // 1. Expense Categories + Multiple Daily Operating Expenses + Patch + Receipt + Delete Draft
  final expCatsRes = await ctx.getJson('/api/v1/expenses/categories');
  final expCats = List<Map<String, dynamic>>.from(expCatsRes['categories'] as List);
  for (final c in expCats) {
    ctx.expenseCategoryIds.add(c['id'] as String);
  }
  final customCatRes = await ctx.postJson('/api/v1/expenses/categories', {
    'name': 'Equipment Maintenance',
    'accountCode': '6090',
  });
  final maintCatId = (customCatRes['category'] as Map)['id'] as String;
  ctx.expenseCategoryIds.add(maintCatId);

  final methods = ['CASH', 'BANK_TRANSFER', 'PETTY_CASH'];
  for (int i = 0; i < ctx.extraExpensesCount; i++) {
    final expRes = await ctx.postJson('/api/v1/expenses', {
      'categoryId': ctx.expenseCategoryIds[i % ctx.expenseCategoryIds.length],
      'description': 'Monthly OpEx #${i + 1} - Cafe Supply & Utilities',
      'amount': 12.000 + (i % 5) * 3.500,
      'taxAmount': 1.200,
      'paymentMethod': methods[i % methods.length],
      'expenseDate': MonthSimContext.isoDaysAgo(20 - (i % 15)),
    });
    if (i == 0) {
      final firstExpId = (expRes['expense'] as Map)['id'] as String;
      await ctx.patchJson('/api/v1/expenses/$firstExpId', {
        'description': 'Monthly OpEx #1 - Espresso Machine Descaling Service',
        'reasonNote': 'Clarified vendor scope',
      });
      await ctx.getJson('/api/v1/expenses/$firstExpId/receipt');
    }
  }

  // Create & Delete a mistaken expense
  final badExp = await ctx.postJson('/api/v1/expenses', {
    'categoryId': maintCatId,
    'description': 'Duplicate Petty Cash Test Expense',
    'amount': 5.000,
    'taxAmount': 0,
    'paymentMethod': 'PETTY_CASH',
  });
  await ctx.deleteJson('/api/v1/expenses/${(badExp['expense'] as Map)['id']}');

  // 2. Recurring Expenses + Update + Trigger Process-Due
  final recRes = await ctx.postJson('/api/v1/expenses/recurring', {
    'title': 'Seef Flagship Store Monthly Lease',
    'categoryId': ctx.expenseCategoryIds.first,
    'description': 'Shop rent for Seef Bistro',
    'amount': 650.000,
    'taxRate': 0.10,
    'paymentSource': 'BANK',
    'frequency': 'MONTHLY',
    'nextExpenseDate': MonthSimContext.dateOnlyDaysAgo(1), // Due yesterday!
  });
  final recId = (recRes['recurring'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/expenses/recurring/$recId', {'title': 'Seef Flagship Rent (Active)'});
  final procRes = await ctx.postJson('/api/v1/expenses/recurring/process-due', {});
  expect(procRes, isNotNull);

  // 3. Inter-Account Liquidity Transfer (Cash 1010 -> Bank 1020)
  await ctx.postJson('/api/v1/accounting/transfers', {
    'fromAccountCode': '1010',
    'toAccountCode': '1020',
    'amount': 850.000,
    'description': 'Weekly cash drawer armored bank deposit',
  });

  // 4. Bank Reconciliation (CSV import + rule post-and-match + auto-match + manual match + complete + delete draft)
  final bankAccountId = ctx.accountsByCode['1020']!;
  final coaBeforeRec = await ctx.getJson('/api/v1/accounting/accounts');
  final bankAcctBefore = (coaBeforeRec['accounts'] as List).cast<Map<String, dynamic>>()
      .firstWhere((a) => a['code'] == '1020');
  final bankBalanceBefore = MonthSimContext.parseBhd(bankAcctBefore['balance']);
  // Two new bank outflows (-35.000 Batelco + -2.500 NBB fee) will hit GL 1020 before completion
  final expectedEndingBalance = double.parse((bankBalanceBefore - 37.500).toStringAsFixed(3));

  final stmtDate = MonthSimContext.dateOnlyDaysAgo(0);
  final depositDate = MonthSimContext.dateOnlyDaysAgo(0);
  final csvStatement = [
    'Date,Reference,Description,Amount',
    '$depositDate,DEP-850,WEEKLY CASH DEPOSIT,850.000',
    '$depositDate,BATELCO-11,BATELCO FIBER INTERNET,-35.000',
    '$depositDate,BANK-FEE-01,NBB MONTHLY SERVICE FEE,-2.500',
  ].join('\n');

  final brCreate = await ctx.postJson('/api/v1/reconciliations', {
    'bankAccountId': bankAccountId,
    'statementDate': stmtDate,
    'statementBalance': expectedEndingBalance,
    'notes': 'November Month-End Bank Reconciliation',
    'format': 'CSV',
    'rawStatement': csvStatement,
    'autoMatch': true,
  });
  final brRec = brCreate['reconciliation'] as Map<String, dynamic>;
  final brId = brRec['id'] as String;
  expect((brRec['lines'] as List).length, equals(3));

  // Explicit auto-match call + onboarding rule post-and-match for unmatched utility line
  await ctx.postJson('/api/v1/reconciliations/$brId/auto-match', {});
  final brDetail = await ctx.getJson('/api/v1/reconciliations/$brId');
  final detailRec = brDetail['reconciliation'] as Map<String, dynamic>;
  final lines = List<Map<String, dynamic>>.from(detailRec['lines'] as List);
  final batelcoLine = lines.firstWhere((l) => (l['description'] as String? ?? '').contains('BATELCO'));
  if (batelcoLine['isMatched'] != true) {
    await ctx.postJson('/api/v1/onboarding/bank-feed/post-and-match', {
      'reconciliationId': brId,
      'lineId': batelcoLine['id'],
      'accountCode': '6040',
      'categoryName': 'Internet & Telecom',
      'description': 'Batelco Fiber Internet Bill',
      'hasVat': true,
      'createExpenseRecord': true,
    });
  }

  // Manually match NBB Bank Service Fee line to a manual journal line, then complete
  final manualFeeJnl = await ctx.postJson('/api/v1/accounting/journals/manual', {
    'description': 'NBB Bank Service Fee',
    'transactionDate': MonthSimContext.isoDaysAgo(0),
    'lines': [
      {'accountCode': '6090', 'debit': 2.500, 'credit': 0},
      {'accountCode': '1020', 'debit': 0, 'credit': 2.500},
    ],
  });
  final feeEntryLines = List<Map<String, dynamic>>.from((manualFeeJnl['entry'] as Map)['lines'] as List);
  final feeBankLine = feeEntryLines.firstWhere((l) => (l['account'] as Map)['code'] == '1020');
  final brAfterRule = await ctx.getJson('/api/v1/reconciliations/$brId');
  final afterRec = brAfterRule['reconciliation'] as Map<String, dynamic>;
  final feeStmtLine = (afterRec['lines'] as List).cast<Map<String, dynamic>>().firstWhere(
    (l) =>
        (l['description'] as String? ?? '').contains('NBB MONTHLY SERVICE FEE') ||
        (l['reference'] as String? ?? '').contains('BANK-FEE'),
  );
  await ctx.patchJson('/api/v1/reconciliations/$brId/lines/${feeStmtLine['id']}/match', {
    'journalLineId': feeBankLine['id'],
  });
  await ctx.postJson('/api/v1/reconciliations/$brId/complete', {
    'notes': 'All statement items verified against GL 1020',
  });

  // Draft reconciliation deletion test
  final draftBr = await ctx.postJson('/api/v1/reconciliations', {
    'bankAccountId': bankAccountId,
    'statementDate': stmtDate,
    'statementBalance': expectedEndingBalance,
    'notes': 'Disposable draft rec',
  });
  final draftRec = draftBr['reconciliation'] as Map<String, dynamic>;
  await ctx.deleteJson('/api/v1/reconciliations/${draftRec['id']}');

  // 5. Manual Journal Entries + Patch Edit Audit History + Reversal + Account Ledger
  final accrual = await ctx.postJson('/api/v1/accounting/journals/manual', {
    'description': 'Monthly Espresso Grinder Maintenance Accrual',
    'transactionDate': MonthSimContext.isoDaysAgo(0),
    'lines': [
      {'accountCode': '6090', 'debit': 45.000, 'credit': 0, 'description': 'Grinder servicing expense'},
      {'accountCode': '1030', 'debit': 0, 'credit': 45.000, 'description': 'Paid from petty cash float'},
    ],
  });
  final accrualId = (accrual['entry'] as Map)['id'] as String;
  await ctx.patchJson('/api/v1/accounting/journals/$accrualId', {
    'description': 'Monthly Roastery Grinder Servicing Accrual (Verified)',
    'lines': [
      {'accountCode': '6090', 'debit': 45.000, 'credit': 0, 'description': 'Grinder servicing expense'},
      {'accountCode': '1030', 'debit': 0, 'credit': 45.000, 'description': 'Paid from petty cash float'},
    ],
    'reasonNote': 'Standardized month-end journal wording',
  });
  final auditHistory = await ctx.getJson('/api/v1/accounting/journals/$accrualId/audit-history');
  expect((auditHistory['audits'] ?? auditHistory['history'] ?? auditHistory), isNotEmpty);

  // Reverse a mistaken manual journal entry
  final mistaken = await ctx.postJson('/api/v1/accounting/journals/manual', {
    'description': 'Mistaken Double Count Adjustment',
    'lines': [
      {'accountCode': '6060', 'debit': 15.000, 'credit': 0},
      {'accountCode': '1010', 'debit': 0, 'credit': 15.000},
    ],
  });
  await ctx.postJson('/api/v1/accounting/journals/${(mistaken['entry'] as Map)['id']}/reverse', {
    'reason': 'Reversed duplicate adjustment',
  });

  // Verify T-account ledger endpoint
  final ledger = await ctx.getJson('/api/v1/accounting/accounts/${ctx.accountsByCode['1020']}/ledger');
  expect((ledger['lines'] ?? ledger['entries'] ?? ledger), isNotEmpty);
}
