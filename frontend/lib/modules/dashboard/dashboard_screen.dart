import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';
import '../onboarding/month1_onboarding_dialog.dart';
import 'widgets/dashboard_onboarding_card.dart';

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final store = ApexScope.of(context).apexStore;
        if (!store.hasLoadedDashboard) {
          store.loadDashboard(timeframe: _mapTimeframe(_selectedDateRange));
        }
      }
    });
  }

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
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final summary = store.dashboardSummary;
    final totalExpensesAndCogs = summary.costOfGoodsSold + summary.operatingExpenses;
    final lowStockProducts = store.products.where((p) => p.isLowStock).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header & Date Filter
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Dashboard', style: AppTypography.pageHeading),
                    const SizedBox(height: 4),
                    Text("Live operational & ledger metrics from local DB & cloud sync.", style: AppTypography.bodySecondary),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => Month1OnboardingDialog.open(context),
                      icon: const Icon(Icons.upload_file_outlined, size: 17),
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Import Month-1 Books'),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.warning.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
                            ),
                            child: const Text(
                              'BETA',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.warning,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh Live Metrics',
                      onPressed: store.isLoading
                          ? null
                          : () => store.refreshAll(timeframe: _mapTimeframe(_selectedDateRange)),
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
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
          ),

          const SizedBox(height: 24),

          // Onboarding Setup Guide Placeholder (Zoho Books pattern with Instagram-style segmented progress)
          DashboardOnboardingCard(onNavigate: widget.onNavigate),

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
                        title: 'Receivables',
                        amount: summary.accountsReceivable,
                        comparisonPeriod: 'unpaid B2B invoices',
                        icon: Icons.hourglass_top,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: StatCard(
                        title: 'Payables',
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
                        comparisonPeriod: 'Cash & Bank deposits',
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
    final rawNet = summary.netProfit as double;
    final net = rawNet > 0 ? rawNet : 0.0;
    final maxVal = [rev, cogs, exp, net, 10.0].reduce((a, b) => a > b ? a : b);
    final chartMaxY = (maxVal * 1.18).ceilToDouble();

    final items = [
      (label: 'Revenue', value: rev, color: AppColors.primaryAccent),
      (label: 'COGS', value: cogs, color: AppColors.warning),
      (label: 'Expenses', value: exp, color: AppColors.danger),
      (label: rawNet < 0 ? 'Net Loss' : 'Net Profit', value: rawNet, color: rawNet < 0 ? AppColors.danger : AppColors.success),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: items
              .map(
                (it) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: it.color, borderRadius: BorderRadius.circular(3)),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${it.label}: ${CurrencyFormatter.formatBHD(it.value)}',
                      style: AppTypography.metadata.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryText,
                      ),
                    ),
                  ],
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: BarChart(
            BarChartData(
              maxY: chartMaxY,
              alignment: BarChartAlignment.spaceAround,
              barTouchData: BarTouchData(
                enabled: true,
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => const Color(0xFF0F172A),
                  tooltipPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  tooltipMargin: 8,
                  getTooltipItem: (group, groupIndex, rod, rodIndex) {
                    final item = items[group.x];
                    return BarTooltipItem(
                      '${item.label}\n${CurrencyFormatter.formatBHD(item.value)}',
                      const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    );
                  },
                ),
              ),
              barGroups: [
                for (int i = 0; i < items.length; i++)
                  BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: items[i].value > 0 ? items[i].value : 0.0,
                        color: items[i].color,
                        width: 36,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                        backDrawRodData: BackgroundBarChartRodData(
                          show: true,
                          toY: chartMaxY,
                          color: AppColors.surfaceSubtle,
                        ),
                      ),
                    ],
                  ),
              ],
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) => const FlLine(
                  color: AppColors.borderSubtle,
                  strokeWidth: 1,
                  dashArray: [4, 4],
                ),
              ),
              borderData: FlBorderData(
                show: true,
                border: const Border(
                  bottom: BorderSide(color: AppColors.border, width: 1),
                ),
              ),
              titlesData: FlTitlesData(
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 54,
                    getTitlesWidget: (v, m) {
                      if (v == m.max) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          v >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : v.toStringAsFixed(0),
                          style: AppTypography.metadata,
                          textAlign: TextAlign.right,
                        ),
                      );
                    },
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    getTitlesWidget: (v, m) {
                      final idx = v.toInt();
                      if (idx >= 0 && idx < items.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            items[idx].label,
                            style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              ),
            ),
          ),
        ),
      ],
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
