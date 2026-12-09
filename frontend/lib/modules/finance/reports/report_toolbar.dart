import 'package:flutter/material.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/report_date_presets.dart';

enum ReportKind { profitAndLoss, trialBalance, balanceSheet }

/// Shared Zoho-Books-inspired reporting header and filter bar across P&L, Trial Balance, and Balance Sheet.
class ReportToolbar extends StatelessWidget {
  final ReportKind kind;
  final String title;
  final String activeDateLabel;
  final int fyMonth;
  final int fyDay;

  // Date controls
  final bool isPeriodMode;
  final ReportPeriodPreset periodPreset;
  final DateTimeRange periodRange;
  final ValueChanged<ReportPeriodPreset> onPeriodPresetChanged;
  final ValueChanged<DateTimeRange> onCustomPeriodChanged;

  final ReportAsOfPreset asOfPreset;
  final DateTime asOfDate;
  final ValueChanged<ReportAsOfPreset> onAsOfPresetChanged;
  final ValueChanged<DateTime> onCustomAsOfChanged;

  // Trial Balance Mode
  final String tbMode; // AS_OF | RANGE
  final ValueChanged<String>? onTbModeChanged;

  // P&L Basis
  final String plBasis; // ACCRUAL | CASH
  final ValueChanged<String>? onPlBasisChanged;

  // Comparison controls
  final bool supportsComparison;
  final ReportComparisonMode comparisonMode;
  final DateTimeRange? customCompareRange;
  final DateTime? customCompareAsOf;
  final ValueChanged<ReportComparisonMode>? onComparisonModeChanged;
  final ValueChanged<DateTimeRange>? onCustomCompareRangeChanged;
  final ValueChanged<DateTime>? onCustomCompareAsOfChanged;

  // Account & Group Filters
  final String accountFilter; // ALL | WITH_TRANSACTIONS | NON_ZERO
  final ValueChanged<String> onAccountFilterChanged;
  final Set<String> selectedGroupIds;
  final Set<String> selectedAccountIds;
  final void Function(Set<String> groups, Set<String> accounts) onHierarchyFilterChanged;

  // Inline table search (does not alter totals)
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;

  // Actions
  final bool isLoading;
  final VoidCallback onBack;
  final VoidCallback onApply;
  final VoidCallback onReset;
  final VoidCallback onExportPdf;
  final VoidCallback onExportCsv;
  final VoidCallback onExportXlsx;
  final VoidCallback onPrint;
  final VoidCallback onFiscalYearUpdated;

  const ReportToolbar({
    super.key,
    required this.kind,
    required this.title,
    required this.activeDateLabel,
    required this.fyMonth,
    required this.fyDay,
    required this.isPeriodMode,
    required this.periodPreset,
    required this.periodRange,
    required this.onPeriodPresetChanged,
    required this.onCustomPeriodChanged,
    required this.asOfPreset,
    required this.asOfDate,
    required this.onAsOfPresetChanged,
    required this.onCustomAsOfChanged,
    this.tbMode = 'AS_OF',
    this.onTbModeChanged,
    this.plBasis = 'ACCRUAL',
    this.onPlBasisChanged,
    required this.supportsComparison,
    required this.comparisonMode,
    this.customCompareRange,
    this.customCompareAsOf,
    this.onComparisonModeChanged,
    this.onCustomCompareRangeChanged,
    this.onCustomCompareAsOfChanged,
    required this.accountFilter,
    required this.onAccountFilterChanged,
    required this.selectedGroupIds,
    required this.selectedAccountIds,
    required this.onHierarchyFilterChanged,
    required this.searchController,
    required this.onSearchChanged,
    required this.isLoading,
    required this.onBack,
    required this.onApply,
    required this.onReset,
    required this.onExportPdf,
    required this.onExportCsv,
    required this.onExportXlsx,
    required this.onPrint,
    required this.onFiscalYearUpdated,
  });

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  Future<void> _pickPeriodDate(BuildContext context, {required bool isStart, required bool isCompare}) async {
    final baseRange = isCompare
        ? (customCompareRange ??
            ReportDatePresets.resolveComparisonRange(ReportComparisonMode.previousPeriod, periodRange) ??
            periodRange)
        : periodRange;
    final initial = isStart ? baseRange.start : baseRange.end;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !context.mounted) return;
    final next = isStart
        ? DateTimeRange(start: picked, end: baseRange.end.isBefore(picked) ? picked : baseRange.end)
        : DateTimeRange(start: baseRange.start.isAfter(picked) ? picked : baseRange.start, end: picked);
    if (isCompare) {
      onCustomCompareRangeChanged?.call(next);
    } else {
      onCustomPeriodChanged(next);
    }
  }

  Future<void> _pickSingleDate(BuildContext context, {required bool isCompare}) async {
    final initial = isCompare ? (customCompareAsOf ?? asOfDate) : asOfDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    if (isCompare) {
      onCustomCompareAsOfChanged?.call(picked);
    } else {
      onCustomAsOfChanged(picked);
    }
  }

  Future<void> _openFiscalYearDialog(BuildContext context) async {
    int selectedMonth = fyMonth;
    int selectedDay = fyDay;
    final auth = ApexScope.of(context).authService;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Financial Year Configuration'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Configure your company\'s financial year start date. All Financial Year presets and Balance Sheet Retained Earnings cutoffs follow this setting.',
                  style: AppTypography.metadata,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  initialValue: selectedMonth,
                  decoration: const InputDecoration(
                    labelText: 'Start Month',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: List.generate(
                    12,
                    (i) => DropdownMenuItem(value: i + 1, child: Text(_months[i])),
                  ),
                  onChanged: (v) {
                    if (v != null) {
                      final maxDays = DateTime(2025, v + 1, 0).day;
                      setModalState(() {
                        selectedMonth = v;
                        if (selectedDay > maxDays) selectedDay = maxDays;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: selectedDay,
                  decoration: const InputDecoration(
                    labelText: 'Start Day',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: List.generate(
                    DateTime(2025, selectedMonth + 1, 0).day,
                    (i) => DropdownMenuItem(value: i + 1, child: Text('${i + 1}')),
                  ),
                  onChanged: (v) {
                    if (v != null) setModalState(() => selectedDay = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setModalState(() => saving = true);
                      final res = await auth.updateCompanySettings(
                        fiscalYearStartMonth: selectedMonth,
                        fiscalYearStartDay: selectedDay,
                      );
                      if (!ctx.mounted) return;
                      Navigator.of(ctx).pop();
                      if (res.success) {
                        onFiscalYearUpdated();
                      } else if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(res.error ?? 'Failed to update financial year.')),
                        );
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openHierarchyFilterDialog(BuildContext context) async {
    final store = ApexScope.of(context).apexStore;
    final groups = <AccountGroupNodeModel>[];
    void flatten(List<AccountGroupNodeModel> nodes) {
      for (final n in nodes) {
        groups.add(n);
        flatten(n.children);
      }
    }
    flatten(store.accountHierarchy?.groups ?? const []);
    final accounts = store.chartOfAccounts;

    final allowedCats = kind == ReportKind.profitAndLoss
        ? {'REVENUE', 'EXPENSE'}
        : kind == ReportKind.balanceSheet
            ? {'ASSET', 'LIABILITY', 'EQUITY'}
            : {'ASSET', 'LIABILITY', 'EQUITY', 'REVENUE', 'EXPENSE'};

    final allowedRoots = kind == ReportKind.profitAndLoss
        ? {'INCOME', 'EXPENSE'}
        : kind == ReportKind.balanceSheet
            ? {'ASSET', 'LIABILITY', 'EQUITY'}
            : {'ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE'};

    final filteredGroups = groups.where((g) => allowedRoots.contains(g.rootType)).toList();
    final filteredAccounts = accounts
        .where((a) => allowedCats.contains(a.category.toUpperCase()))
        .toList()
      ..sort((a, b) => a.code.compareTo(b.code));

    final tempGroups = Set<String>.from(selectedGroupIds);
    final tempAccounts = Set<String>.from(selectedAccountIds);
    String filterSearch = '';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final q = filterSearch.trim().toLowerCase();
          final visGroups = filteredGroups
              .where((g) => q.isEmpty || g.name.toLowerCase().contains(q) || (g.code ?? '').toLowerCase().contains(q))
              .toList();
          final visAccounts = filteredAccounts
              .where((a) => q.isEmpty || a.name.toLowerCase().contains(q) || a.code.toLowerCase().contains(q))
              .toList();

          return AlertDialog(
            title: const Text('Filter by Account Groups & Ledgers'),
            content: SizedBox(
              width: 660,
              height: 440,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Filter groups or accounts...',
                      prefixIcon: Icon(Icons.search, size: 18),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setModalState(() => filterSearch = v),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Account Groups (${tempGroups.length} selected)',
                                style: AppTypography.tableHeader,
                              ),
                              Text(
                                'Selecting a parent group includes child accounts.',
                                style: AppTypography.metadata,
                              ),
                              const SizedBox(height: 6),
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    border: Border.all(color: AppColors.border),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: ListView.builder(
                                    itemCount: visGroups.length,
                                    itemBuilder: (_, idx) {
                                      final g = visGroups[idx];
                                      final checked = tempGroups.contains(g.id);
                                      return CheckboxListTile(
                                        dense: true,
                                        value: checked,
                                        title: Text(g.name, style: AppTypography.body),
                                        subtitle: Text(g.rootType, style: AppTypography.metadata),
                                        onChanged: (v) {
                                          setModalState(() {
                                            if (v == true) {
                                              tempGroups.add(g.id);
                                            } else {
                                              tempGroups.remove(g.id);
                                            }
                                          });
                                        },
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Ledger Accounts (${tempAccounts.length} selected)',
                                style: AppTypography.tableHeader,
                              ),
                              Text(
                                'Optionally restrict to specific posting accounts.',
                                style: AppTypography.metadata,
                              ),
                              const SizedBox(height: 6),
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    border: Border.all(color: AppColors.border),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: ListView.builder(
                                    itemCount: visAccounts.length,
                                    itemBuilder: (_, idx) {
                                      final a = visAccounts[idx];
                                      final checked = tempAccounts.contains(a.id);
                                      return CheckboxListTile(
                                        dense: true,
                                        value: checked,
                                        title: Text('${a.code} · ${a.name}', style: AppTypography.body),
                                        subtitle: Text(a.category, style: AppTypography.metadata),
                                        onChanged: (v) {
                                          setModalState(() {
                                            if (v == true) {
                                              tempAccounts.add(a.id);
                                            } else {
                                              tempAccounts.remove(a.id);
                                            }
                                          });
                                        },
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  setModalState(() {
                    tempGroups.clear();
                    tempAccounts.clear();
                  });
                },
                child: const Text('Clear Selection'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onHierarchyFilterChanged(tempGroups, tempAccounts);
                },
                child: const Text('Apply Selection'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalHierarchySelected = selectedGroupIds.length + selectedAccountIds.length;
    final fyShort = '${_months[(fyMonth - 1).clamp(0, 11)].substring(0, 3)} $fyDay';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Header Row
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Back to Reports',
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: AppTypography.sectionHeading, overflow: TextOverflow.ellipsis),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.calendar_today_outlined, size: 13, color: AppColors.secondaryText),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                activeDateLabel,
                                style: AppTypography.metadata,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.event_note_outlined, size: 15),
                    label: Text('FY Starts $fyShort', style: AppTypography.metadata),
                    onPressed: () => _openFiscalYearDialog(context),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Export Report',
                    onSelected: (val) {
                      if (val == 'pdf') onExportPdf();
                      if (val == 'csv') onExportCsv();
                      if (val == 'xlsx') onExportXlsx();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'pdf',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.picture_as_pdf_outlined),
                          title: Text('Export PDF'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'csv',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.table_rows_outlined),
                          title: Text('Export CSV'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'xlsx',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.grid_on_outlined),
                          title: Text('Export Excel (.xlsx)'),
                        ),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(8),
                        color: AppColors.surface,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: const [
                          Icon(Icons.download_outlined, size: 17),
                          SizedBox(width: 6),
                          Text('Export', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                          SizedBox(width: 4),
                          Icon(Icons.arrow_drop_down, size: 18),
                        ],
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onPrint,
                    icon: const Icon(Icons.print_outlined, size: 17),
                    label: const Text('Print'),
                  ),
                ],
              ),
            ],
          ),
          const Divider(height: 22),

          // Filter & Mode Controls Row
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (kind == ReportKind.trialBalance && onTbModeChanged != null)
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'AS_OF', label: Text('As of Date')),
                    ButtonSegment(value: 'RANGE', label: Text('Date Range')),
                  ],
                  selected: {tbMode},
                  onSelectionChanged: (v) => onTbModeChanged!(v.first),
                ),

              if (kind == ReportKind.profitAndLoss && onPlBasisChanged != null)
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ACCRUAL', label: Text('Accrual')),
                    ButtonSegment(value: 'CASH', label: Text('Cash')),
                  ],
                  selected: {plBasis},
                  onSelectionChanged: (v) => onPlBasisChanged!(v.first),
                ),

              // Date Preset Selector
              if (isPeriodMode) ...[
                SizedBox(
                  key: const ValueKey('period_preset_box'),
                  width: 225,
                  child: DropdownButtonFormField<ReportPeriodPreset>(
                    initialValue: periodPreset,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Date Range',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    ),
                    items: ReportPeriodPreset.values
                        .map((p) => DropdownMenuItem(value: p, child: Text(p.label, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) onPeriodPresetChanged(v);
                    },
                  ),
                ),
                if (periodPreset == ReportPeriodPreset.custom) ...[
                  OutlinedButton.icon(
                    onPressed: () => _pickPeriodDate(context, isStart: true, isCompare: false),
                    icon: const Icon(Icons.date_range_outlined, size: 16),
                    label: Text('From: ${ReportDatePresets.formatIso(periodRange.start)}'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _pickPeriodDate(context, isStart: false, isCompare: false),
                    icon: const Icon(Icons.date_range_outlined, size: 16),
                    label: Text('To: ${ReportDatePresets.formatIso(periodRange.end)}'),
                  ),
                ],
              ] else ...[
                SizedBox(
                  key: const ValueKey('asof_preset_box'),
                  width: 215,
                  child: DropdownButtonFormField<ReportAsOfPreset>(
                    initialValue: asOfPreset,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'As of Date',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    ),
                    items: ReportAsOfPreset.values
                        .map((p) => DropdownMenuItem(value: p, child: Text(p.label, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) onAsOfPresetChanged(v);
                    },
                  ),
                ),
                if (asOfPreset == ReportAsOfPreset.custom)
                  OutlinedButton.icon(
                    onPressed: () => _pickSingleDate(context, isCompare: false),
                    icon: const Icon(Icons.calendar_month_outlined, size: 16),
                    label: Text(ReportDatePresets.formatIso(asOfDate)),
                  ),
              ],

              // Comparison Controls
              if (supportsComparison && onComparisonModeChanged != null) ...[
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<ReportComparisonMode>(
                    initialValue: comparisonMode,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Compare With',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    ),
                    items: ReportComparisonMode.values
                        .map((m) => DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) onComparisonModeChanged!(v);
                    },
                  ),
                ),
                if (comparisonMode == ReportComparisonMode.custom && isPeriodMode) ...[
                  OutlinedButton(
                    onPressed: () => _pickPeriodDate(context, isStart: true, isCompare: true),
                    child: Text(
                      'Cmp From: ${ReportDatePresets.formatIso((customCompareRange ?? periodRange).start)}',
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => _pickPeriodDate(context, isStart: false, isCompare: true),
                    child: Text(
                      'Cmp To: ${ReportDatePresets.formatIso((customCompareRange ?? periodRange).end)}',
                    ),
                  ),
                ],
                if (comparisonMode == ReportComparisonMode.custom && !isPeriodMode)
                  OutlinedButton(
                    onPressed: () => _pickSingleDate(context, isCompare: true),
                    child: Text(
                      'Cmp Date: ${ReportDatePresets.formatIso(customCompareAsOf ?? asOfDate)}',
                    ),
                  ),
              ],

              // Account Status Filter
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  initialValue: accountFilter,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Accounts',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Accounts', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'WITH_TRANSACTIONS', child: Text('With Transactions', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'NON_ZERO', child: Text('Non-Zero Balances', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) {
                    if (v != null) onAccountFilterChanged(v);
                  },
                ),
              ),

              // Hierarchical Group & Ledger Picker
              OutlinedButton.icon(
                onPressed: () => _openHierarchyFilterDialog(context),
                icon: const Icon(Icons.account_tree_outlined, size: 16),
                label: Text(
                  totalHierarchySelected == 0
                      ? 'Groups & Ledgers'
                      : 'Groups & Ledgers ($totalHierarchySelected)',
                ),
              ),

              // Inline Account Search
              SizedBox(
                width: 220,
                child: TextField(
                  controller: searchController,
                  onChanged: onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Search account name or code...',
                    prefixIcon: const Icon(Icons.search, size: 17),
                    suffixIcon: searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () {
                              searchController.clear();
                              onSearchChanged('');
                            },
                          )
                        : null,
                    border: const OutlineInputBorder(),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  ),
                ),
              ),

              FilledButton.icon(
                onPressed: isLoading ? null : onApply,
                icon: isLoading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Run Report'),
              ),
              TextButton.icon(
                onPressed: onReset,
                icon: const Icon(Icons.restart_alt_rounded, size: 17),
                label: const Text('Reset'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
