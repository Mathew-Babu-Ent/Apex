import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/config/platform_helper.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/statement_pdf_helper.dart';
import '../../../core/utils/xlsx_export_helper.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/date_range_filter_button.dart';

/// Embedded Customer 360 Slide-over Drawer
/// Provides a comprehensive customer overview, balance breakdown, full chronological
/// transaction history, and 1-click Statement of Accounts (SOA) export to PDF and Excel.
class Customer360Drawer extends StatefulWidget {
  final String customerId;
  final String customerName;
  final bool embedded;
  final Function(String moduleKey)? onNavigate;

  const Customer360Drawer({
    super.key,
    required this.customerId,
    required this.customerName,
    this.embedded = false,
    this.onNavigate,
  });

  /// Opens the drawer as a smooth slide-in dialog from the right edge.
  static void open(
    BuildContext context, {
    required String customerId,
    required String customerName,
    Function(String moduleKey)? onNavigate,
  }) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Customer 360',
      barrierColor: Colors.black.withOpacity(0.35),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: MediaQuery.of(ctx).size.width.clamp(480.0, 720.0),
              height: double.infinity,
              child: Customer360Drawer(
                customerId: customerId,
                customerName: customerName,
                onNavigate: onNavigate,
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim, _, child) {
        final tween = Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOutCubic));
        return SlideTransition(position: anim.drive(tween), child: child);
      },
    );
  }

  @override
  State<Customer360Drawer> createState() => _Customer360DrawerState();
}

class _Customer360DrawerState extends State<Customer360Drawer> {
  bool _loading = true;
  bool _didInit = false;
  Map<String, dynamic>? _statementData;

  String _dateRangeOption = 'ALL'; // ALL | THIS_MONTH | THIS_YEAR | CUSTOM
  DateTime? _customStart;
  DateTime? _customEnd;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInit) {
      _didInit = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fetchStatement();
      });
    }
  }

  Future<void> _fetchStatement() async {
    setState(() {
      _loading = true;
    });

    String? startStr;
    String? endStr;
    final now = DateTime.now();

    if (_dateRangeOption == 'THIS_MONTH') {
      startStr = DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month, 1));
      endStr = DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month + 1, 0));
    } else if (_dateRangeOption == 'THIS_YEAR') {
      startStr = DateFormat('yyyy-MM-dd').format(DateTime(now.year, 1, 1));
      endStr = DateFormat('yyyy-MM-dd').format(DateTime(now.year, 12, 31));
    } else if (_dateRangeOption == 'CUSTOM') {
      if (_customStart != null) startStr = DateFormat('yyyy-MM-dd').format(_customStart!);
      if (_customEnd != null) endStr = DateFormat('yyyy-MM-dd').format(_customEnd!);
    }

    final store = ApexScope.of(context).apexStore;

    // Instant local preview (<5ms) before live cloud refresh
    if (_statementData == null && mounted) {
      setState(() {
        _statementData = store.buildLocalCustomerStatement(
          widget.customerId,
          startDate: startStr,
          endDate: endStr,
        );
        _loading = false;
      });
    }

    final data = await store.getCustomerStatement(
      widget.customerId,
      startDate: startStr,
      endDate: endStr,
    );

    if (!mounted) return;
    setState(() {
      _statementData = data ??
          store.buildLocalCustomerStatement(
            widget.customerId,
            startDate: startStr,
            endDate: endStr,
          );
      _loading = false;
    });
  }

  Future<void> _exportPdf() async {
    if (_statementData == null) return;
    try {
      final scope = ApexScope.of(context);
      final company = scope.authService.currentCompany;
      final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

      final cust = _statementData!['customer'] as Map<String, dynamic>? ?? {};
      final rawTxs = _statementData!['transactions'] as List? ?? [];
      final txItems = rawTxs.map((t) {
        final m = t as Map<String, dynamic>;
        return StatementTransactionItem(
          date: m['date']?.toString() ?? '',
          reference: m['reference']?.toString() ?? '',
          description: m['description']?.toString() ?? '',
          debit: (m['debit'] as num?)?.toDouble() ?? 0.0,
          credit: (m['credit'] as num?)?.toDouble() ?? 0.0,
          runningBalance: (m['runningBalance'] as num?)?.toDouble() ?? 0.0,
          status: m['status']?.toString() ?? '',
        );
      }).toList();

      final pdfBytes = StatementExportHelper.buildStatementPdf(
        companyName: company?.name ?? 'Apex Commercial Enterprise',
        crNumber: company?.crNumber,
        vatNumber: company?.vatNumber,
        customerName: cust['name']?.toString() ?? widget.customerName,
        customerPhone: cust['phone']?.toString(),
        customerEmail: cust['email']?.toString(),
        customerCr: cust['crNumber']?.toString(),
        customerVat: cust['vatNumber']?.toString(),
        dateRangeLabel: _dateRangeOption == 'ALL' ? 'All Time' : _dateRangeOption,
        openingBalance: (_statementData!['openingBalance'] as num?)?.toDouble() ?? 0.0,
        totalInvoiced: (_statementData!['totalInvoiced'] as num?)?.toDouble() ?? 0.0,
        totalPaid: (_statementData!['totalPaid'] as num?)?.toDouble() ?? 0.0,
        closingBalance: (_statementData!['closingBalance'] as num?)?.toDouble() ?? 0.0,
        transactions: txItems,
      );

      final fileName = 'SOA_${widget.customerName.replaceAll(RegExp(r'\s+'), '_')}_${DateFormat('yyyyMMdd').format(DateTime.now())}.pdf';
      await PlatformHelper.saveFileToDirectory(folder, fileName, pdfBytes);
      await PlatformHelper.writeTempAttachmentAndOpen(fileName, pdfBytes);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Statement of Accounts saved as $fileName'), backgroundColor: AppColors.success),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export error: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _exportXlsx() async {
    if (_statementData == null) return;
    try {
      final scope = ApexScope.of(context);
      final company = scope.authService.currentCompany;
      final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

      final cust = _statementData!['customer'] as Map<String, dynamic>? ?? {};
      final rawTxs = _statementData!['transactions'] as List? ?? [];
      final txItems = rawTxs.map((t) {
        final m = t as Map<String, dynamic>;
        return StatementTransactionItem(
          date: m['date']?.toString() ?? '',
          reference: m['reference']?.toString() ?? '',
          description: m['description']?.toString() ?? '',
          debit: (m['debit'] as num?)?.toDouble() ?? 0.0,
          credit: (m['credit'] as num?)?.toDouble() ?? 0.0,
          runningBalance: (m['runningBalance'] as num?)?.toDouble() ?? 0.0,
          status: m['status']?.toString() ?? '',
        );
      }).toList();

      final rangeLabel = _dateRangeOption == 'CUSTOM' && _customStart != null && _customEnd != null
          ? '${DateFormat('yyyy-MM-dd').format(_customStart!)} to ${DateFormat('yyyy-MM-dd').format(_customEnd!)}'
          : (_dateRangeOption == 'ALL' ? 'All Time' : _dateRangeOption);

      final bytes = XlsxExportHelper.buildStatementXlsx(
        companyName: company?.name ?? 'Apex Commercial Enterprise',
        customerName: cust['name']?.toString() ?? widget.customerName,
        dateRangeLabel: rangeLabel,
        openingBalance: (_statementData!['openingBalance'] as num?)?.toDouble() ?? 0.0,
        totalInvoiced: (_statementData!['totalInvoiced'] as num?)?.toDouble() ?? 0.0,
        totalPaid: (_statementData!['totalPaid'] as num?)?.toDouble() ?? 0.0,
        closingBalance: (_statementData!['closingBalance'] as num?)?.toDouble() ?? 0.0,
        transactions: txItems,
      );

      final fileName = 'SOA_${widget.customerName.replaceAll(RegExp(r'\s+'), '_')}_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx';
      await PlatformHelper.saveFileToDirectory(folder, fileName, bytes);
      await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Native Excel workbook saved as $fileName'), backgroundColor: AppColors.success),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Excel export error: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _exportCsv() async {
    if (_statementData == null) return;
    try {
      final scope = ApexScope.of(context);
      final company = scope.authService.currentCompany;
      final folder = await scope.apexStore.ensureDefaultReceiptsFolder();

      final cust = _statementData!['customer'] as Map<String, dynamic>? ?? {};
      final rawTxs = _statementData!['transactions'] as List? ?? [];
      final txItems = rawTxs.map((t) {
        final m = t as Map<String, dynamic>;
        return StatementTransactionItem(
          date: m['date']?.toString() ?? '',
          reference: m['reference']?.toString() ?? '',
          description: m['description']?.toString() ?? '',
          debit: (m['debit'] as num?)?.toDouble() ?? 0.0,
          credit: (m['credit'] as num?)?.toDouble() ?? 0.0,
          runningBalance: (m['runningBalance'] as num?)?.toDouble() ?? 0.0,
          status: m['status']?.toString() ?? '',
        );
      }).toList();

      final csvContent = StatementExportHelper.buildStatementCsv(
        companyName: company?.name ?? 'Apex Commercial Enterprise',
        customerName: cust['name']?.toString() ?? widget.customerName,
        dateRangeLabel: _dateRangeOption == 'ALL' ? 'All Time' : _dateRangeOption,
        openingBalance: (_statementData!['openingBalance'] as num?)?.toDouble() ?? 0.0,
        totalInvoiced: (_statementData!['totalInvoiced'] as num?)?.toDouble() ?? 0.0,
        totalPaid: (_statementData!['totalPaid'] as num?)?.toDouble() ?? 0.0,
        closingBalance: (_statementData!['closingBalance'] as num?)?.toDouble() ?? 0.0,
        transactions: txItems,
      );

      final fileName = 'SOA_${widget.customerName.replaceAll(RegExp(r'\s+'), '_')}_${DateFormat('yyyyMMdd').format(DateTime.now())}.csv';
      final bytes = utf8.encode(csvContent);
      await PlatformHelper.saveFileToDirectory(folder, fileName, bytes);
      await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Excel spreadsheet saved as $fileName'), backgroundColor: AppColors.success),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export error: $e'), backgroundColor: AppColors.danger),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cust = _statementData?['customer'] as Map<String, dynamic>? ?? {};
    final closingBal = (_statementData?['closingBalance'] as num?)?.toDouble() ?? 0.0;
    final totalInvoiced = (_statementData?['totalInvoiced'] as num?)?.toDouble() ?? 0.0;
    final totalPaid = (_statementData?['totalPaid'] as num?)?.toDouble() ?? 0.0;
    final rawTxs = _statementData?['transactions'] as List? ?? [];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.primaryBackground,
        boxShadow: widget.embedded
            ? null
            : const [
                BoxShadow(color: Colors.black26, blurRadius: 20, spreadRadius: 4),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.embedded) ...[
            // Drawer Header
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
              color: AppColors.surface,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.primaryAccent.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.person, color: AppColors.primaryAccent, size: 24),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(widget.customerName,
                                  style: AppTypography.cardHeading.copyWith(fontSize: 18),
                                  overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              Text(
                                cust['phone']?.toString() ?? cust['email']?.toString() ?? 'Customer 360 & Ledger',
                                style: AppTypography.metadata,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                    tooltip: 'Close Drawer',
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
          ],

          // Date Filter Bar & Export Actions
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            color: AppColors.surfaceSubtle,
            child: Wrap(
              spacing: 6,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Period: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                _buildDateChip('ALL', 'All Time'),
                _buildDateChip('THIS_MONTH', 'This Month'),
                _buildDateChip('THIS_YEAR', 'This Year'),
                DateRangeFilterButton(
                  selectedRange: _customStart != null && _customEnd != null
                      ? DateTimeRange(start: _customStart!, end: _customEnd!)
                      : null,
                  defaultLabel: 'Custom',
                  onChanged: (range) {
                    setState(() {
                      if (range == null) {
                        _dateRangeOption = 'ALL';
                        _customStart = null;
                        _customEnd = null;
                      } else {
                        _dateRangeOption = 'CUSTOM';
                        _customStart = range.start;
                        _customEnd = range.end;
                      }
                    });
                    _fetchStatement();
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _exportXlsx,
                  icon: const Icon(Icons.grid_on_rounded, size: 15),
                  label: const Text('Excel (.xlsx)'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _exportCsv,
                  icon: const Icon(Icons.table_chart_outlined, size: 15),
                  label: const Text('CSV'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _exportPdf,
                  icon: const Icon(Icons.picture_as_pdf, size: 16),
                  label: const Text('PDF'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),

          // Balance Overview Cards
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Row(
              children: [
                Expanded(
                  child: _buildMetricTile(
                    'Total Invoiced',
                    CurrencyFormatter.formatBHD(totalInvoiced),
                    Icons.receipt_long_outlined,
                    AppColors.primaryAccent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildMetricTile(
                    'Total Paid',
                    CurrencyFormatter.formatBHD(totalPaid),
                    Icons.check_circle_outline,
                    AppColors.success,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildMetricTile(
                    'Outstanding Balance',
                    CurrencyFormatter.formatBHD(closingBal),
                    Icons.account_balance_wallet_outlined,
                    closingBal > 0 ? AppColors.danger : AppColors.success,
                    highlight: true,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Statement of Accounts Table
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : rawTxs.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.folder_open, size: 48, color: AppColors.secondaryText),
                            const SizedBox(height: 12),
                            Text('No transactions found for this customer.', style: AppTypography.bodySecondary),
                          ],
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AppCard(
                          title: 'Statement of Accounts Ledger',
                          subtitle: 'Chronological list of all invoices, payments, and balances',
                          padding: EdgeInsets.zero,
                          child: Table(
                            columnWidths: const {
                              0: FlexColumnWidth(1.4),
                              1: FlexColumnWidth(1.8),
                              2: FlexColumnWidth(2.6),
                              3: FlexColumnWidth(1.5),
                              4: FlexColumnWidth(1.5),
                              5: FlexColumnWidth(1.8),
                            },
                            children: [
                              TableRow(
                                decoration: const BoxDecoration(
                                  color: AppColors.surfaceSubtle,
                                  border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                                ),
                                children: [
                                  Padding(padding: const EdgeInsets.all(10), child: Text('Date', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('Ref #', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('Description', style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('Invoiced', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('Paid', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  Padding(padding: const EdgeInsets.all(10), child: Text('Balance', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                ],
                              ),
                              ...rawTxs.map((t) {
                                final m = t as Map<String, dynamic>;
                                final dateStr = (m['date']?.toString() ?? '');
                                final shortDate = dateStr.length >= 10 ? dateStr.substring(0, 10) : dateStr;
                                final debit = (m['debit'] as num?)?.toDouble() ?? 0.0;
                                final credit = (m['credit'] as num?)?.toDouble() ?? 0.0;
                                final bal = (m['runningBalance'] as num?)?.toDouble() ?? 0.0;

                                return TableRow(
                                  decoration: const BoxDecoration(
                                    border: Border(bottom: BorderSide(color: AppColors.borderSubtle, width: 1)),
                                  ),
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(shortDate, style: AppTypography.metadata),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Builder(
                                        builder: (context) {
                                          final ref = m['reference']?.toString() ?? '';
                                          final upper = ref.toUpperCase();
                                          final isLinkable = widget.onNavigate != null &&
                                              (upper.startsWith('INV-') ||
                                                  upper.startsWith('REC-') ||
                                                  upper.startsWith('CN-') ||
                                                  upper.startsWith('BILL-'));
                                          if (!isLinkable) {
                                            return Text(
                                              ref,
                                              style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                            );
                                          }
                                          return InkWell(
                                            onTap: () {
                                              final store = ApexScope.of(context).apexStore;
                                              if (!widget.embedded) Navigator.pop(context);
                                              if (upper.startsWith('BILL-')) {
                                                store.requestOpenPurchaseBill(ref);
                                                widget.onNavigate!('purchases');
                                              } else {
                                                store.requestOpenInvoice(ref);
                                                widget.onNavigate!('invoicing');
                                              }
                                            },
                                            child: Text(
                                              ref,
                                              style: AppTypography.bodyMedium.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.primaryAccent,
                                                decoration: TextDecoration.underline,
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(m['description']?.toString() ?? '',
                                          style: AppTypography.bodyMedium, overflow: TextOverflow.ellipsis),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(debit > 0 ? CurrencyFormatter.formatBHD(debit, includeSymbol: false) : '-',
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(credit > 0 ? CurrencyFormatter.formatBHD(credit, includeSymbol: false) : '-',
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount.copyWith(color: AppColors.success)),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(CurrencyFormatter.formatBHD(bal, includeSymbol: false),
                                          textAlign: TextAlign.right,
                                          style: AppTypography.financialTableAmount.copyWith(
                                            fontWeight: FontWeight.bold,
                                            color: bal > 0 ? AppColors.danger : AppColors.primaryText,
                                          )),
                                    ),
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildDateChip(String key, String label) {
    final active = _dateRangeOption == key;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 11, color: active ? Colors.white : AppColors.primaryText)),
      selected: active,
      selectedColor: AppColors.primaryAccent,
      onSelected: (selected) {
        if (selected) {
          setState(() => _dateRangeOption = key);
          _fetchStatement();
        }
      },
    );
  }

  Widget _buildMetricTile(String label, String value, IconData icon, Color color, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: highlight ? color.withOpacity(0.5) : AppColors.border, width: highlight ? 1.5 : 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(label, style: AppTypography.metadata),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: AppTypography.cardHeading.copyWith(fontSize: 16, color: highlight ? color : null)),
        ],
      ),
    );
  }
}
