import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Standard period presets shared across Profit & Loss and Trial Balance (Date Range mode).
enum ReportPeriodPreset {
  today('Today'),
  yesterday('Yesterday'),
  thisWeek('This Week'),
  lastWeek('Last Week'),
  thisMonth('This Month'),
  lastMonth('Last Month'),
  thisQuarter('This Quarter'),
  lastQuarter('Last Quarter'),
  monthToDate('Month to Date'),
  quarterToDate('Quarter to Date'),
  yearToDate('Year to Date'),
  thisFinancialYear('This Financial Year'),
  previousFinancialYear('Previous Financial Year'),
  custom('Custom Date Range');

  final String label;
  const ReportPeriodPreset(this.label);
}

/// Point-in-time presets shared across Balance Sheet and Trial Balance (As-of Date mode).
enum ReportAsOfPreset {
  today('Today'),
  yesterday('Yesterday'),
  monthEnd('Month End'),
  lastMonthEnd('Last Month End'),
  quarterEnd('Quarter End'),
  previousQuarterEnd('Previous Quarter End'),
  financialYearEnd('Financial Year End'),
  custom('Custom Date');

  final String label;
  const ReportAsOfPreset(this.label);
}

/// Comparison modes for Profit & Loss and Balance Sheet.
enum ReportComparisonMode {
  none('No Comparison'),
  previousPeriod('Previous Period'),
  previousYear('Previous Year'),
  custom('Custom Comparison');

  final String label;
  const ReportComparisonMode(this.label);
}

/// Resolves exact start/end dates and point-in-time dates using the business's configured
/// financial year (`fiscalYearStartMonth`, `fiscalYearStartDay`).
class ReportDatePresets {
  static final DateFormat _iso = DateFormat('yyyy-MM-dd');
  static final DateFormat _human = DateFormat('d MMM yyyy');

  static String formatIso(DateTime d) => _iso.format(DateTime(d.year, d.month, d.day));

  static String formatHuman(DateTime d) => _human.format(DateTime(d.year, d.month, d.day));

  static String formatRangeLabel(DateTimeRange range) {
    return '${formatHuman(range.start)} – ${formatHuman(range.end)}';
  }

  static DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime _clampedDate(int year, int month, int day) {
    final maxDays = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, day.clamp(1, maxDays));
  }

  /// Returns the start date of the financial year containing [anchor].
  static DateTime financialYearStartFor(
    DateTime anchor, {
    int fyMonth = 1,
    int fyDay = 1,
  }) {
    final safeMonth = fyMonth.clamp(1, 12);
    final ref = _dayOnly(anchor);
    var candidate = _clampedDate(ref.year, safeMonth, fyDay);
    if (candidate.isAfter(ref)) {
      candidate = _clampedDate(ref.year - 1, safeMonth, fyDay);
    }
    return candidate;
  }

  /// Returns the end date (inclusive) of the financial year containing [anchor].
  static DateTime financialYearEndFor(
    DateTime anchor, {
    int fyMonth = 1,
    int fyDay = 1,
  }) {
    final fyStart = financialYearStartFor(anchor, fyMonth: fyMonth, fyDay: fyDay);
    final nextStart = _clampedDate(fyStart.year + 1, fyMonth.clamp(1, 12), fyDay);
    return nextStart.subtract(const Duration(days: 1));
  }

  /// Returns the fiscal quarter index (0..3) and start/end dates containing [anchor].
  static DateTimeRange fiscalQuarterFor(
    DateTime anchor, {
    int fyMonth = 1,
    int fyDay = 1,
    int quarterOffset = 0,
  }) {
    final fyStart = financialYearStartFor(anchor, fyMonth: fyMonth, fyDay: fyDay);
    final ref = _dayOnly(anchor);
    int monthsElapsed = (ref.year - fyStart.year) * 12 + (ref.month - fyStart.month);
    if (ref.day < fyStart.day) monthsElapsed -= 1;
    final currentQ = (monthsElapsed ~/ 3).clamp(0, 3);
    final targetTotalQuarters = currentQ + quarterOffset;

    final startMonthZeroBased = (fyStart.month - 1) + (targetTotalQuarters * 3);
    final startYear = fyStart.year + (startMonthZeroBased >= 0 ? startMonthZeroBased ~/ 12 : ((startMonthZeroBased - 11) ~/ 12));
    final startMonth = ((startMonthZeroBased % 12) + 12) % 12 + 1;

    final qStart = _clampedDate(startYear, startMonth, fyDay);
    final nextStartMonthZeroBased = startMonthZeroBased + 3;
    final nextYear = fyStart.year + (nextStartMonthZeroBased >= 0 ? nextStartMonthZeroBased ~/ 12 : ((nextStartMonthZeroBased - 11) ~/ 12));
    final nextMonth = ((nextStartMonthZeroBased % 12) + 12) % 12 + 1;
    final qEnd = _clampedDate(nextYear, nextMonth, fyDay).subtract(const Duration(days: 1));
    return DateTimeRange(start: qStart, end: qEnd);
  }

  /// Resolves a [ReportPeriodPreset] into an inclusive [DateTimeRange].
  static DateTimeRange resolvePeriod(
    ReportPeriodPreset preset, {
    DateTime? now,
    int fyMonth = 1,
    int fyDay = 1,
    DateTimeRange? customRange,
  }) {
    final today = _dayOnly(now ?? DateTime.now());
    switch (preset) {
      case ReportPeriodPreset.today:
        return DateTimeRange(start: today, end: today);
      case ReportPeriodPreset.yesterday:
        final y = today.subtract(const Duration(days: 1));
        return DateTimeRange(start: y, end: y);
      case ReportPeriodPreset.thisWeek:
        // Sunday-to-Saturday or Monday-to-Sunday (ISO weekday Monday=1..Sunday=7; Bahrain workweek Sun-Thu, using Mon-Sun/Sun-Sat consistently)
        final daysSinceSunday = today.weekday % 7;
        final start = today.subtract(Duration(days: daysSinceSunday));
        final end = start.add(const Duration(days: 6));
        return DateTimeRange(start: start, end: end);
      case ReportPeriodPreset.lastWeek:
        final daysSinceSunday = today.weekday % 7;
        final thisStart = today.subtract(Duration(days: daysSinceSunday));
        final start = thisStart.subtract(const Duration(days: 7));
        final end = thisStart.subtract(const Duration(days: 1));
        return DateTimeRange(start: start, end: end);
      case ReportPeriodPreset.thisMonth:
        return DateTimeRange(
          start: DateTime(today.year, today.month, 1),
          end: DateTime(today.year, today.month + 1, 0),
        );
      case ReportPeriodPreset.lastMonth:
        return DateTimeRange(
          start: DateTime(today.year, today.month - 1, 1),
          end: DateTime(today.year, today.month, 0),
        );
      case ReportPeriodPreset.thisQuarter:
        return fiscalQuarterFor(today, fyMonth: fyMonth, fyDay: fyDay, quarterOffset: 0);
      case ReportPeriodPreset.lastQuarter:
        return fiscalQuarterFor(today, fyMonth: fyMonth, fyDay: fyDay, quarterOffset: -1);
      case ReportPeriodPreset.monthToDate:
        return DateTimeRange(start: DateTime(today.year, today.month, 1), end: today);
      case ReportPeriodPreset.quarterToDate:
        final q = fiscalQuarterFor(today, fyMonth: fyMonth, fyDay: fyDay, quarterOffset: 0);
        return DateTimeRange(start: q.start, end: today.isBefore(q.start) ? q.start : today);
      case ReportPeriodPreset.yearToDate:
        final fyStart = financialYearStartFor(today, fyMonth: fyMonth, fyDay: fyDay);
        return DateTimeRange(start: fyStart, end: today);
      case ReportPeriodPreset.thisFinancialYear:
        return DateTimeRange(
          start: financialYearStartFor(today, fyMonth: fyMonth, fyDay: fyDay),
          end: financialYearEndFor(today, fyMonth: fyMonth, fyDay: fyDay),
        );
      case ReportPeriodPreset.previousFinancialYear:
        final thisStart = financialYearStartFor(today, fyMonth: fyMonth, fyDay: fyDay);
        final prevAnchor = thisStart.subtract(const Duration(days: 1));
        return DateTimeRange(
          start: financialYearStartFor(prevAnchor, fyMonth: fyMonth, fyDay: fyDay),
          end: prevAnchor,
        );
      case ReportPeriodPreset.custom:
        return customRange ??
            DateTimeRange(
              start: DateTime(today.year, today.month, 1),
              end: today,
            );
    }
  }

  /// Resolves a [ReportAsOfPreset] into a single cutoff [DateTime].
  static DateTime resolveAsOf(
    ReportAsOfPreset preset, {
    DateTime? now,
    int fyMonth = 1,
    int fyDay = 1,
    DateTime? customDate,
  }) {
    final today = _dayOnly(now ?? DateTime.now());
    switch (preset) {
      case ReportAsOfPreset.today:
        return today;
      case ReportAsOfPreset.yesterday:
        return today.subtract(const Duration(days: 1));
      case ReportAsOfPreset.monthEnd:
        return DateTime(today.year, today.month + 1, 0);
      case ReportAsOfPreset.lastMonthEnd:
        return DateTime(today.year, today.month, 0);
      case ReportAsOfPreset.quarterEnd:
        return fiscalQuarterFor(today, fyMonth: fyMonth, fyDay: fyDay, quarterOffset: 0).end;
      case ReportAsOfPreset.previousQuarterEnd:
        return fiscalQuarterFor(today, fyMonth: fyMonth, fyDay: fyDay, quarterOffset: -1).end;
      case ReportAsOfPreset.financialYearEnd:
        return financialYearEndFor(today, fyMonth: fyMonth, fyDay: fyDay);
      case ReportAsOfPreset.custom:
        return customDate != null ? _dayOnly(customDate) : today;
    }
  }

  /// Computes a matching comparison [DateTimeRange] for P&L comparisons.
  static DateTimeRange? resolveComparisonRange(
    ReportComparisonMode mode,
    DateTimeRange current, {
    DateTimeRange? customComparison,
  }) {
    switch (mode) {
      case ReportComparisonMode.none:
        return null;
      case ReportComparisonMode.previousPeriod:
        // If current spans full calendar months (e.g. Oct 1..Oct 31), shift by whole months cleanly
        final isFullMonthStart = current.start.day == 1;
        final isMonthEnd =
            current.end.day == DateTime(current.end.year, current.end.month + 1, 0).day;
        if (isFullMonthStart && isMonthEnd) {
          final months = (current.end.year - current.start.year) * 12 +
              (current.end.month - current.start.month) +
              1;
          final prevEnd = DateTime(current.start.year, current.start.month, 0);
          final prevStart = DateTime(current.start.year, current.start.month - months, 1);
          return DateTimeRange(start: prevStart, end: prevEnd);
        }
        final spanDays = current.end.difference(current.start).inDays + 1;
        final prevEnd = current.start.subtract(const Duration(days: 1));
        final prevStart = prevEnd.subtract(Duration(days: spanDays - 1));
        return DateTimeRange(start: prevStart, end: prevEnd);
      case ReportComparisonMode.previousYear:
        return DateTimeRange(
          start: _clampedDate(current.start.year - 1, current.start.month, current.start.day),
          end: _clampedDate(current.end.year - 1, current.end.month, current.end.day),
        );
      case ReportComparisonMode.custom:
        return customComparison;
    }
  }

  /// Computes a matching comparison As-Of [DateTime] for Balance Sheet / Trial Balance.
  static DateTime? resolveComparisonAsOf(
    ReportComparisonMode mode,
    DateTime current, {
    DateTime? customComparison,
  }) {
    switch (mode) {
      case ReportComparisonMode.none:
        return null;
      case ReportComparisonMode.previousPeriod:
        return DateTime(current.year, current.month, 0);
      case ReportComparisonMode.previousYear:
        return _clampedDate(current.year - 1, current.month, current.day);
      case ReportComparisonMode.custom:
        return customComparison != null ? _dayOnly(customComparison) : null;
    }
  }
}
