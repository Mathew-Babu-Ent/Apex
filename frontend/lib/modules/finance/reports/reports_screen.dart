import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../core/config/platform_helper.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/report_date_presets.dart';
import '../../../core/utils/report_export_helper.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/status_badge.dart';
import 'account_gl_drilldown_dialog.dart';
import 'report_hierarchy_table.dart';
import 'report_toolbar.dart';

class _ReportCatalogEntry {
  final ReportKind kind;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;

  const _ReportCatalogEntry({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
  });
}

/// Dedicated Financial Reports page inspired by Zoho Books:
/// - Landing view with live search across the 3 core reports (Profit & Loss, Trial Balance, Balance Sheet)
/// - Dedicated interactive report workspace with date presets, comparisons, hierarchy expand/collapse,
///   GL statement drill-downs, and PDF / CSV / XLSX / Print exports.
class ReportsScreen extends StatefulWidget {
  final ReportKind? initialReport;
  final Function(String moduleKey)? onNavigate;

  const ReportsScreen({super.key, this.initialReport, this.onNavigate});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  static const List<_ReportCatalogEntry> _catalog = [
    _ReportCatalogEntry(
      kind: ReportKind.profitAndLoss,
      title: 'Profit & Loss',
      subtitle:
          'Shows the business\'s income, expenses, and resulting profit or loss over a selected period.',
      icon: Icons.trending_up_rounded,
      accent: Color(0xFF0F766E),
    ),
    _ReportCatalogEntry(
      kind: ReportKind.trialBalance,
      title: 'Trial Balance',
      subtitle:
          'Shows debit and credit balances of General Ledger accounts to verify the books are balanced.',
      icon: Icons.balance_rounded,
      accent: Color(0xFF1D4ED8),
    ),
    _ReportCatalogEntry(
      kind: ReportKind.balanceSheet,
      title: 'Balance Sheet',
      subtitle:
          'Shows the financial position of the business through Assets, Liabilities, and Equity.',
      icon: Icons.account_balance_rounded,
      accent: Color(0xFF6D28D9),
    ),
  ];

  // Landing search
  final TextEditingController _landingSearchCtrl = TextEditingController();
  String _landingSearch = '';

  // Active report state
  ReportKind? _activeKind;
  bool _loading = false;
  int _requestSeq = 0;
  bool _hierarchyRequested = false;
  String? _error;
  Map<String, dynamic>? _reportData;

  // Shared filter state
  ReportPeriodPreset _periodPreset = ReportPeriodPreset.thisMonth;
  late DateTimeRange _periodRange;
  ReportAsOfPreset _asOfPreset = ReportAsOfPreset.today;
  late DateTime _asOfDate;

  String _tbMode = 'AS_OF'; // AS_OF | RANGE
  String _plBasis = 'ACCRUAL'; // ACCRUAL | CASH

  ReportComparisonMode _comparisonMode = ReportComparisonMode.none;
  DateTimeRange? _customCompareRange;
  DateTime? _customCompareAsOf;

  String _accountFilter = 'ALL'; // ALL | WITH_TRANSACTIONS | NON_ZERO
  Set<String> _selectedGroupIds = {};
  Set<String> _selectedAccountIds = {};

  final TextEditingController _tableSearchCtrl = TextEditingController();
  String _tableSearch = '';

  @override
  void initState() {
    super.initState();
    _periodRange = ReportDatePresets.resolvePeriod(_periodPreset);
    _asOfDate = ReportDatePresets.resolveAsOf(_asOfPreset);
    if (widget.initialReport != null) {
      _activeKind = widget.initialReport;
      WidgetsBinding.instance.addPostFrameCallback((_) => _runReport());
    }
  }

  @override
  void dispose() {
    _landingSearchCtrl.dispose();
    _tableSearchCtrl.dispose();
    super.dispose();
  }

  (int, int) _fiscalStart() {
    final comp = ApexScope.of(context).authService.currentCompany;
    return (comp?.fiscalYearStartMonth ?? 1, comp?.fiscalYearStartDay ?? 1);
  }

  bool get _isPeriodMode =>
      _activeKind == ReportKind.profitAndLoss ||
      (_activeKind == ReportKind.trialBalance && _tbMode == 'RANGE');

  void _openReport(ReportKind kind) {
    final (fyM, fyD) = _fiscalStart();
    setState(() {
      _activeKind = kind;
      _error = null;
      _reportData = null;
      _comparisonMode = ReportComparisonMode.none;
      _customCompareRange = null;
      _customCompareAsOf = null;
      _accountFilter = 'ALL';
      _selectedGroupIds = {};
      _selectedAccountIds = {};
      _tableSearchCtrl.clear();
      _tableSearch = '';
      _periodPreset = ReportPeriodPreset.thisMonth;
      _periodRange = ReportDatePresets.resolvePeriod(_periodPreset, fyMonth: fyM, fyDay: fyD);
      _asOfPreset = ReportAsOfPreset.today;
      _asOfDate = ReportDatePresets.resolveAsOf(_asOfPreset, fyMonth: fyM, fyDay: fyD);
      _tbMode = 'AS_OF';
      _plBasis = 'ACCRUAL';
    });
    _runReport();
  }

  void _resetFilters() {
    if (_activeKind == null) return;
    _openReport(_activeKind!);
  }

  Future<void> _runReport() async {
    final kind = _activeKind;
    if (kind == null) return;
    final store = ApexScope.of(context).apexStore;
    final seq = ++_requestSeq;

    // Ensure AccountGroups + Chart of Accounts are loaded once for hierarchy filter modal
    if (!_hierarchyRequested && (store.accountHierarchy == null || store.chartOfAccounts.isEmpty)) {
      _hierarchyRequested = true;
      store.loadAccounting();
      store.loadAccountHierarchy();
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    Map<String, dynamic>? result;
    if (kind == ReportKind.profitAndLoss) {
      final cmp = ReportDatePresets.resolveComparisonRange(
        _comparisonMode,
        _periodRange,
        customComparison: _customCompareRange,
      );
      result = await store.fetchProfitAndLossReport(
        startDate: ReportDatePresets.formatIso(_periodRange.start),
        endDate: ReportDatePresets.formatIso(_periodRange.end),
        basis: _plBasis,
        compareStartDate: cmp != null ? ReportDatePresets.formatIso(cmp.start) : null,
        compareEndDate: cmp != null ? ReportDatePresets.formatIso(cmp.end) : null,
        accountFilter: _accountFilter,
        groupIds: _selectedGroupIds.toList(),
        accountIds: _selectedAccountIds.toList(),
      );
    } else if (kind == ReportKind.trialBalance) {
      final cmpAsOf = _tbMode == 'AS_OF'
          ? ReportDatePresets.resolveComparisonAsOf(
              _comparisonMode,
              _asOfDate,
              customComparison: _customCompareAsOf,
            )
          : null;
      result = await store.fetchTrialBalanceReport(
        mode: _tbMode,
        asOfDate: _tbMode == 'AS_OF' ? ReportDatePresets.formatIso(_asOfDate) : null,
        startDate: _tbMode == 'RANGE' ? ReportDatePresets.formatIso(_periodRange.start) : null,
        endDate: _tbMode == 'RANGE' ? ReportDatePresets.formatIso(_periodRange.end) : null,
        compareAsOfDate: cmpAsOf != null ? ReportDatePresets.formatIso(cmpAsOf) : null,
        accountFilter: _accountFilter,
        groupIds: _selectedGroupIds.toList(),
        accountIds: _selectedAccountIds.toList(),
      );
    } else {
      final cmpAsOf = ReportDatePresets.resolveComparisonAsOf(
        _comparisonMode,
        _asOfDate,
        customComparison: _customCompareAsOf,
      );
      result = await store.fetchBalanceSheetReport(
        asOfDate: ReportDatePresets.formatIso(_asOfDate),
        compareAsOfDate: cmpAsOf != null ? ReportDatePresets.formatIso(cmpAsOf) : null,
        accountFilter: _accountFilter,
        groupIds: _selectedGroupIds.toList(),
        accountIds: _selectedAccountIds.toList(),
      );
    }

    if (!mounted || seq != _requestSeq) return;
    setState(() {
      _loading = false;
      _reportData = result;
      if (result == null) {
        _error = 'Unable to load report data. Verify your network connection and try again.';
      }
    });
  }

  double _num(dynamic v) => (v is num) ? v.toDouble() : (double.tryParse(v?.toString() ?? '') ?? 0.0);

  String _fmtAmt(dynamic v, {bool dashZero = false}) {
    final val = _num(v);
    if (dashZero && val.abs() < 0.0005) return '-';
    return CurrencyFormatter.formatBHD(val, includeSymbol: false);
  }

  String _activeDateLabel() {
    if (_isPeriodMode) {
      return ReportDatePresets.formatRangeLabel(_periodRange);
    }
    return 'As of ${ReportDatePresets.formatHuman(_asOfDate)}';
  }

  String _reportTitle() {
    switch (_activeKind!) {
      case ReportKind.profitAndLoss:
        return 'Profit & Loss';
      case ReportKind.trialBalance:
        return 'Trial Balance';
      case ReportKind.balanceSheet:
        return 'Balance Sheet';
    }
  }

  ReportExportDocument? _buildExportDocument() {
    final data = _reportData;
    if (data == null || _activeKind == null) return null;
    final comp = ApexScope.of(context).authService.currentCompany;
    final companyName = comp?.name ?? 'Apex Business';
    final rows = <ReportExportRow>[];

    void flattenTree(List<Map<String, dynamic>> nodes, int depth, List<String> Function(Map<String, dynamic>, bool) cells, List<double?> Function(Map<String, dynamic>, bool) nums) {
      for (final g in nodes) {
        rows.add(ReportExportRow(
          labelAndValues: [g['name']?.toString() ?? '', ...cells(g, true)],
          numericValues: nums(g, true),
          indentLevel: depth,
          isGroup: true,
        ));
        final children = (g['children'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
        flattenTree(children, depth + 1, cells, nums);
        final accounts = (g['accounts'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
        for (final a in accounts) {
          rows.add(ReportExportRow(
            labelAndValues: ['${a['code']} - ${a['name']}', ...cells(a, false)],
            numericValues: nums(a, false),
            indentLevel: depth + 1,
          ));
        }
      }
    }

    if (_activeKind == ReportKind.profitAndLoss) {
      final hasCmp = data['comparisonPeriod'] != null;
      final cols = [
        const ReportExportColumn('Account'),
        ReportExportColumn(hasCmp ? 'Current Period' : 'Amount', isNumeric: true),
        if (hasCmp) ...[
          const ReportExportColumn('Previous Period', isNumeric: true),
          const ReportExportColumn('Difference', isNumeric: true),
          const ReportExportColumn('Change %', isNumeric: true),
        ],
      ];

      List<String> cellVals(Map<String, dynamic> n, bool _) {
        final pct = n['changePct'];
        return [
          _fmtAmt(n['amount']),
          if (hasCmp) ...[
            _fmtAmt(n['compareAmount']),
            _fmtAmt(n['difference']),
            pct == null ? '—' : '${_num(pct).toStringAsFixed(1)}%',
          ],
        ];
      }

      List<double?> numVals(Map<String, dynamic> n, bool _) => [
            _num(n['amount']),
            if (hasCmp) ...[
              _num(n['compareAmount']),
              _num(n['difference']),
              n['changePct'] == null ? null : _num(n['changePct']),
            ],
          ];

      final hierarchy = (data['hierarchy'] as Map?) ?? {};
      final income = (hierarchy['income'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      final expenses = (hierarchy['expenses'] as List?)?.cast<Map<String, dynamic>>() ?? [];

      flattenTree(income, 0, cellVals, numVals);
      final revMap = (data['revenue'] as Map?) ?? {};
      rows.add(ReportExportRow(
        labelAndValues: [
          'Total Income',
          _fmtAmt(revMap['total']),
          if (hasCmp) ...[
            _fmtAmt(revMap['compareTotal']),
            _fmtAmt(revMap['difference']),
            revMap['changePct'] == null ? '—' : '${_num(revMap['changePct']).toStringAsFixed(1)}%',
          ],
        ],
        numericValues: [
          _num(revMap['total']),
          if (hasCmp) ...[
            _num(revMap['compareTotal']),
            _num(revMap['difference']),
            revMap['changePct'] == null ? null : _num(revMap['changePct']),
          ],
        ],
        isTotal: true,
      ));

      flattenTree(expenses, 0, cellVals, numVals);
      rows.add(ReportExportRow(
        labelAndValues: [
          'Total Expenses',
          _fmtAmt(data['totalExpenses']),
          if (hasCmp) ...[
            _fmtAmt(data['compareTotalExpenses']),
            _fmtAmt(data['expensesDifference']),
            data['expensesChangePct'] == null ? '—' : '${_num(data['expensesChangePct']).toStringAsFixed(1)}%',
          ],
        ],
        numericValues: [
          _num(data['totalExpenses']),
          if (hasCmp) ...[
            _num(data['compareTotalExpenses']),
            _num(data['expensesDifference']),
            data['expensesChangePct'] == null ? null : _num(data['expensesChangePct']),
          ],
        ],
        isTotal: true,
      ));

      rows.add(ReportExportRow(
        labelAndValues: [
          'Net Profit / Loss',
          _fmtAmt(data['netProfit']),
          if (hasCmp) ...[
            _fmtAmt(data['compareNetProfit']),
            _fmtAmt(data['netProfitDifference']),
            data['netProfitChangePct'] == null ? '—' : '${_num(data['netProfitChangePct']).toStringAsFixed(1)}%',
          ],
        ],
        numericValues: [
          _num(data['netProfit']),
          if (hasCmp) ...[
            _num(data['compareNetProfit']),
            _num(data['netProfitDifference']),
            data['netProfitChangePct'] == null ? null : _num(data['netProfitChangePct']),
          ],
        ],
        isGrandTotal: true,
      ));

      return ReportExportDocument(
        companyName: companyName,
        crNumber: comp?.crNumber,
        vatNumber: comp?.vatNumber,
        reportTitle: 'Profit & Loss',
        periodLabel: _activeDateLabel(),
        subtitle: 'Accounting Basis: ${data['basis'] ?? 'ACCRUAL'}',
        columns: cols,
        rows: rows,
      );
    }

    if (_activeKind == ReportKind.trialBalance) {
      final isRange = data['mode'] == 'RANGE';
      final hasCmp = !isRange && data['compareAsOfDate'] != null;
      final cols = [
        const ReportExportColumn('Account'),
        if (isRange) ...[
          const ReportExportColumn('Opening Debit', isNumeric: true),
          const ReportExportColumn('Opening Credit', isNumeric: true),
          const ReportExportColumn('Period Debit', isNumeric: true),
          const ReportExportColumn('Period Credit', isNumeric: true),
          const ReportExportColumn('Closing Debit', isNumeric: true),
          const ReportExportColumn('Closing Credit', isNumeric: true),
        ] else ...[
          const ReportExportColumn('Debit', isNumeric: true),
          const ReportExportColumn('Credit', isNumeric: true),
          if (hasCmp) ...[
            const ReportExportColumn('Cmp Debit', isNumeric: true),
            const ReportExportColumn('Cmp Credit', isNumeric: true),
          ],
        ],
      ];

      List<String> cellVals(Map<String, dynamic> n, bool _) => isRange
          ? [
              _fmtAmt(n['openingDebit'], dashZero: true),
              _fmtAmt(n['openingCredit'], dashZero: true),
              _fmtAmt(n['periodDebit'], dashZero: true),
              _fmtAmt(n['periodCredit'], dashZero: true),
              _fmtAmt(n['closingDebit'], dashZero: true),
              _fmtAmt(n['closingCredit'], dashZero: true),
            ]
          : [
              _fmtAmt(n['debitBalance'], dashZero: true),
              _fmtAmt(n['creditBalance'], dashZero: true),
              if (hasCmp) ...[
                _fmtAmt(n['compareDebitBalance'], dashZero: true),
                _fmtAmt(n['compareCreditBalance'], dashZero: true),
              ],
            ];

      List<double?> numVals(Map<String, dynamic> n, bool _) => isRange
          ? [
              _num(n['openingDebit']),
              _num(n['openingCredit']),
              _num(n['periodDebit']),
              _num(n['periodCredit']),
              _num(n['closingDebit']),
              _num(n['closingCredit']),
            ]
          : [
              _num(n['debitBalance']),
              _num(n['creditBalance']),
              if (hasCmp) ...[
                _num(n['compareDebitBalance']),
                _num(n['compareCreditBalance']),
              ],
            ];

      final hierarchy = (data['hierarchy'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      flattenTree(hierarchy, 0, cellVals, numVals);

      rows.add(ReportExportRow(
        labelAndValues: isRange
            ? [
                'Total',
                _fmtAmt(data['openingTotalDebits']),
                _fmtAmt(data['openingTotalCredits']),
                _fmtAmt(data['periodTotalDebits']),
                _fmtAmt(data['periodTotalCredits']),
                _fmtAmt(data['totalDebits']),
                _fmtAmt(data['totalCredits']),
              ]
            : [
                'Total',
                _fmtAmt(data['totalDebits']),
                _fmtAmt(data['totalCredits']),
                if (hasCmp) ...['', ''],
              ],
        numericValues: isRange
            ? [
                _num(data['openingTotalDebits']),
                _num(data['openingTotalCredits']),
                _num(data['periodTotalDebits']),
                _num(data['periodTotalCredits']),
                _num(data['totalDebits']),
                _num(data['totalCredits']),
              ]
            : [
                _num(data['totalDebits']),
                _num(data['totalCredits']),
                if (hasCmp) ...[null, null],
              ],
        isGrandTotal: true,
      ));

      final balanced = data['isBalanced'] == true;
      return ReportExportDocument(
        companyName: companyName,
        crNumber: comp?.crNumber,
        vatNumber: comp?.vatNumber,
        reportTitle: 'Trial Balance',
        periodLabel: _activeDateLabel(),
        verificationBanner: balanced
            ? 'Books Balanced (Total Debits = Total Credits)'
            : 'Out of Balance — Difference: ${_fmtAmt(data['difference'])} BHD',
        columns: cols,
        rows: rows,
      );
    }

    // Balance Sheet
    final hasCmp = data['compareAsOfDate'] != null;
    final cols = [
      const ReportExportColumn('Account'),
      ReportExportColumn(hasCmp ? 'Current Date' : 'Balance', isNumeric: true),
      if (hasCmp) ...[
        const ReportExportColumn('Comparison Date', isNumeric: true),
        const ReportExportColumn('Difference', isNumeric: true),
      ],
    ];

    List<String> cellVals(Map<String, dynamic> n, bool _) => [
          _fmtAmt(n['amount']),
          if (hasCmp) ...[
            _fmtAmt(n['compareAmount']),
            _fmtAmt(n['difference']),
          ],
        ];

    List<double?> numVals(Map<String, dynamic> n, bool _) => [
          _num(n['amount']),
          if (hasCmp) ...[
            _num(n['compareAmount']),
            _num(n['difference']),
          ],
        ];

    final hierarchy = (data['hierarchy'] as Map?) ?? {};
    flattenTree((hierarchy['assets'] as List?)?.cast<Map<String, dynamic>>() ?? [], 0, cellVals, numVals);
    final assetsMap = (data['assets'] as Map?) ?? {};
    rows.add(ReportExportRow(
      labelAndValues: [
        'Total Assets',
        _fmtAmt(assetsMap['total']),
        if (hasCmp) ...[_fmtAmt(assetsMap['compareTotal']), _fmtAmt(assetsMap['difference'])],
      ],
      numericValues: [
        _num(assetsMap['total']),
        if (hasCmp) ...[_num(assetsMap['compareTotal']), _num(assetsMap['difference'])],
      ],
      isTotal: true,
    ));

    flattenTree((hierarchy['liabilities'] as List?)?.cast<Map<String, dynamic>>() ?? [], 0, cellVals, numVals);
    final liabMap = (data['liabilities'] as Map?) ?? {};
    rows.add(ReportExportRow(
      labelAndValues: [
        'Total Liabilities',
        _fmtAmt(liabMap['total']),
        if (hasCmp) ...[_fmtAmt(liabMap['compareTotal']), _fmtAmt(liabMap['difference'])],
      ],
      numericValues: [
        _num(liabMap['total']),
        if (hasCmp) ...[_num(liabMap['compareTotal']), _num(liabMap['difference'])],
      ],
      isTotal: true,
    ));

    flattenTree((hierarchy['equity'] as List?)?.cast<Map<String, dynamic>>() ?? [], 0, cellVals, numVals);
    final eqMap = (data['equity'] as Map?) ?? {};
    rows.add(ReportExportRow(
      labelAndValues: [
        'Total Equity',
        _fmtAmt(eqMap['total']),
        if (hasCmp) ...[_fmtAmt(eqMap['compareTotal']), _fmtAmt(eqMap['difference'])],
      ],
      numericValues: [
        _num(eqMap['total']),
        if (hasCmp) ...[_num(eqMap['compareTotal']), _num(eqMap['difference'])],
      ],
      isTotal: true,
    ));

    rows.add(ReportExportRow(
      labelAndValues: [
        'Total Liabilities + Equity',
        _fmtAmt(data['totalLiabilitiesAndEquity']),
        if (hasCmp) ...[
          _fmtAmt(data['compareTotalLiabilitiesAndEquity']),
          _fmtAmt(data['liabilitiesAndEquityDifference']),
        ],
      ],
      numericValues: [
        _num(data['totalLiabilitiesAndEquity']),
        if (hasCmp) ...[
          _num(data['compareTotalLiabilitiesAndEquity']),
          _num(data['liabilitiesAndEquityDifference']),
        ],
      ],
      isGrandTotal: true,
    ));

    final balanced = data['isBalanced'] == true;
    return ReportExportDocument(
      companyName: companyName,
      crNumber: comp?.crNumber,
      vatNumber: comp?.vatNumber,
      reportTitle: 'Balance Sheet',
      periodLabel: _activeDateLabel(),
      verificationBanner: balanced
          ? 'Accounting Equation Balanced (Assets = Liabilities + Equity)'
          : 'Discrepancy: ${_fmtAmt(data['discrepancy'])} BHD',
      columns: cols,
      rows: rows,
    );
  }

  Future<void> _exportFile(String ext) async {
    final doc = _buildExportDocument();
    if (doc == null) return;
    final slug = _reportTitle().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final stamp = ReportDatePresets.formatIso(DateTime.now());
    final fileName = 'apex_${slug}_$stamp.$ext';

    final Uint8List bytes;
    if (ext == 'csv') {
      bytes = Uint8List.fromList(utf8.encode(ReportExportHelper.buildCsv(doc)));
    } else if (ext == 'xlsx') {
      bytes = ReportExportHelper.buildXlsx(doc);
    } else {
      bytes = ReportExportHelper.buildPdf(doc);
    }

    final folder = await PlatformHelper.pickDirectory();
    if (folder != null) {
      final path = await PlatformHelper.saveFileToDirectory(folder, fileName, bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported $fileName to $path')),
      );
    } else {
      await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes);
    }
  }

  Future<void> _printReport() async {
    final doc = _buildExportDocument();
    if (doc == null) return;
    final slug = _reportTitle().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final bytes = ReportExportHelper.buildPdf(doc);
    await PlatformHelper.writeTempAttachmentAndOpen('print_$slug.pdf', bytes);
  }

  @override
  Widget build(BuildContext context) {
    if (_activeKind == null) {
      return _buildLandingPage();
    }
    return _buildActiveReportPage();
  }

  Widget _buildLandingPage() {
    final q = _landingSearch.trim().toLowerCase();
    final matches = _catalog.where((r) {
      if (q.isEmpty) return true;
      return r.title.toLowerCase().contains(q) || r.subtitle.toLowerCase().contains(q);
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Financial Reports', style: AppTypography.pageHeading),
          const SizedBox(height: 6),
          Text(
            'Generate live Profit & Loss, Trial Balance, and Balance Sheet statements directly from posted General Ledger entries.',
            style: AppTypography.body.copyWith(color: AppColors.secondaryText),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: 420,
            child: TextField(
              controller: _landingSearchCtrl,
              onChanged: (v) => setState(() => _landingSearch = v),
              decoration: InputDecoration(
                hintText: 'Search reports...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _landingSearch.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _landingSearchCtrl.clear();
                          setState(() => _landingSearch = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          const SizedBox(height: 24),
          if (matches.isEmpty)
            AppCard(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.search_off_rounded, size: 42, color: AppColors.secondaryText),
                      const SizedBox(height: 12),
                      Text(
                        'No reports match "$_landingSearch"',
                        style: AppTypography.cardHeading,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Try searching for Profit & Loss, Trial Balance, or Balance Sheet.',
                        style: AppTypography.metadata,
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 980
                    ? 3
                    : constraints.maxWidth >= 620
                        ? 2
                        : 1;
                const spacing = 16.0;
                final cardWidth = (constraints.maxWidth - (cols - 1) * spacing) / cols;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: matches.map((entry) {
                    return SizedBox(
                      width: cardWidth,
                      child: AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: entry.accent.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(entry.icon, color: entry.accent, size: 24),
                            ),
                            const SizedBox(height: 14),
                            Text(entry.title, style: AppTypography.cardHeading),
                            const SizedBox(height: 8),
                            Text(
                              entry.subtitle,
                              style: AppTypography.body.copyWith(
                                color: AppColors.secondaryText,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: FilledButton.icon(
                                onPressed: () => _openReport(entry.kind),
                                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                label: const Text('Open Report'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildActiveReportPage() {
    final (fyM, fyD) = _fiscalStart();
    final kind = _activeKind!;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReportToolbar(
            kind: kind,
            title: _reportTitle(),
            activeDateLabel: _activeDateLabel(),
            fyMonth: fyM,
            fyDay: fyD,
            isPeriodMode: _isPeriodMode,
            periodPreset: _periodPreset,
            periodRange: _periodRange,
            onPeriodPresetChanged: (preset) {
              setState(() {
                _periodPreset = preset;
                if (preset != ReportPeriodPreset.custom) {
                  _periodRange = ReportDatePresets.resolvePeriod(preset, fyMonth: fyM, fyDay: fyD);
                }
              });
              if (preset != ReportPeriodPreset.custom) _runReport();
            },
            onCustomPeriodChanged: (range) {
              setState(() => _periodRange = range);
            },
            asOfPreset: _asOfPreset,
            asOfDate: _asOfDate,
            onAsOfPresetChanged: (preset) {
              setState(() {
                _asOfPreset = preset;
                if (preset != ReportAsOfPreset.custom) {
                  _asOfDate = ReportDatePresets.resolveAsOf(preset, fyMonth: fyM, fyDay: fyD);
                }
              });
              if (preset != ReportAsOfPreset.custom) _runReport();
            },
            onCustomAsOfChanged: (date) => setState(() => _asOfDate = date),
            tbMode: _tbMode,
            onTbModeChanged: (mode) {
              setState(() {
                _tbMode = mode;
                if (mode == 'RANGE') _comparisonMode = ReportComparisonMode.none;
              });
              _runReport();
            },
            plBasis: _plBasis,
            onPlBasisChanged: (basis) {
              setState(() => _plBasis = basis);
              _runReport();
            },
            supportsComparison: kind == ReportKind.profitAndLoss ||
                kind == ReportKind.balanceSheet ||
                (kind == ReportKind.trialBalance && _tbMode == 'AS_OF'),
            comparisonMode: _comparisonMode,
            customCompareRange: _customCompareRange,
            customCompareAsOf: _customCompareAsOf,
            onComparisonModeChanged: (mode) {
              setState(() => _comparisonMode = mode);
              if (mode != ReportComparisonMode.custom) _runReport();
            },
            onCustomCompareRangeChanged: (r) => setState(() => _customCompareRange = r),
            onCustomCompareAsOfChanged: (d) => setState(() => _customCompareAsOf = d),
            accountFilter: _accountFilter,
            onAccountFilterChanged: (val) {
              setState(() => _accountFilter = val);
              _runReport();
            },
            selectedGroupIds: _selectedGroupIds,
            selectedAccountIds: _selectedAccountIds,
            onHierarchyFilterChanged: (groups, accounts) {
              setState(() {
                _selectedGroupIds = groups;
                _selectedAccountIds = accounts;
              });
              _runReport();
            },
            searchController: _tableSearchCtrl,
            onSearchChanged: (v) => setState(() => _tableSearch = v),
            isLoading: _loading,
            onBack: () => setState(() => _activeKind = null),
            onApply: _runReport,
            onReset: _resetFilters,
            onExportPdf: () => _exportFile('pdf'),
            onExportCsv: () => _exportFile('csv'),
            onExportXlsx: () => _exportFile('xlsx'),
            onPrint: _printReport,
            onFiscalYearUpdated: () {
              final (newM, newD) = _fiscalStart();
              setState(() {
                if (_isPeriodMode && _periodPreset != ReportPeriodPreset.custom) {
                  _periodRange = ReportDatePresets.resolvePeriod(_periodPreset, fyMonth: newM, fyDay: newD);
                } else if (!_isPeriodMode && _asOfPreset != ReportAsOfPreset.custom) {
                  _asOfDate = ReportDatePresets.resolveAsOf(_asOfPreset, fyMonth: newM, fyDay: newD);
                }
              });
              _runReport();
            },
          ),
          const SizedBox(height: 16),
          if (_loading && _reportData == null)
            const AppCard(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 64),
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          else if (_error != null)
            AppCard(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, color: AppColors.danger, size: 38),
                      const SizedBox(height: 10),
                      Text(_error!, style: AppTypography.body.copyWith(color: AppColors.danger)),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: _runReport, child: const Text('Retry')),
                    ],
                  ),
                ),
              ),
            )
          else if (_reportData != null)
            _buildReportBody(),
        ],
      ),
    );
  }

  void _openGlDrilldown(Map<String, dynamic> acc, {Map<String, dynamic>? subledger}) {
    AccountGlDrilldownDialog.show(
      context,
      accountId: acc['id']?.toString() ?? '',
      accountCode: acc['code']?.toString() ?? '',
      accountName: acc['name']?.toString() ?? '',
      startDate: _isPeriodMode ? ReportDatePresets.formatIso(_periodRange.start) : null,
      endDate: _isPeriodMode
          ? ReportDatePresets.formatIso(_periodRange.end)
          : ReportDatePresets.formatIso(_asOfDate),
      subledgerSummary: subledger,
    );
  }

  Widget _buildReportBody() {
    final data = _reportData!;
    switch (_activeKind!) {
      case ReportKind.profitAndLoss:
        return _buildProfitAndLossBody(data);
      case ReportKind.trialBalance:
        return _buildTrialBalanceBody(data);
      case ReportKind.balanceSheet:
        return _buildBalanceSheetBody(data);
    }
  }

  Widget _buildProfitAndLossBody(Map<String, dynamic> data) {
    final hasCmp = data['comparisonPeriod'] != null;
    final cols = [
      ReportTableColumnDef(label: hasCmp ? 'Current Period' : 'Amount (BHD)', width: 145),
      if (hasCmp) ...const [
        ReportTableColumnDef(label: 'Previous Period', width: 145),
        ReportTableColumnDef(label: 'Difference', width: 130),
        ReportTableColumnDef(label: 'Change %', width: 100),
      ],
    ];

    List<String> cellBuilder(Map<String, dynamic> n, bool _) {
      final pct = n['changePct'];
      return [
        _fmtAmt(n['amount']),
        if (hasCmp) ...[
          _fmtAmt(n['compareAmount']),
          _fmtAmt(n['difference']),
          pct == null ? '—' : '${_num(pct).toStringAsFixed(1)}%',
        ],
      ];
    }

    final hierarchy = (data['hierarchy'] as Map?) ?? {};
    final incomeNodes = (hierarchy['income'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final expenseNodes = (hierarchy['expenses'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final rev = (data['revenue'] as Map?) ?? {};
    final netProfit = _num(data['netProfit']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Income', style: AppTypography.cardHeading),
                  StatusBadge(
                    label: '${data['basis'] ?? 'ACCRUAL'} BASIS',
                    variant: BadgeVariant.information,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ReportHierarchyTable(
                rootNodes: incomeNodes,
                numericColumns: cols,
                cellBuilder: cellBuilder,
                searchQuery: _tableSearch,
                onAccountTap: _openGlDrilldown,
                summaryLines: [
                  ReportSummaryLine(
                    label: 'Total Income',
                    values: [
                      _fmtAmt(rev['total']),
                      if (hasCmp) ...[
                        _fmtAmt(rev['compareTotal']),
                        _fmtAmt(rev['difference']),
                        rev['changePct'] == null ? '—' : '${_num(rev['changePct']).toStringAsFixed(1)}%',
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text('Expenses', style: AppTypography.cardHeading),
              const SizedBox(height: 12),
              ReportHierarchyTable(
                rootNodes: expenseNodes,
                numericColumns: cols,
                cellBuilder: cellBuilder,
                searchQuery: _tableSearch,
                onAccountTap: _openGlDrilldown,
                summaryLines: [
                  ReportSummaryLine(
                    label: 'Total Expenses',
                    values: [
                      _fmtAmt(data['totalExpenses']),
                      if (hasCmp) ...[
                        _fmtAmt(data['compareTotalExpenses']),
                        _fmtAmt(data['expensesDifference']),
                        data['expensesChangePct'] == null
                            ? '—'
                            : '${_num(data['expensesChangePct']).toStringAsFixed(1)}%',
                      ],
                    ],
                  ),
                  ReportSummaryLine(
                    label: netProfit >= 0 ? 'Net Profit' : 'Net Loss',
                    isGrandTotal: true,
                    highlightColor: netProfit >= 0 ? AppColors.success : AppColors.danger,
                    values: [
                      _fmtAmt(netProfit),
                      if (hasCmp) ...[
                        _fmtAmt(data['compareNetProfit']),
                        _fmtAmt(data['netProfitDifference']),
                        data['netProfitChangePct'] == null
                            ? '—'
                            : '${_num(data['netProfitChangePct']).toStringAsFixed(1)}%',
                      ],
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTrialBalanceBody(Map<String, dynamic> data) {
    final isRange = data['mode'] == 'RANGE';
    final hasCmp = !isRange && data['compareAsOfDate'] != null;
    final balanced = data['isBalanced'] == true;
    final diff = _num(data['difference']);
    final subledger = (data['subledgerReconciliation'] as Map?) ?? {};
    final arSub = subledger['accountsReceivable'] as Map<String, dynamic>?;
    final apSub = subledger['accountsPayable'] as Map<String, dynamic>?;

    final cols = isRange
        ? const [
            ReportTableColumnDef(label: 'Opening Dr', width: 112),
            ReportTableColumnDef(label: 'Opening Cr', width: 112),
            ReportTableColumnDef(label: 'Period Dr', width: 112),
            ReportTableColumnDef(label: 'Period Cr', width: 112),
            ReportTableColumnDef(label: 'Closing Dr', width: 112),
            ReportTableColumnDef(label: 'Closing Cr', width: 112),
          ]
        : [
            const ReportTableColumnDef(label: 'Debit (BHD)', width: 140),
            const ReportTableColumnDef(label: 'Credit (BHD)', width: 140),
            if (hasCmp) ...const [
              ReportTableColumnDef(label: 'Cmp Debit', width: 130),
              ReportTableColumnDef(label: 'Cmp Credit', width: 130),
            ],
          ];

    List<String> cellBuilder(Map<String, dynamic> n, bool _) => isRange
        ? [
            _fmtAmt(n['openingDebit'], dashZero: true),
            _fmtAmt(n['openingCredit'], dashZero: true),
            _fmtAmt(n['periodDebit'], dashZero: true),
            _fmtAmt(n['periodCredit'], dashZero: true),
            _fmtAmt(n['closingDebit'], dashZero: true),
            _fmtAmt(n['closingCredit'], dashZero: true),
          ]
        : [
            _fmtAmt(n['debitBalance'], dashZero: true),
            _fmtAmt(n['creditBalance'], dashZero: true),
            if (hasCmp) ...[
              _fmtAmt(n['compareDebitBalance'], dashZero: true),
              _fmtAmt(n['compareCreditBalance'], dashZero: true),
            ],
          ];

    final hierarchy = (data['hierarchy'] as List?)?.cast<Map<String, dynamic>>() ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Verification & Subledger Reconciliation Banner
        Container(
          padding: const EdgeInsets.all(14),
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: (balanced ? AppColors.success : AppColors.danger).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: (balanced ? AppColors.success : AppColors.danger).withValues(alpha: 0.4),
            ),
          ),
          child: Wrap(
            spacing: 20,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    balanced ? Icons.verified_rounded : Icons.warning_amber_rounded,
                    color: balanced ? AppColors.success : AppColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      balanced
                          ? 'Trial Balance Verified — Total Debits equal Total Credits (${CurrencyFormatter.formatBHD(_num(data['totalDebits']))})'
                          : 'Out of Balance — Discrepancy of ${CurrencyFormatter.formatBHD(diff)} between Debits and Credits',
                      style: AppTypography.tableHeader.copyWith(
                        color: balanced ? AppColors.success : AppColors.danger,
                      ),
                    ),
                  ),
                ],
              ),
              if (arSub != null && apSub != null)
                Wrap(
                  spacing: 10,
                  children: [
                    StatusBadge(
                      label: arSub['isReconciled'] == true
                          ? 'AR (1200) Subledger Reconciled'
                          : 'AR (1200) Diff: ${_fmtAmt(arSub['difference'])}',
                      variant: arSub['isReconciled'] == true
                          ? BadgeVariant.success
                          : BadgeVariant.warning,
                    ),
                    StatusBadge(
                      label: apSub['isReconciled'] == true
                          ? 'AP (2010) Subledger Reconciled'
                          : 'AP (2010) Diff: ${_fmtAmt(apSub['difference'])}',
                      variant: apSub['isReconciled'] == true
                          ? BadgeVariant.success
                          : BadgeVariant.warning,
                    ),
                  ],
                ),
            ],
          ),
        ),
        AppCard(
          child: ReportHierarchyTable(
            rootNodes: hierarchy,
            numericColumns: cols,
            cellBuilder: cellBuilder,
            searchQuery: _tableSearch,
            onAccountTap: (acc) {
              final code = acc['code']?.toString() ?? '';
              _openGlDrilldown(
                acc,
                subledger: code == '1200'
                    ? arSub
                    : code == '2010'
                        ? apSub
                        : null,
              );
            },
            summaryLines: [
              ReportSummaryLine(
                label: 'Grand Total',
                isGrandTotal: true,
                highlightColor: balanced ? AppColors.primaryAccent : AppColors.danger,
                values: isRange
                    ? [
                        _fmtAmt(data['openingTotalDebits']),
                        _fmtAmt(data['openingTotalCredits']),
                        _fmtAmt(data['periodTotalDebits']),
                        _fmtAmt(data['periodTotalCredits']),
                        _fmtAmt(data['totalDebits']),
                        _fmtAmt(data['totalCredits']),
                      ]
                    : [
                        _fmtAmt(data['totalDebits']),
                        _fmtAmt(data['totalCredits']),
                        if (hasCmp) ...['', ''],
                      ],
              ),
              if (!balanced)
                ReportSummaryLine(
                  label: 'Discrepancy (Debits - Credits)',
                  highlightColor: AppColors.danger,
                  values: [
                    _fmtAmt(diff),
                    ...List.filled(cols.length - 1, ''),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBalanceSheetBody(Map<String, dynamic> data) {
    final hasCmp = data['compareAsOfDate'] != null;
    final balanced = data['isBalanced'] == true;
    final discrepancy = _num(data['discrepancy']);
    final cols = [
      ReportTableColumnDef(label: hasCmp ? 'Current Date' : 'Balance (BHD)', width: 150),
      if (hasCmp) ...const [
        ReportTableColumnDef(label: 'Comparison Date', width: 150),
        ReportTableColumnDef(label: 'Difference', width: 140),
      ],
    ];

    List<String> cellBuilder(Map<String, dynamic> n, bool _) => [
          _fmtAmt(n['amount']),
          if (hasCmp) ...[
            _fmtAmt(n['compareAmount']),
            _fmtAmt(n['difference']),
          ],
        ];

    final hierarchy = (data['hierarchy'] as Map?) ?? {};
    final assetNodes = (hierarchy['assets'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final liabNodes = (hierarchy['liabilities'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final eqNodes = (hierarchy['equity'] as List?)?.cast<Map<String, dynamic>>() ?? [];

    final assetsMap = (data['assets'] as Map?) ?? {};
    final liabMap = (data['liabilities'] as Map?) ?? {};
    final eqMap = (data['equity'] as Map?) ?? {};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: (balanced ? AppColors.success : AppColors.danger).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: (balanced ? AppColors.success : AppColors.danger).withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              Icon(
                balanced ? Icons.verified_rounded : Icons.warning_amber_rounded,
                color: balanced ? AppColors.success : AppColors.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  balanced
                      ? 'Balance Sheet Reconciled — Total Assets (${CurrencyFormatter.formatBHD(_num(assetsMap['total']))}) = Liabilities + Equity'
                      : 'Balance Sheet Out of Balance — Discrepancy: ${CurrencyFormatter.formatBHD(discrepancy)}',
                  style: AppTypography.tableHeader.copyWith(
                    color: balanced ? AppColors.success : AppColors.danger,
                  ),
                ),
              ),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Assets', style: AppTypography.cardHeading),
              const SizedBox(height: 12),
              ReportHierarchyTable(
                rootNodes: assetNodes,
                numericColumns: cols,
                cellBuilder: cellBuilder,
                searchQuery: _tableSearch,
                onAccountTap: _openGlDrilldown,
                summaryLines: [
                  ReportSummaryLine(
                    label: 'Total Assets',
                    isGrandTotal: true,
                    values: [
                      _fmtAmt(assetsMap['total']),
                      if (hasCmp) ...[_fmtAmt(assetsMap['compareTotal']), _fmtAmt(assetsMap['difference'])],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text('Liabilities', style: AppTypography.cardHeading),
              const SizedBox(height: 12),
              ReportHierarchyTable(
                rootNodes: liabNodes,
                numericColumns: cols,
                cellBuilder: cellBuilder,
                searchQuery: _tableSearch,
                onAccountTap: _openGlDrilldown,
                summaryLines: [
                  ReportSummaryLine(
                    label: 'Total Liabilities',
                    values: [
                      _fmtAmt(liabMap['total']),
                      if (hasCmp) ...[_fmtAmt(liabMap['compareTotal']), _fmtAmt(liabMap['difference'])],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text('Equity', style: AppTypography.cardHeading),
              const SizedBox(height: 12),
              ReportHierarchyTable(
                rootNodes: eqNodes,
                numericColumns: cols,
                cellBuilder: cellBuilder,
                searchQuery: _tableSearch,
                onAccountTap: _openGlDrilldown,
                summaryLines: [
                  ReportSummaryLine(
                    label: 'Total Equity',
                    values: [
                      _fmtAmt(eqMap['total']),
                      if (hasCmp) ...[_fmtAmt(eqMap['compareTotal']), _fmtAmt(eqMap['difference'])],
                    ],
                  ),
                  ReportSummaryLine(
                    label: 'Total Liabilities + Equity',
                    isGrandTotal: true,
                    highlightColor: balanced ? AppColors.primaryAccent : AppColors.danger,
                    values: [
                      _fmtAmt(data['totalLiabilitiesAndEquity']),
                      if (hasCmp) ...[
                        _fmtAmt(data['compareTotalLiabilitiesAndEquity']),
                        _fmtAmt(data['liabilitiesAndEquityDifference']),
                      ],
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
