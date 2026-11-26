import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Quick presets for timeframe filtering alongside module search inputs.
enum DateRangePreset { all, today, last7Days, thisMonth, custom }

/// Evaluates whether [value] falls inclusively within [range] (local day bounds).
bool matchesDateRange(DateTime? value, DateTimeRange? range) {
  if (range == null) return true;
  if (value == null) return false;
  final local = value.toLocal();
  final start = DateTime(range.start.year, range.start.month, range.start.day);
  final end = DateTime(range.end.year, range.end.month, range.end.day, 23, 59, 59, 999);
  return !local.isBefore(start) && !local.isAfter(end);
}

/// Compact reusable date-range filter chip/menu integrated beside module search bars.
class DateRangeFilterButton extends StatelessWidget {
  final DateTimeRange? selectedRange;
  final ValueChanged<DateTimeRange?> onChanged;
  final String defaultLabel;

  const DateRangeFilterButton({
    super.key,
    required this.selectedRange,
    required this.onChanged,
    this.defaultLabel = 'All Dates',
  });

  String _formatLabel() {
    final range = selectedRange;
    if (range == null) return defaultLabel;
    final fmt = DateFormat('dd MMM yy');
    final s = fmt.format(range.start);
    final e = fmt.format(range.end);
    return s == e ? s : '$s – $e';
  }

  Future<void> _handlePreset(BuildContext context, DateRangePreset preset) async {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);

    switch (preset) {
      case DateRangePreset.all:
        onChanged(null);
        return;
      case DateRangePreset.today:
        onChanged(DateTimeRange(start: todayStart, end: todayEnd));
        return;
      case DateRangePreset.last7Days:
        onChanged(DateTimeRange(
          start: todayStart.subtract(const Duration(days: 6)),
          end: todayEnd,
        ));
        return;
      case DateRangePreset.thisMonth:
        onChanged(DateTimeRange(
          start: DateTime(now.year, now.month, 1),
          end: todayEnd,
        ));
        return;
      case DateRangePreset.custom:
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2020, 1, 1),
          lastDate: DateTime(now.year + 5, 12, 31),
          initialDateRange: selectedRange ??
              DateTimeRange(
                start: todayStart.subtract(const Duration(days: 30)),
                end: todayEnd,
              ),
          helpText: 'Filter by Date Range',
          builder: (ctx, child) {
            return Theme(
              data: Theme.of(ctx).copyWith(
                colorScheme: ColorScheme.light(
                  primary: AppColors.primaryAccent,
                  onPrimary: Colors.white,
                  surface: AppColors.surface,
                  onSurface: AppColors.primaryText,
                ),
              ),
              child: child!,
            );
          },
        );
        if (picked != null) {
          onChanged(DateTimeRange(
            start: DateTime(picked.start.year, picked.start.month, picked.start.day),
            end: DateTime(picked.end.year, picked.end.month, picked.end.day, 23, 59, 59),
          ));
        }
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isActive = selectedRange != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<DateRangePreset>(
          tooltip: 'Filter by date range',
          onSelected: (preset) => _handlePreset(context, preset),
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: DateRangePreset.all,
              child: Row(
                children: [
                  Icon(Icons.all_inclusive_rounded, size: 16),
                  SizedBox(width: 8),
                  Text('All Dates'),
                ],
              ),
            ),
            PopupMenuItem(
              value: DateRangePreset.today,
              child: Row(
                children: [
                  Icon(Icons.today_outlined, size: 16),
                  SizedBox(width: 8),
                  Text('Today'),
                ],
              ),
            ),
            PopupMenuItem(
              value: DateRangePreset.last7Days,
              child: Row(
                children: [
                  Icon(Icons.date_range_outlined, size: 16),
                  SizedBox(width: 8),
                  Text('Last 7 Days'),
                ],
              ),
            ),
            PopupMenuItem(
              value: DateRangePreset.thisMonth,
              child: Row(
                children: [
                  Icon(Icons.calendar_view_month_outlined, size: 16),
                  SizedBox(width: 8),
                  Text('This Month'),
                ],
              ),
            ),
            PopupMenuDivider(),
            PopupMenuItem(
              value: DateRangePreset.custom,
              child: Row(
                children: [
                  Icon(Icons.edit_calendar_outlined, size: 16),
                  SizedBox(width: 8),
                  Text('Custom Date Range...'),
                ],
              ),
            ),
          ],
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isActive ? AppColors.primaryAccentLight : AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isActive ? AppColors.primaryAccent : AppColors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.date_range_rounded,
                  size: 16,
                  color: isActive ? AppColors.primaryAccent : AppColors.secondaryText,
                ),
                const SizedBox(width: 6),
                Text(
                  _formatLabel(),
                  style: AppTypography.bodyMedium.copyWith(
                    fontSize: 12.5,
                    fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                    color: isActive ? AppColors.primaryAccent : AppColors.primaryText,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_drop_down,
                  size: 18,
                  color: isActive ? AppColors.primaryAccent : AppColors.secondaryText,
                ),
              ],
            ),
          ),
        ),
        if (isActive) ...[
          const SizedBox(width: 4),
          Tooltip(
            message: 'Clear date range',
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => onChanged(null),
              child: Container(
                height: 36,
                width: 32,
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Icon(Icons.close_rounded, size: 15, color: AppColors.secondaryText),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
