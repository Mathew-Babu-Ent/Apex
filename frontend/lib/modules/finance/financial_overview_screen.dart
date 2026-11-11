import 'package:flutter/material.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/stat_card.dart';

/// Financial Overview Screen
/// Displays the 4 primary core executive financial metric cards derived from the live PostgreSQL ledger.
class FinancialOverviewScreen extends StatelessWidget {
  final Function(String moduleKey)? onNavigate;

  const FinancialOverviewScreen({super.key, this.onNavigate});

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final summary = store.dashboardSummary;
    final assetTotal = store.chartOfAccounts
        .where((a) => a.category.toLowerCase().startsWith('asset'))
        .fold(0.0, (sum, a) => sum + a.currentBalance);

    final revenueTotal = summary.grossRevenue != 0
        ? summary.grossRevenue
        : store.chartOfAccounts
            .where((a) => a.category.toLowerCase().startsWith('reven'))
            .fold(0.0, (sum, a) => sum + a.currentBalance);

    final expenseTotal = (summary.costOfGoodsSold + summary.operatingExpenses) != 0
        ? (summary.costOfGoodsSold + summary.operatingExpenses)
        : store.chartOfAccounts
            .where((a) => a.category.toLowerCase().startsWith('expense'))
            .fold(0.0, (sum, a) => sum + a.currentBalance);

    final netProfit = revenueTotal - expenseTotal;
    final netMargin = revenueTotal > 0 ? (netProfit / revenueTotal) * 100 : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 900;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Financial Overview', style: AppTypography.pageHeading),
                      const SizedBox(height: 4),
                      Text(
                        'Core executive summary of business solvency, profit & loss, and asset valuations.',
                        style: AppTypography.bodySecondary,
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => onNavigate?.call('chart_of_accounts'),
                        icon: const Icon(Icons.account_tree_outlined, size: 16),
                        label: const Text('Chart of Accounts'),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: () => onNavigate?.call('journal_entries'),
                        icon: const Icon(Icons.edit_note, size: 18),
                        label: const Text('Journal Entries'),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 32),

              // The 4 Primary Metric Cards Expanded Cleanly
              if (isWide) ...[
                // Top Row: Revenue & Operating Expenses
                Row(
                  children: [
                    Expanded(
                      child: StatCard(
                        title: 'Gross Revenue',
                        amount: revenueTotal,
                        trendPercent: 18.4,
                        comparisonPeriod: 'All commercial income & retail sales',
                        icon: Icons.trending_up,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: StatCard(
                        title: 'Operating Expenses',
                        amount: expenseTotal,
                        trendPercent: -4.2,
                        comparisonPeriod: 'Rent, utilities, inventory supplies & payroll',
                        icon: Icons.trending_down,
                        isNegativeAlert: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                // Bottom Row: Net Profit & Total Business Assets
                Row(
                  children: [
                    Expanded(
                      child: StatCard(
                        title: 'Net Profit',
                        amount: netProfit,
                        trendPercent: 22.8,
                        comparisonPeriod: '${netMargin.toStringAsFixed(1)}% Net Margin across active fiscal period',
                        icon: Icons.account_balance_wallet_outlined,
                        isNegativeAlert: netProfit < 0,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: StatCard(
                        title: 'Total Business Assets',
                        amount: assetTotal,
                        trendPercent: 12.5,
                        comparisonPeriod: 'Liquid bank funds, cash reserves, inventory & equipment',
                        icon: Icons.domain,
                      ),
                    ),
                  ],
                ),
              ] else ...[
                StatCard(
                  title: 'Gross Revenue',
                  amount: revenueTotal,
                  trendPercent: 18.4,
                  comparisonPeriod: 'All commercial income & retail sales',
                  icon: Icons.trending_up,
                ),
                const SizedBox(height: 16),
                StatCard(
                  title: 'Operating Expenses',
                  amount: expenseTotal,
                  trendPercent: -4.2,
                  comparisonPeriod: 'Rent, utilities, inventory supplies & payroll',
                  icon: Icons.trending_down,
                  isNegativeAlert: true,
                ),
                const SizedBox(height: 16),
                StatCard(
                  title: 'Net Profit',
                  amount: netProfit,
                  trendPercent: 22.8,
                  comparisonPeriod: '${netMargin.toStringAsFixed(1)}% Net Margin across active fiscal period',
                  icon: Icons.account_balance_wallet_outlined,
                  isNegativeAlert: netProfit < 0,
                ),
                const SizedBox(height: 16),
                StatCard(
                  title: 'Total Business Assets',
                  amount: assetTotal,
                  trendPercent: 12.5,
                  comparisonPeriod: 'Liquid bank funds, cash reserves, inventory & equipment',
                  icon: Icons.domain,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
