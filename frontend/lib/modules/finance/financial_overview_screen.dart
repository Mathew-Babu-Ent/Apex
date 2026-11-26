import 'package:flutter/material.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';

/// Financial Overview Screen:
/// Displays executive ledger metrics and live Profit & Loss, Balance Sheet,
/// and Trial Balance statements from `/api/v1/accounting/reports/*`.
class FinancialOverviewScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const FinancialOverviewScreen({super.key, this.onNavigate});

  @override
  State<FinancialOverviewScreen> createState() => _FinancialOverviewScreenState();
}

class _FinancialOverviewScreenState extends State<FinancialOverviewScreen> {
  bool _loadedOnce = false;
  bool _loadingReports = false;
  String _activeReportTab = 'pl'; // pl | bs | tb
  Map<String, dynamic>? _plReport;
  Map<String, dynamic>? _bsReport;
  Map<String, dynamic>? _tbReport;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadedOnce) {
      _loadedOnce = true;
      _loadReports(refreshLedger: false);
    }
  }

  Future<void> _loadReports({bool refreshLedger = true}) async {
    if (_loadingReports) return;
    final store = ApexScope.of(context).apexStore;

    // Immediately show local offline financial statements derived from Chart of Accounts
    // so Financial Overview & Statements render instantaneously without network blocking.
    if (store.chartOfAccounts.isNotEmpty) {
      setState(() {
        _plReport ??= store.buildLocalProfitAndLoss();
        _bsReport ??= store.buildLocalBalanceSheet();
        _tbReport ??= store.buildLocalTrialBalance();
      });
    }

    setState(() => _loadingReports = true);
    if (refreshLedger) {
      await Future.wait([store.loadAccounting(), store.loadDashboard()]);
    }
    final results = await Future.wait([
      store.fetchFinancialReport('profit-and-loss'),
      store.fetchFinancialReport('balance-sheet'),
      store.fetchFinancialReport('trial-balance'),
    ]);
    if (!mounted) return;
    setState(() {
      _plReport = results[0]?['report'] as Map<String, dynamic>? ?? store.buildLocalProfitAndLoss();
      _bsReport = results[1]?['report'] as Map<String, dynamic>? ?? store.buildLocalBalanceSheet();
      _tbReport = results[2]?['report'] as Map<String, dynamic>? ?? store.buildLocalTrialBalance();
      _loadingReports = false;
    });
  }

  double _num(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;

    final assetTotal = _bsReport != null
        ? _num((_bsReport!['assets'] as Map?)?['total'])
        : store.chartOfAccounts
            .where((a) => a.category.toLowerCase().startsWith('asset'))
            .fold(0.0, (sum, a) => sum + a.currentBalance);

    final revenueTotal = _plReport != null
        ? _num((_plReport!['revenue'] as Map?)?['total'])
        : store.chartOfAccounts
            .where((a) => a.category.toLowerCase().startsWith('reven'))
            .fold(0.0, (sum, a) => sum + a.currentBalance);

    final cogsTotal = _plReport != null
        ? _num((_plReport!['costOfGoodsSold'] as Map?)?['total'])
        : 0.0;
    final opexTotal = _plReport != null
        ? _num((_plReport!['operatingExpenses'] as Map?)?['total'])
        : store.chartOfAccounts
            .where((a) => a.category.toLowerCase().startsWith('expense'))
            .fold(0.0, (sum, a) => sum + a.currentBalance);

    final totalCost = cogsTotal + opexTotal;
    final netProfit = _plReport != null
        ? _num(_plReport!['netProfit'])
        : (revenueTotal - totalCost);
    final netMargin = revenueTotal > 0 ? (netProfit / revenueTotal) * 100 : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 900;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 12,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Financial Overview', style: AppTypography.pageHeading),
                      const SizedBox(height: 4),
                      Text(
                        'Live executive solvency, Profit & Loss, Balance Sheet, and Trial Balance from PostgreSQL ledger.',
                        style: AppTypography.bodySecondary,
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _loadingReports ? null : () => _loadReports(refreshLedger: true),
                        icon: _loadingReports
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh, size: 16),
                        label: Text(_loadingReports ? 'Refreshing...' : 'Refresh Reports'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => widget.onNavigate?.call('chart_of_accounts'),
                        icon: const Icon(Icons.account_tree_outlined, size: 16),
                        label: const Text('Chart of Accounts'),
                      ),
                      ElevatedButton.icon(
                        onPressed: () => widget.onNavigate?.call('journal_entries'),
                        icon: const Icon(Icons.edit_note, size: 18),
                        label: const Text('Journal Entries'),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 24),

              // 4 Primary Metric Cards (real figures only, zero hardcoded trend percentages)
              if (isWide) ...[
                Row(
                  children: [
                    Expanded(
                      child: StatCard(
                        title: 'Gross Revenue',
                        amount: revenueTotal,
                        comparisonPeriod: 'Sales, B2B invoices & service revenue',
                        icon: Icons.trending_up,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: StatCard(
                        title: 'COGS & Operating Expenses',
                        amount: totalCost,
                        comparisonPeriod: 'Purchases, rent, utilities, payroll & opex',
                        icon: Icons.trending_down,
                        isNegativeAlert: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: StatCard(
                        title: 'Net Profit',
                        amount: netProfit,
                        comparisonPeriod: '${netMargin.toStringAsFixed(1)}% Net Margin across active ledger',
                        icon: Icons.account_balance_wallet_outlined,
                        isNegativeAlert: netProfit < 0,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: StatCard(
                        title: 'Total Business Assets',
                        amount: assetTotal,
                        comparisonPeriod: 'Cash, bank, receivables & inventory',
                        icon: Icons.domain,
                      ),
                    ),
                  ],
                ),
              ] else ...[
                StatCard(
                  title: 'Gross Revenue',
                  amount: revenueTotal,
                  comparisonPeriod: 'Sales, B2B invoices & service revenue',
                  icon: Icons.trending_up,
                ),
                const SizedBox(height: 12),
                StatCard(
                  title: 'COGS & Operating Expenses',
                  amount: totalCost,
                  comparisonPeriod: 'Purchases, rent, utilities, payroll & opex',
                  icon: Icons.trending_down,
                  isNegativeAlert: true,
                ),
                const SizedBox(height: 12),
                StatCard(
                  title: 'Net Profit',
                  amount: netProfit,
                  comparisonPeriod: '${netMargin.toStringAsFixed(1)}% Net Margin across active ledger',
                  icon: Icons.account_balance_wallet_outlined,
                  isNegativeAlert: netProfit < 0,
                ),
                const SizedBox(height: 12),
                StatCard(
                  title: 'Total Business Assets',
                  amount: assetTotal,
                  comparisonPeriod: 'Cash, bank, receivables & inventory',
                  icon: Icons.domain,
                ),
              ],

              const SizedBox(height: 24),

              // Live Accounting Statements Selector
              AppCard(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        Text('Financial Statements (PostgreSQL Live)', style: AppTypography.sectionHeading),
                        Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('Profit & Loss'),
                              selected: _activeReportTab == 'pl',
                              onSelected: (_) => setState(() => _activeReportTab = 'pl'),
                            ),
                            ChoiceChip(
                              label: const Text('Balance Sheet'),
                              selected: _activeReportTab == 'bs',
                              onSelected: (_) => setState(() => _activeReportTab = 'bs'),
                            ),
                            ChoiceChip(
                              label: const Text('Trial Balance'),
                              selected: _activeReportTab == 'tb',
                              onSelected: (_) => setState(() => _activeReportTab = 'tb'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: 24, color: AppColors.borderSubtle),
                    if (_loadingReports && _plReport == null && _bsReport == null && _tbReport == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_activeReportTab == 'pl')
                      _buildProfitAndLossView()
                    else if (_activeReportTab == 'bs')
                      _buildBalanceSheetView()
                    else
                      _buildTrialBalanceView(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProfitAndLossView() {
    final report = _plReport;
    if (report == null) {
      return Text('Click "Refresh Reports" to load live Profit & Loss statement.', style: AppTypography.bodySecondary);
    }

    final revList = (report['revenue']?['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    final cogsList = (report['costOfGoodsSold']?['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    final expList = (report['operatingExpenses']?['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStatementSection('Revenue', revList, _num(report['revenue']?['total']), AppColors.success),
        const SizedBox(height: 16),
        _buildStatementSection('Cost of Goods Sold (COGS)', cogsList, _num(report['costOfGoodsSold']?['total']), AppColors.warning),
        const SizedBox(height: 12),
        _buildHighlightRow(
          'Gross Profit (${_num(report['grossMarginPercentage']).toStringAsFixed(1)}% Margin)',
          _num(report['grossProfit']),
        ),
        const SizedBox(height: 16),
        _buildStatementSection('Operating Expenses', expList, _num(report['operatingExpenses']?['total']), AppColors.danger),
        const SizedBox(height: 14),
        _buildHighlightRow(
          'Net Profit (${_num(report['netProfitMarginPercentage']).toStringAsFixed(1)}% Margin)',
          _num(report['netProfit']),
          isPrimary: true,
        ),
      ],
    );
  }

  Widget _buildBalanceSheetView() {
    final report = _bsReport;
    if (report == null) {
      return Text('Click "Refresh Reports" to load live Balance Sheet.', style: AppTypography.bodySecondary);
    }

    final assets = (report['assets']?['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    final liabilities = (report['liabilities']?['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    final equity = (report['equity']?['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    final isBalanced = report['isBalanced'] == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('As of ${report['asOfDate'] ?? 'Today'}', style: AppTypography.metadata),
            StatusBadge(
              label: isBalanced ? 'Balanced (A = L + E)' : 'Out of Balance',
              variant: isBalanced ? BadgeVariant.success : BadgeVariant.danger,
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildStatementSection('Assets', assets, _num(report['assets']?['total']), AppColors.primaryAccent),
        const SizedBox(height: 16),
        _buildStatementSection('Liabilities', liabilities, _num(report['liabilities']?['total']), AppColors.warning),
        const SizedBox(height: 16),
        _buildStatementSection('Equity', equity, _num(report['equity']?['baseEquity']), Colors.teal),
        const SizedBox(height: 8),
        _buildHighlightRow('Current Period Earnings', _num(report['equity']?['currentPeriodEarnings'])),
        const SizedBox(height: 8),
        _buildHighlightRow('Total Liabilities & Equity', _num(report['totalLiabilitiesAndEquity']), isPrimary: true),
      ],
    );
  }

  Widget _buildTrialBalanceView() {
    final report = _tbReport;
    if (report == null) {
      return Text('Click "Refresh Reports" to load live Trial Balance.', style: AppTypography.bodySecondary);
    }

    final rows = (report['accounts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
    final isBalanced = report['isBalanced'] == true;
    final totalDebits = _num(report['totalDebits']);
    final totalCredits = _num(report['totalCredits']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('As of ${report['asOfDate'] ?? 'Today'} • ${rows.length} Accounts', style: AppTypography.metadata),
            StatusBadge(
              label: isBalanced ? 'Debits == Credits' : 'Variance Detected',
              variant: isBalanced ? BadgeVariant.success : BadgeVariant.danger,
            ),
          ],
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 780),
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(1.0),
                1: FlexColumnWidth(3.2),
                2: FlexColumnWidth(1.4),
                3: FlexColumnWidth(1.6),
                4: FlexColumnWidth(1.6),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(
                    color: AppColors.surfaceSubtle,
                    border: Border(bottom: BorderSide(color: AppColors.border)),
                  ),
                  children: [
                    Padding(padding: const EdgeInsets.all(10), child: Text('CODE', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(10), child: Text('ACCOUNT NAME', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(10), child: Text('CATEGORY', style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(10), child: Text('NET DEBIT', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                    Padding(padding: const EdgeInsets.all(10), child: Text('NET CREDIT', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                  ],
                ),
                ...rows.map((r) {
                  final deb = _num(r['debitBalance']);
                  final cred = _num(r['creditBalance']);
                  return TableRow(
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(r['code']?.toString() ?? '', style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(r['name']?.toString() ?? '', style: AppTypography.bodyMedium),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(r['category']?.toString() ?? '', style: AppTypography.metadata),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          deb > 0 ? CurrencyFormatter.formatBHD(deb) : '—',
                          textAlign: TextAlign.right,
                          style: AppTypography.financialTableAmount,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          cred > 0 ? CurrencyFormatter.formatBHD(cred) : '—',
                          textAlign: TextAlign.right,
                          style: AppTypography.financialTableAmount,
                        ),
                      ),
                    ],
                  );
                }),
                TableRow(
                  decoration: const BoxDecoration(color: AppColors.surfaceSubtle),
                  children: [
                    const Padding(padding: EdgeInsets.all(10), child: Text('')),
                    Padding(padding: const EdgeInsets.all(10), child: Text('Trial Balance Totals', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.bold))),
                    const Padding(padding: EdgeInsets.all(10), child: Text('')),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(CurrencyFormatter.formatBHD(totalDebits), textAlign: TextAlign.right, style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold)),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(CurrencyFormatter.formatBHD(totalCredits), textAlign: TextAlign.right, style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatementSection(String title, List<Map<String, dynamic>> accounts, double total, Color accentColor) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.borderSubtle),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: AppColors.surfaceSubtle,
              borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(title, style: AppTypography.cardHeading.copyWith(color: accentColor)),
                Text(CurrencyFormatter.formatBHD(total), style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold, color: accentColor)),
              ],
            ),
          ),
          if (accounts.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('No accounts in this section.', style: AppTypography.metadata),
            )
          else
            ...accounts.map((a) {
              final amt = _num(a['amount']);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('${a['code']}  ${a['name']}', style: AppTypography.bodyMedium),
                    Text(CurrencyFormatter.formatBHD(amt), style: AppTypography.financialTableAmount),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildHighlightRow(String label, double amount, {bool isPrimary = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isPrimary ? AppColors.primaryAccentLight.withValues(alpha: 0.4) : AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isPrimary ? AppColors.primaryAccent : AppColors.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppTypography.cardHeading.copyWith(color: isPrimary ? AppColors.primaryAccent : AppColors.primaryText)),
          Text(
            CurrencyFormatter.formatBHD(amount),
            style: AppTypography.financialMetricMedium.copyWith(
              fontSize: 15,
              color: amount < 0 ? AppColors.danger : (isPrimary ? AppColors.primaryAccent : AppColors.primaryText),
            ),
          ),
        ],
      ),
    );
  }
}
