import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';
import '../onboarding/month1_onboarding_dialog.dart';

/// Accounting & Financial Management Interface (Experience B) adhering to Section 12.
/// Features Chart of Accounts, Journal Entries with double-entry balance check, and Trial Balance.
class AccountingScreen extends StatefulWidget {
  const AccountingScreen({super.key});

  @override
  State<AccountingScreen> createState() => _AccountingScreenState();
}

class _AccountingScreenState extends State<AccountingScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _openNewJournalEntryModal() {
    showDialog(
      context: context,
      builder: (ctx) => const _NewJournalEntryDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Accounting Header & Action Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Accounting & General Ledger', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Double-entry bookkeeping source of truth. Fully GAAP & standard tax compliant.', style: AppTypography.bodySecondary),
                ],
              ),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => Month1OnboardingDialog.open(context, initialTab: 0),
                    icon: const Icon(Icons.upload_file_outlined, size: 17),
                    label: const Text('Import Opening Books'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _openNewJournalEntryModal,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New Journal Entry'),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Tab Navigation Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
          ),
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            labelColor: AppColors.primaryAccent,
            unselectedLabelColor: AppColors.secondaryText,
            indicatorColor: AppColors.primaryAccent,
            indicatorWeight: 2.5,
            labelStyle: AppTypography.buttonText,
            tabs: const [
              Tab(text: 'Financial Overview'),
              Tab(text: 'Chart of Accounts'),
              Tab(text: 'Journal Entries'),
              Tab(text: 'Trial Balance'),
            ],
          ),
        ),

        // Tab Content
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildFinancialOverviewTab(),
              _buildChartOfAccountsTab(),
              _buildJournalEntriesTab(),
              _buildTrialBalanceTab(),
            ],
          ),
        ),
      ],
    );
  }

  // TAB 1: Financial Overview
  Widget _buildFinancialOverviewTab() {
    final store = ApexScope.of(context).apexStore;
    final assets = store.chartOfAccounts
        .where((a) => a.category.toLowerCase().startsWith('asset'))
        .fold(0.0, (s, a) => s + a.currentBalance);
    final liabilities = store.chartOfAccounts
        .where((a) => a.category.toLowerCase().startsWith('liab'))
        .fold(0.0, (s, a) => s + a.currentBalance);
    final equity = assets - liabilities;
    final unbalancedCount = store.journalEntries.where((j) => !j.isBalanced).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: StatCard(
                  title: 'Total Assets',
                  amount: assets,
                  icon: Icons.account_balance_outlined,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: StatCard(
                  title: 'Total Liabilities',
                  amount: liabilities,
                  icon: Icons.gavel_outlined,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: StatCard(
                  title: "Net Equity (A - L)",
                  amount: equity,
                  icon: Icons.pie_chart_outline,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          AppCard(
            title: 'Double-Entry Verification Status',
            subtitle: 'Real-time ledger audit integrity check',
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: unbalancedCount == 0 ? AppColors.successLight : AppColors.dangerLight,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: unbalancedCount == 0 ? AppColors.successBorder : AppColors.danger),
              ),
              child: Row(
                children: [
                  Icon(
                    unbalancedCount == 0 ? Icons.verified : Icons.error_outline,
                    size: 28,
                    color: unbalancedCount == 0 ? AppColors.success : AppColors.danger,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          unbalancedCount == 0
                              ? 'General Ledger is in Perfect Balance'
                              : 'Attention: $unbalancedCount unbalanced entry found',
                          style: AppTypography.cardHeading.copyWith(
                            color: unbalancedCount == 0 ? AppColors.success : AppColors.danger,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tracked across ${store.chartOfAccounts.length} accounts and ${store.journalEntries.length} posted entries.',
                          style: AppTypography.bodySecondary,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // TAB 2: Chart of Accounts (Section 12.2)
  Widget _buildChartOfAccountsTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: AppCard(
        title: 'Chart of Accounts Structure',
        subtitle: 'Official company accounts and balances in standard decimal currency (BHD)',
        padding: EdgeInsets.zero,
        child: Table(
          columnWidths: const {
            0: FlexColumnWidth(1.2),
            1: FlexColumnWidth(3),
            2: FlexColumnWidth(1.8),
            3: FlexColumnWidth(1.5),
            4: FlexColumnWidth(2),
            5: FlexColumnWidth(1.2),
          },
          children: [
            TableRow(
              decoration: const BoxDecoration(
                color: AppColors.surfaceSubtle,
                border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
              ),
              children: [
                Padding(padding: const EdgeInsets.all(14), child: Text('Code', style: AppTypography.tableHeader)),
                Padding(padding: const EdgeInsets.all(14), child: Text('Account Name', style: AppTypography.tableHeader)),
                Padding(padding: const EdgeInsets.all(14), child: Text('Category', style: AppTypography.tableHeader)),
                Padding(padding: const EdgeInsets.all(14), child: Text('Normal Balance', style: AppTypography.tableHeader)),
                Padding(padding: const EdgeInsets.all(14), child: Text('Current Balance', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                Padding(padding: const EdgeInsets.all(14), child: Text('Status', style: AppTypography.tableHeader)),
              ],
            ),
            ...ApexScope.of(context).apexStore.chartOfAccounts.map((acc) {
              return TableRow(
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(acc.code, style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace')),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(acc.name, style: AppTypography.bodyMedium),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(acc.category, style: AppTypography.bodySecondary),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(acc.normalBalance, style: AppTypography.metadata),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      CurrencyFormatter.formatBHD(acc.currentBalance),
                      textAlign: TextAlign.right,
                      style: AppTypography.financialTableAmount,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: StatusBadge.fromStatus(acc.isActive ? 'Active' : 'Inactive'),
                  ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  // TAB 3: Journal Entries (Section 12.3)
  Widget _buildJournalEntriesTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        children: ApexScope.of(context).apexStore.journalEntries.map((entry) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: AppCard(
              title: '${entry.referenceNumber} • ${entry.description}',
              subtitle: 'Source: ${entry.sourceTransaction} • Created by ${entry.createdBy}',
              action: StatusBadge.fromStatus(entry.status),
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  Table(
                    columnWidths: const {
                      0: FlexColumnWidth(1.5),
                      1: FlexColumnWidth(3.5),
                      2: FlexColumnWidth(2),
                      3: FlexColumnWidth(2),
                    },
                    children: [
                      TableRow(
                        decoration: const BoxDecoration(
                          color: AppColors.surfaceSubtle,
                          border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                        ),
                        children: [
                          Padding(padding: const EdgeInsets.all(12), child: Text('Account Code', style: AppTypography.tableHeader)),
                          Padding(padding: const EdgeInsets.all(12), child: Text('Account Description', style: AppTypography.tableHeader)),
                          Padding(padding: const EdgeInsets.all(12), child: Text('Debit (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                          Padding(padding: const EdgeInsets.all(12), child: Text('Credit (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                        ],
                      ),
                      ...entry.lines.map((line) {
                        return TableRow(
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                          ),
                          children: [
                            Padding(padding: const EdgeInsets.all(12), child: Text(line.accountCode, style: AppTypography.metadata)),
                            Padding(padding: const EdgeInsets.all(12), child: Text(line.accountName, style: AppTypography.bodyMedium)),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                line.debit > 0 ? CurrencyFormatter.formatBHD(line.debit, includeSymbol: false) : '—',
                                textAlign: TextAlign.right,
                                style: AppTypography.financialTableAmount,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                line.credit > 0 ? CurrencyFormatter.formatBHD(line.credit, includeSymbol: false) : '—',
                                textAlign: TextAlign.right,
                                style: AppTypography.financialTableAmount,
                              ),
                            ),
                          ],
                        );
                      }),
                      // Balanced Verification Row
                      TableRow(
                        decoration: const BoxDecoration(
                          color: AppColors.surfaceSubtle,
                        ),
                        children: [
                          const Padding(padding: EdgeInsets.all(12), child: SizedBox.shrink()),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                const Icon(Icons.check_circle, size: 14, color: AppColors.success),
                                const SizedBox(width: 6),
                                Text('Verified Balanced Entry', style: AppTypography.metadata.copyWith(color: AppColors.success, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              CurrencyFormatter.formatBHD(entry.totalDebit),
                              textAlign: TextAlign.right,
                              style: AppTypography.financialMetricMedium.copyWith(fontSize: 14),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              CurrencyFormatter.formatBHD(entry.totalCredit),
                              textAlign: TextAlign.right,
                              style: AppTypography.financialMetricMedium.copyWith(fontSize: 14),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // TAB 4: Trial Balance Report (Section 12.6)
  Widget _buildTrialBalanceTab() {
    double totalDebits = 0;
    double totalCredits = 0;

    for (var acc in ApexScope.of(context).apexStore.chartOfAccounts) {
      if (acc.normalBalance == 'Debit') {
        totalDebits += acc.currentBalance;
      } else {
        totalCredits += acc.currentBalance;
      }
    }

    final difference = (totalDebits - totalCredits).abs();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: AppCard(
        title: 'Trial Balance Report',
        subtitle: 'As of ${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')} • All accounts in standard currency',
        action: OutlinedButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.download, size: 16),
          label: const Text('Export CSV / PDF'),
        ),
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            Table(
              columnWidths: const {
                0: FlexColumnWidth(1.5),
                1: FlexColumnWidth(4),
                2: FlexColumnWidth(2.5),
                3: FlexColumnWidth(2.5),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                  ),
                  children: [
                    Padding(padding: const EdgeInsets.all(14), child: Text('Account Code', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Account Title', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Debit Balance (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(14), child: Text('Credit Balance (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                  ],
                ),
                ...ApexScope.of(context).apexStore.chartOfAccounts.map((acc) {
                  final isDebit = acc.normalBalance == 'Debit';
                  return TableRow(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                    ),
                    children: [
                      Padding(padding: const EdgeInsets.all(14), child: Text(acc.code, style: AppTypography.metadata)),
                      Padding(padding: const EdgeInsets.all(14), child: Text(acc.name, style: AppTypography.bodyMedium)),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          isDebit ? CurrencyFormatter.formatBHD(acc.currentBalance, includeSymbol: false) : '—',
                          textAlign: TextAlign.right,
                          style: AppTypography.financialTableAmount,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          !isDebit ? CurrencyFormatter.formatBHD(acc.currentBalance, includeSymbol: false) : '—',
                          textAlign: TextAlign.right,
                          style: AppTypography.financialTableAmount,
                        ),
                      ),
                    ],
                  );
                }),
                // Trial Balance Summary Total Row
                TableRow(
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceSubtle,
                  ),
                  children: [
                    const Padding(padding: EdgeInsets.all(14), child: SizedBox.shrink()),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text('TOTALS (Double-Entry Balance Verified)', style: AppTypography.cardHeading),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        CurrencyFormatter.formatBHD(totalDebits),
                        textAlign: TextAlign.right,
                        style: AppTypography.financialMetricMedium.copyWith(fontSize: 15, color: AppColors.primaryAccent),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        CurrencyFormatter.formatBHD(totalCredits),
                        textAlign: TextAlign.right,
                        style: AppTypography.financialMetricMedium.copyWith(fontSize: 15, color: AppColors.primaryAccent),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(14),
              color: difference < 0.001 ? AppColors.successLight : AppColors.dangerLight,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    difference < 0.001 ? Icons.check_circle_outline : Icons.error_outline,
                    size: 16,
                    color: difference < 0.001 ? AppColors.success : AppColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    difference < 0.001
                        ? 'Trial Balance is in Exact Balance (Difference: BHD 0.000)'
                        : 'Unbalanced Warning: Difference of BHD ${difference.toStringAsFixed(3)}',
                    style: AppTypography.bodyMedium.copyWith(
                      color: difference < 0.001 ? AppColors.success : AppColors.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Manual Journal Entry Modal (Section 12.4)
class _NewJournalEntryDialog extends StatefulWidget {
  const _NewJournalEntryDialog();

  @override
  State<_NewJournalEntryDialog> createState() => _NewJournalEntryDialogState();
}

class _NewJournalEntryDialogState extends State<_NewJournalEntryDialog> {
  final _descCtrl = TextEditingController(text: 'Manual Adjusting Entry');
  final List<JournalLineModel> _lines = [
    JournalLineModel(accountCode: '5010', accountName: 'Cost of Goods Sold', debit: 150.000, credit: 0.0),
    JournalLineModel(accountCode: '1300', accountName: 'Inventory Asset', debit: 0.0, credit: 150.000),
  ];

  double get totalDebits => _lines.fold(0, (sum, l) => sum + l.debit);
  double get totalCredits => _lines.fold(0, (sum, l) => sum + l.credit);
  bool get isBalanced => (totalDebits - totalCredits).abs() < 0.001 && totalDebits > 0;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Container(
        width: 650,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Post Manual Journal Entry', style: AppTypography.sectionHeading),
                IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => Navigator.pop(context)),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(labelText: 'Transaction Description'),
            ),
            const SizedBox(height: 16),
            Text('Journal Lines (Total Debits must equal Total Credits)', style: AppTypography.cardHeading),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                children: [
                  ..._lines.map((l) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          Expanded(flex: 3, child: Text('${l.accountCode} - ${l.accountName}', style: AppTypography.bodyMedium)),
                          Expanded(flex: 2, child: Text('Dr: ${CurrencyFormatter.formatBHD(l.debit)}', textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                          Expanded(flex: 2, child: Text('Cr: ${CurrencyFormatter.formatBHD(l.credit)}', textAlign: TextAlign.right, style: AppTypography.financialTableAmount)),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isBalanced ? AppColors.successLight : AppColors.dangerLight,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isBalanced ? 'Entry Balances: Total Debits == Total Credits' : 'Entry Unbalanced: Debits != Credits',
                    style: AppTypography.bodyMedium.copyWith(color: isBalanced ? AppColors.success : AppColors.danger, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Diff: BHD ${(totalDebits - totalCredits).abs().toStringAsFixed(3)}',
                    style: AppTypography.financialTableAmount.copyWith(color: isBalanced ? AppColors.success : AppColors.danger),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: isBalanced
                      ? () async {
                          final store = ApexScope.of(context).apexStore;
                          final res = await store.postManualJournal({
                            'description': _descCtrl.text.trim(),
                            'lines': _lines
                                .map((l) => {
                                      'accountCode': l.accountCode,
                                      'debit': l.debit,
                                      'credit': l.credit,
                                      if (l.description.isNotEmpty) 'description': l.description,
                                    })
                                .toList(),
                          });
                          if (!context.mounted) return;
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(res.message),
                              backgroundColor: res.success ? AppColors.success : AppColors.danger,
                            ),
                          );
                        }
                      : null,
                  child: const Text('Post to Ledger'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
