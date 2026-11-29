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
        final picked = await showDialog<DateTimeRange>(
          context: context,
          builder: (ctx) => _DesktopDateRangeDialog(
            initialRange: selectedRange ??
                DateTimeRange(
                  start: todayStart.subtract(const Duration(days: 30)),
                  end: todayEnd,
                ),
          ),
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
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.all_inclusive_rounded, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('All Dates', overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            PopupMenuItem(
              value: DateRangePreset.today,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.today_outlined, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('Today', overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            PopupMenuItem(
              value: DateRangePreset.last7Days,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.date_range_outlined, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('Last 7 Days', overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            PopupMenuItem(
              value: DateRangePreset.thisMonth,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.calendar_view_month_outlined, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('This Month', overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            PopupMenuDivider(),
            PopupMenuItem(
              value: DateRangePreset.custom,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_calendar_outlined, size: 16),
                  SizedBox(width: 8),
                  Flexible(child: Text('Custom Date Range...', overflow: TextOverflow.ellipsis)),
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

/// Compact fixed-size desktop modal for picking a start & end date without
/// stretching full-screen or vertically scrolling a multi-month calendar list.
class _DesktopDateRangeDialog extends StatefulWidget {
  final DateTimeRange initialRange;

  const _DesktopDateRangeDialog({required this.initialRange});

  @override
  State<_DesktopDateRangeDialog> createState() => _DesktopDateRangeDialogState();
}

class _DesktopDateRangeDialogState extends State<_DesktopDateRangeDialog> {
  late DateTime _startDate;
  late DateTime _endDate;
  bool _editingStart = true;

  @override
  void initState() {
    super.initState();
    _startDate = DateTime(
      widget.initialRange.start.year,
      widget.initialRange.start.month,
      widget.initialRange.start.day,
    );
    _endDate = DateTime(
      widget.initialRange.end.year,
      widget.initialRange.end.month,
      widget.initialRange.end.day,
    );
    if (_endDate.isBefore(_startDate)) {
      _endDate = _startDate;
    }
  }

  void _applyQuickPreset(int daysBack) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      _endDate = today;
      _startDate = daysBack == 0 ? today : today.subtract(Duration(days: daysBack));
    });
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('dd MMM yyyy');
    final firstDate = DateTime(2020, 1, 1);
    final lastDate = DateTime(DateTime.now().year + 5, 12, 31);
    final activeDate = _editingStart ? _startDate : _endDate;

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Select Date Range', style: AppTypography.cardHeading),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ActionChip(
                    label: const Text('Today'),
                    onPressed: () => _applyQuickPreset(0),
                  ),
                  ActionChip(
                    label: const Text('7 Days'),
                    onPressed: () => _applyQuickPreset(6),
                  ),
                  ActionChip(
                    label: const Text('30 Days'),
                    onPressed: () => _applyQuickPreset(29),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _editingStart = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: _editingStart ? AppColors.primaryAccentLight : AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _editingStart ? AppColors.primaryAccent : AppColors.border,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('From Date', style: AppTypography.metadata),
                            const SizedBox(height: 2),
                            Text(
                              fmt.format(_startDate),
                              style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _editingStart = false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: !_editingStart ? AppColors.primaryAccentLight : AppColors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: !_editingStart ? AppColors.primaryAccent : AppColors.border,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('To Date', style: AppTypography.metadata),
                            const SizedBox(height: 2),
                            Text(
                              fmt.format(_endDate),
                              style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 310,
                child: CalendarDatePicker(
                  key: ValueKey('${_editingStart ? 'start' : 'end'}-${activeDate.toIso8601String()}'),
                  initialDate: activeDate,
                  firstDate: _editingStart ? firstDate : _startDate,
                  lastDate: lastDate,
                  onDateChanged: (picked) {
                    setState(() {
                      if (_editingStart) {
                        _startDate = picked;
                        if (_endDate.isBefore(picked)) {
                          _endDate = picked;
                        }
                        _editingStart = false;
                      } else {
                        _endDate = picked;
                      }
                    });
                  },
                ),
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: AppColors.borderSubtle),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(
                      context,
                      DateTimeRange(start: _startDate, end: _endDate),
                    ),
                    child: const Text('Apply Range'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
