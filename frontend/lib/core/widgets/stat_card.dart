import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../utils/currency_formatter.dart';

/// Financial Summary Metric Card adhering to Section 6.2 of the Blueprint.
class StatCard extends StatelessWidget {
  final String title;
  final double amount;
  final double? trendPercent;
  final String? comparisonPeriod;
  final IconData icon;
  final bool isNegativeAlert;

  const StatCard({
    super.key,
    required this.title,
    required this.amount,
    this.trendPercent,
    this.comparisonPeriod = 'vs last period',
    required this.icon,
    this.isNegativeAlert = false,
  });

  @override
  Widget build(BuildContext context) {
    final bool isPositive = (trendPercent ?? 0) >= 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.cardHeading.copyWith(color: AppColors.secondaryText),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border, width: 1),
                ),
                child: Icon(icon, size: 16, color: AppColors.secondaryText),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              CurrencyFormatter.formatBHD(amount),
              style: AppTypography.financialMetricLarge,
            ),
          ),
          const SizedBox(height: 12),
          if (trendPercent != null)
            Row(
              children: [
                Icon(
                  isPositive ? Icons.trending_up : Icons.trending_down,
                  size: 14,
                  color: isPositive ? AppColors.success : AppColors.danger,
                ),
                const SizedBox(width: 4),
                Text(
                  '${isPositive ? '+' : ''}${trendPercent!.toStringAsFixed(1)}%',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isPositive ? AppColors.success : AppColors.danger,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    comparisonPeriod!,
                    style: AppTypography.metadata,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            )
          else
            Text(
              'As of today',
              style: AppTypography.metadata,
            ),
        ],
      ),
    );
  }
}
