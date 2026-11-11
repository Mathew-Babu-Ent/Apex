import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';

/// Owner Dashboard adhering to Section 6 of the Frontend Design Blueprint.
/// Executive-level simplicity without overwhelming accounting jargon.
class DashboardScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const DashboardScreen({super.key, this.onNavigate});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  String _selectedDateRange = 'This Month';
  String _selectedChart = 'Financial Summary';

  String _mapTimeframe(String label) {
    switch (label) {
      case 'Today':
        return 'today';
      case 'This Week':
        return 'this_week';
      case 'This Year':
        return 'this_year';
      case 'All Time':
        return 'all_time';
      default:
        return 'this_month';
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final summary = store.dashboardSummary;
    final totalExpensesAndCogs = summary.costOfGoodsSold + summary.operatingExpenses;
    final lowStockProducts = store.products.where((p) => p.isLowStock).toList();
    final recentLogs = store.activityLogs.take(6).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header & Date Filter
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Dashboard', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text("Live operational & ledger metrics from PostgreSQL.", style: AppTypography.bodySecondary),
                ],
              ),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Refresh Live Metrics',
                    onPressed: store.isLoading
                        ? null
                        : () => store.refreshAll(timeframe: _mapTimeframe(_selectedDateRange)),
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedDateRange,
                        icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: AppColors.secondaryText),
                        style: AppTypography.bodyMedium,
                        items: ['Today', 'This Week', 'This Month', 'This Year', 'All Time']
                            .map((val) => DropdownMenuItem(value: val, child: Text(val)))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _selectedDateRange = val);
                            store.loadDashboard(timeframe: _mapTimeframe(val));
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),

          // 5 Live Financial Summary KPI Cards
          LayoutBuilder(
            builder: (context, constraints) {
              final bool isWide = constraints.maxWidth > 1100;

              if (isWide) {
                return Row(
                  children: [
                    Expanded(
                      child: StatCard(
                        title: 'Total Revenue',
                        amount: summary.grossRevenue,
                        comparisonPeriod: '${summary.salesCount} POS sales recorded',
                        icon: Icons.payments_outlined,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: StatCard(
                        title: 'COGS & Expenses',
                        amount: totalExpensesAndCogs,
                        comparisonPeriod: 'COGS + Operating Expenses',
                        icon: Icons.receipt_long_outlined,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: StatCard(
                        title: 'Net Profit',
                        amount: summary.netProfit,
                        comparisonPeriod: '${summary.netProfitMarginPercentage.toStringAsFixed(1)}% net margin',
                        icon: Icons.trending_up,
                        isNegativeAlert: summary.netProfit < 0,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: StatCard(
                        title: 'Receivables (1200)',
                        amount: summary.accountsReceivable,
                        comparisonPeriod: 'unpaid B2B invoices',
                        icon: Icons.hourglass_top,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: StatCard(
                        title: 'Payables (2010)',
                        amount: summary.accountsPayable,
                        comparisonPeriod: 'due to vendors',
                        icon: Icons.assignment_outlined,
                      ),
                    ),
                  ],
                );
              } else {
                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    SizedBox(
                      width: 280,
                      child: StatCard(
                        title: 'Total Revenue',
                        amount: summary.grossRevenue,
                        comparisonPeriod: '${summary.salesCount} POS sales',
                        icon: Icons.payments_outlined,
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: StatCard(
                        title: 'Net Profit',
                        amount: summary.netProfit,
                        comparisonPeriod: '${summary.netProfitMarginPercentage.toStringAsFixed(1)}% net margin',
                        icon: Icons.trending_up,
                        isNegativeAlert: summary.netProfit < 0,
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: StatCard(
                        title: 'Cash & Bank Liquidity',
                        amount: summary.totalCashLiquidity,
                        comparisonPeriod: '1010 + 1020 + 1030',
                        icon: Icons.account_balance_wallet_outlined,
                      ),
                    ),
                  ],
                );
              }
            },
          ),

          const SizedBox(height: 24),

          // Charts & Overview Section
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: AppCard(
                  title: _selectedChart,
                  subtitle: _selectedChart == 'Financial Summary'
                      ? 'Live comparison of Revenue, Cost of Goods Sold, Operating Expenses & Net Profit'
                      : 'Live payment method mix across completed POS sales',
                  action: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedChart,
                        icon: const Icon(Icons.keyboard_arrow_down, size: 16, color: AppColors.secondaryText),
                        style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600, color: AppColors.primaryAccent),
                        items: const [
                          'Financial Summary',
                          'Payment Method Mix',
                        ].map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedChart = val);
                        },
                      ),
                    ),
                  ),
                  child: SizedBox(
                    height: 280,
                    child: _buildSelectedChart(summary),
                  ),
                ),
              ),

              const SizedBox(width: 20),

              // Inventory Alerts (Section 6.5)
              Expanded(
                flex: 2,
                child: AppCard(
                  title: 'Low Stock Alerts',
                  subtitle: 'Products reaching or below reorder threshold',
                  action: TextButton(
                    onPressed: () => widget.onNavigate?.call('inventory'),
                    child: Text('View Inventory', style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent)),
                  ),
                  child: lowStockProducts.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text('All stock levels are healthy.', style: AppTypography.bodySecondary),
                        )
                      : Column(
                          children: lowStockProducts.map((prod) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(prod.name, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                                          const SizedBox(height: 2),
                                          Text('SKU: ${prod.sku} • Reorder at ${prod.reorderThreshold}', style: AppTypography.metadata, overflow: TextOverflow.ellipsis),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Row(
                                      children: [
                                        Text('${prod.stockQuantity} ${prod.unit}', style: AppTypography.financialTableAmount.copyWith(color: AppColors.danger)),
                                        const SizedBox(width: 8),
                                        const StatusBadge(label: 'Low Stock', variant: BadgeVariant.danger),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Lower Grid: Top-Selling Products & Recent Activity
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top-Selling Products Table
              Expanded(
                flex: 3,
                child: AppCard(
                  title: 'Top-Selling Products',
                  subtitle: 'Ranked by revenue generation in current fiscal cycle',
                  child: summary.topSellingProducts.isEmpty && store.products.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text('No product sales recorded yet.', style: AppTypography.bodySecondary),
                        )
                      : Table(
                          columnWidths: const {
                            0: FlexColumnWidth(3),
                            1: FlexColumnWidth(1.2),
                            2: FlexColumnWidth(1.5),
                            3: FlexColumnWidth(1.2),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                              ),
                              children: [
                                Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Product', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Units Sold', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Revenue', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('% Share', style: AppTypography.tableHeader)),
                              ],
                            ),
                            ...((summary.topSellingProducts.isNotEmpty
                                    ? summary.topSellingProducts
                                    : store.products.take(4).map((p) => {
                                          'name': p.name,
                                          'sku': p.sku,
                                          'quantitySold': 0,
                                          'totalRevenue': 0.0,
                                        }).toList())
                                .map((row) {
                              final rev = (row['totalRevenue'] as num?)?.toDouble() ?? 0.0;
                              final qty = (row['quantitySold'] as num?)?.toInt() ?? 0;
                              final share = summary.grossSales > 0 ? (rev / summary.grossSales) * 100 : 0.0;
                              return TableRow(
                                decoration: const BoxDecoration(
                                  border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                                ),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(row['name']?.toString() ?? 'Item', style: AppTypography.bodyMedium),
                                        Text(row['sku']?.toString() ?? '', style: AppTypography.metadata),
                                      ],
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    child: Text('$qty pcs', style: AppTypography.tableCell),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    child: Text(CurrencyFormatter.formatBHD(rev), style: AppTypography.financialTableAmount),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    child: Text('${share.toStringAsFixed(1)}%', style: AppTypography.tableCell),
                                  ),
                                ],
                              );
                            })),
                          ],
                        ),
                ),
              ),

              const SizedBox(width: 20),

              // Recent Business Activity
              Expanded(
                flex: 2,
                child: AppCard(
                  title: 'Recent Activity',
                  subtitle: 'Audit-logged business transactions',
                  action: TextButton(
                    onPressed: () => widget.onNavigate?.call('logs'),
                    child: Text('All Logs', style: AppTypography.buttonText.copyWith(color: AppColors.primaryAccent)),
                  ),
                  child: recentLogs.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text('No audit events recorded yet.', style: AppTypography.bodySecondary),
                        )
                      : Column(
                          children: recentLogs.map((log) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: AppColors.surfaceSubtle,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: AppColors.border),
                                    ),
                                    child: const Icon(Icons.bolt_outlined, size: 16, color: AppColors.primaryAccent),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Expanded(
                                              child: Text(log.action, style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '${log.timestamp.hour.toString().padLeft(2, '0')}:${log.timestamp.minute.toString().padLeft(2, '0')}',
                                              style: AppTypography.metadata,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${log.memberName} • ${log.relatedRecord}',
                                          style: AppTypography.metadata,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedChart(dynamic summary) {
    if (_selectedChart == 'Payment Method Mix') {
      final breakdown = summary.paymentBreakdown as Map<String, double>;
      if (breakdown.isEmpty) {
        return Center(
          child: Text('No completed POS sales yet in this period.', style: AppTypography.bodySecondary),
        );
      }
      final total = breakdown.values.fold(0.0, (s, v) => s + v);
      final colors = [AppColors.primaryAccent, AppColors.success, AppColors.warning, AppColors.danger];
      final entries = breakdown.entries.toList();
      return Row(
        children: [
          Expanded(
            flex: 3,
            child: PieChart(
              PieChartData(
                sectionsSpace: 2,
                centerSpaceRadius: 36,
                sections: [
                  for (int i = 0; i < entries.length; i++)
                    PieChartSectionData(
                      color: colors[i % colors.length],
                      value: entries[i].value,
                      title: total > 0 ? '${((entries[i].value / total) * 100).toStringAsFixed(0)}%' : '0%',
                      radius: 46,
                      titleStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < entries.length; i++)
                  _buildPieLegend(
                    '${entries[i].key} (${CurrencyFormatter.formatBHD(entries[i].value)})',
                    colors[i % colors.length],
                  ),
              ],
            ),
          ),
        ],
      );
    }

    final rev = summary.grossRevenue as double;
    final cogs = summary.costOfGoodsSold as double;
    final exp = summary.operatingExpenses as double;
    final net = (summary.netProfit as double) > 0 ? (summary.netProfit as double) : 0.0;

    return BarChart(
      BarChartData(
        barGroups: [
          BarChartGroupData(x: 0, barRods: [BarChartRodData(toY: rev, color: AppColors.primaryAccent, width: 24, borderRadius: BorderRadius.circular(4))]),
          BarChartGroupData(x: 1, barRods: [BarChartRodData(toY: cogs, color: AppColors.warning, width: 24, borderRadius: BorderRadius.circular(4))]),
          BarChartGroupData(x: 2, barRods: [BarChartRodData(toY: exp, color: AppColors.danger, width: 24, borderRadius: BorderRadius.circular(4))]),
          BarChartGroupData(x: 3, barRods: [BarChartRodData(toY: net, color: AppColors.success, width: 24, borderRadius: BorderRadius.circular(4))]),
        ],
        gridData: const FlGridData(show: true, drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 48, getTitlesWidget: (v, m) => Text(v.toStringAsFixed(0), style: AppTypography.metadata))),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (v, m) {
                const labels = ['Revenue', 'COGS', 'Expenses', 'Net Profit'];
                final idx = v.toInt();
                if (idx >= 0 && idx < labels.length) {
                  return Padding(padding: const EdgeInsets.only(top: 6), child: Text(labels[idx], style: AppTypography.metadata));
                }
                return const SizedBox.shrink();
              },
            ),
          ),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
      ),
    );
  }

  Widget _buildPieLegend(String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Flexible(child: Text(label, style: AppTypography.metadata, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}
