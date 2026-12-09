import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/config/platform_helper.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/statement_pdf_helper.dart';
import '../../../core/utils/xlsx_export_helper.dart';
import '../../../core/widgets/status_badge.dart';
import 'party_form_dialog.dart';

/// Shared Party 360° Inspector showing independent Receivable (1200) & Payable (2010)
/// ledgers, Statement of Accounts with PDF/Excel/CSV export, and relationship quick-actions.
class PartyDetailDialog extends StatefulWidget {
  final PartyModel party;
  final String initialLedgerType; // CUSTOMER | SUPPLIER

  const PartyDetailDialog({
    super.key,
    required this.party,
    required this.initialLedgerType,
  });

  static Future<void> show(
    BuildContext context, {
    required PartyModel party,
    required String initialLedgerType,
  }) {
    return showDialog(
      context: context,
      builder: (_) => PartyDetailDialog(party: party, initialLedgerType: initialLedgerType),
    );
  }

  @override
  State<PartyDetailDialog> createState() => _PartyDetailDialogState();
}

class _PartyDetailDialogState extends State<PartyDetailDialog> {
  late PartyModel _party;
  late String _ledgerType;
  DateTime? _startDate;
  DateTime? _endDate;
  bool _loadingStatement = false;
  bool _initializedLocal = false;
  Map<String, dynamic>? _statement;

  @override
  void initState() {
    super.initState();
    _party = widget.party;
    _ledgerType = widget.initialLedgerType;
    if (_ledgerType == 'CUSTOMER' && !_party.isCustomer && _party.isSupplier) {
      _ledgerType = 'SUPPLIER';
    } else if (_ledgerType == 'SUPPLIER' && !_party.isSupplier && _party.isCustomer) {
      _ledgerType = 'CUSTOMER';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadData();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedLocal) {
      _initializedLocal = true;
      final store = ApexScope.of(context).apexStore;
      _statement = store.buildLocalPartyStatement(
        _party,
        ledgerType: _ledgerType,
        startDate: _startDate,
        endDate: _endDate,
      );
    }
  }

  Future<void> _loadData() async {
    final store = ApexScope.of(context).apexStore;
    // Render immediately from local SQLite-hydrated journal entries (0ms)
    final localStmt = store.buildLocalPartyStatement(
      _party,
      ledgerType: _ledgerType,
      startDate: _startDate,
      endDate: _endDate,
    );
    setState(() {
      _statement = localStmt;
      _loadingStatement = false;
    });

    // Background refresh from server in parallel
    final results = await Future.wait([
      store.fetchPartyDetails(_party.id),
      store.fetchPartyStatement(
        _party.id,
        ledgerType: _ledgerType,
        startDate: _startDate,
        endDate: _endDate,
      ),
    ]);
    if (!mounted) return;
    final detailsRes = results[0];
    final stmt = results[1];
    setState(() {
      if (detailsRes?['party'] is Map<String, dynamic>) {
        _party = PartyModel.fromJson(detailsRes!['party'] as Map<String, dynamic>);
      }
      if (stmt != null) {
        _statement = stmt;
      }
    });
  }

  List<StatementTransactionItem> _buildTxItems() {
    final rawTxs = _statement?['transactions'] as List? ?? [];
    return rawTxs.map((t) {
      final m = t as Map<String, dynamic>;
      return StatementTransactionItem(
        date: m['date']?.toString() ?? '',
        reference: m['entryNumber']?.toString() ?? m['referenceType']?.toString() ?? '',
        description: m['description']?.toString() ?? '',
        debit: (m['debit'] as num?)?.toDouble() ?? 0.0,
        credit: (m['credit'] as num?)?.toDouble() ?? 0.0,
        runningBalance: (m['runningBalance'] as num?)?.toDouble() ?? 0.0,
        status: m['referenceType']?.toString() ?? 'POSTED',
      );
    }).toList();
  }

  String _rangeLabel() {
    if (_startDate != null && _endDate != null) {
      return '${DateFormat('yyyy-MM-dd').format(_startDate!)} to ${DateFormat('yyyy-MM-dd').format(_endDate!)}';
    }
    return 'All Time';
  }

  Future<void> _exportStatement(String kind) async {
    if (_statement == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final scope = ApexScope.of(context);
      final company = scope.authService.currentCompany;
      final folder = await scope.apexStore.ensureDefaultReceiptsFolder();
      final txs = _buildTxItems();
      final opening = (_statement!['openingBalance'] as num?)?.toDouble() ?? 0.0;
      final debitTot = (_statement!['totalDebit'] as num?)?.toDouble() ?? 0.0;
      final creditTot = (_statement!['totalCredit'] as num?)?.toDouble() ?? 0.0;
      final closing = (_statement!['closingBalance'] as num?)?.toDouble() ?? 0.0;
      final dateStr = DateFormat('yyyyMMdd').format(DateTime.now());
      final cleanName = _party.name.replaceAll(RegExp(r'\s+'), '_');

      if (kind == 'PDF') {
        final bytes = StatementExportHelper.buildStatementPdf(
          companyName: company?.name ?? 'Apex Commercial Enterprise',
          crNumber: company?.crNumber,
          vatNumber: company?.vatNumber,
          customerName: '${_party.name} (${_ledgerType == "CUSTOMER" ? "Customer AR" : "Supplier AP"})',
          customerPhone: _party.phone,
          customerEmail: _party.email,
          customerCr: _party.crNumber,
          customerVat: _party.vatNumber,
          dateRangeLabel: _rangeLabel(),
          openingBalance: opening,
          totalInvoiced: _ledgerType == 'CUSTOMER' ? debitTot : creditTot,
          totalPaid: _ledgerType == 'CUSTOMER' ? creditTot : debitTot,
          closingBalance: closing,
          transactions: txs,
        );
        final fileName = 'SOA_${_ledgerType}_${cleanName}_$dateStr.pdf';
        await PlatformHelper.saveFileToDirectory(folder, fileName, bytes);
        await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes);
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(content: Text('PDF saved as $fileName'), backgroundColor: AppColors.success));
      } else if (kind == 'XLSX') {
        final bytes = XlsxExportHelper.buildStatementXlsx(
          companyName: company?.name ?? 'Apex Commercial Enterprise',
          customerName: '${_party.name} (${_ledgerType == "CUSTOMER" ? "Customer AR" : "Supplier AP"})',
          dateRangeLabel: _rangeLabel(),
          openingBalance: opening,
          totalInvoiced: _ledgerType == 'CUSTOMER' ? debitTot : creditTot,
          totalPaid: _ledgerType == 'CUSTOMER' ? creditTot : debitTot,
          closingBalance: closing,
          transactions: txs,
        );
        final fileName = 'SOA_${_ledgerType}_${cleanName}_$dateStr.xlsx';
        await PlatformHelper.saveFileToDirectory(folder, fileName, bytes);
        await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes);
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(content: Text('Excel workbook saved as $fileName'), backgroundColor: AppColors.success));
      } else {
        final csv = StatementExportHelper.buildStatementCsv(
          companyName: company?.name ?? 'Apex Commercial Enterprise',
          customerName: '${_party.name} (${_ledgerType == "CUSTOMER" ? "Customer AR" : "Supplier AP"})',
          dateRangeLabel: _rangeLabel(),
          openingBalance: opening,
          totalInvoiced: _ledgerType == 'CUSTOMER' ? debitTot : creditTot,
          totalPaid: _ledgerType == 'CUSTOMER' ? creditTot : debitTot,
          closingBalance: closing,
          transactions: txs,
        );
        final bytes = utf8.encode(csv);
        final fileName = 'SOA_${_ledgerType}_${cleanName}_$dateStr.csv';
        await PlatformHelper.saveFileToDirectory(folder, fileName, bytes);
        await PlatformHelper.writeTempAttachmentAndOpen(fileName, bytes);
        if (!mounted) return;
        messenger.showSnackBar(SnackBar(content: Text('CSV saved as $fileName'), backgroundColor: AppColors.success));
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Export error: $e'), backgroundColor: AppColors.danger));
    }
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _startDate != null && _endDate != null
          ? DateTimeRange(start: _startDate!, end: _endDate!)
          : DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
    );
    if (picked != null) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isDual = _party.isCustomer && _party.isSupplier;
    final rawTxs = _statement?['transactions'] as List? ?? [];

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960, maxHeight: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: AppColors.primaryAccentLight,
                    child: Icon(
                      _party.partyType == 'COMPANY' ? Icons.business : Icons.person,
                      color: AppColors.primaryAccent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(_party.name, style: AppTypography.pageHeading.copyWith(fontSize: 20)),
                            ),
                            const SizedBox(width: 8),
                            StatusBadge(
                              label: _party.partyType == 'COMPANY' ? 'Company' : 'Individual',
                              variant: BadgeVariant.neutral,
                            ),
                            if (_party.isCustomer) ...[
                              const SizedBox(width: 6),
                              const StatusBadge(label: 'Customer', variant: BadgeVariant.information),
                            ],
                            if (_party.isSupplier) ...[
                              const SizedBox(width: 6),
                              const StatusBadge(label: 'Supplier', variant: BadgeVariant.warning),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if ((_party.crNumber ?? '').isNotEmpty) 'CR: ${_party.crNumber}',
                            if ((_party.vatNumber ?? '').isNotEmpty) 'VAT: ${_party.vatNumber}',
                            if ((_party.phone ?? '').isNotEmpty) _party.phone!,
                            if ((_party.email ?? '').isNotEmpty) _party.email!,
                          ].join('  •  '),
                          style: AppTypography.metadata,
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final updated = await PartyFormDialog.show(context, existingParty: _party);
                      if (updated != null && mounted) {
                        setState(() => _party = updated);
                        await _loadData();
                      }
                    },
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit Party'),
                  ),
                  const SizedBox(width: 6),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),

            // Independent AR & AP Ledger Cards (Never Auto-Netted)
            Container(
              color: AppColors.surfaceSubtle,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              child: Row(
                children: [
                  if (_party.isCustomer)
                    Expanded(
                      child: _LedgerSummaryTile(
                        title: 'Customer Receivable Balance (AR 1200)',
                        ledgerCode: _party.customerLedger?.code ?? 'AR',
                        balance: _party.receivableBalance,
                        accent: AppColors.primaryAccent,
                        selected: _ledgerType == 'CUSTOMER',
                        onTap: () {
                          if (_ledgerType != 'CUSTOMER') {
                            setState(() => _ledgerType = 'CUSTOMER');
                            _loadData();
                          }
                        },
                      ),
                    ),
                  if (isDual) const SizedBox(width: 14),
                  if (_party.isSupplier)
                    Expanded(
                      child: _LedgerSummaryTile(
                        title: 'Supplier Payable Balance (AP 2010)',
                        ledgerCode: _party.supplierLedger?.code ?? 'AP',
                        balance: _party.payableBalance,
                        accent: AppColors.warning,
                        selected: _ledgerType == 'SUPPLIER',
                        onTap: () {
                          if (_ledgerType != 'SUPPLIER') {
                            setState(() => _ledgerType = 'SUPPLIER');
                            _loadData();
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),

            // Statement Controls & Summary
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    _ledgerType == 'CUSTOMER'
                        ? 'Customer Sub-Ledger Statement (${_party.customerLedger?.code ?? "AR"})'
                        : 'Supplier Sub-Ledger Statement (${_party.supplierLedger?.code ?? "AP"})',
                    style: AppTypography.cardHeading.copyWith(fontSize: 15),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickDateRange,
                        icon: const Icon(Icons.date_range, size: 15),
                        label: Text(_rangeLabel()),
                      ),
                      if (_startDate != null)
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _startDate = null;
                              _endDate = null;
                            });
                            _loadData();
                          },
                          child: const Text('Clear Dates'),
                        ),
                      OutlinedButton.icon(
                        onPressed: _statement == null ? null : () => _exportStatement('PDF'),
                        icon: const Icon(Icons.picture_as_pdf_outlined, size: 15),
                        label: const Text('PDF'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _statement == null ? null : () => _exportStatement('XLSX'),
                        icon: const Icon(Icons.table_chart_outlined, size: 15),
                        label: const Text('Excel'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _statement == null ? null : () => _exportStatement('CSV'),
                        icon: const Icon(Icons.download_outlined, size: 15),
                        label: const Text('CSV'),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (_statement != null && !_loadingStatement)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                child: Row(
                  children: [
                    _MiniMetric('Opening', CurrencyFormatter.formatBHD((_statement!['openingBalance'] as num?)?.toDouble() ?? 0.0)),
                    const SizedBox(width: 16),
                    _MiniMetric('Total Debits', CurrencyFormatter.formatBHD((_statement!['totalDebit'] as num?)?.toDouble() ?? 0.0)),
                    const SizedBox(width: 16),
                    _MiniMetric('Total Credits', CurrencyFormatter.formatBHD((_statement!['totalCredit'] as num?)?.toDouble() ?? 0.0)),
                    const SizedBox(width: 16),
                    _MiniMetric(
                      'Closing Balance',
                      CurrencyFormatter.formatBHD((_statement!['closingBalance'] as num?)?.toDouble() ?? 0.0),
                      bold: true,
                    ),
                  ],
                ),
              ),

            const Divider(height: 1, color: AppColors.borderSubtle),

            // Ledger Rows
            Expanded(
              child: _loadingStatement
                  ? const Center(child: CircularProgressIndicator())
                  : rawTxs.isEmpty
                      ? Center(
                          child: Text(
                            'No posted journal activity on this ${_ledgerType.toLowerCase()} sub-ledger for the selected range.',
                            style: AppTypography.bodySecondary,
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                          itemCount: rawTxs.length + 1,
                          separatorBuilder: (_, _) => const Divider(height: 1, color: AppColors.borderSubtle),
                          itemBuilder: (_, idx) {
                            if (idx == 0) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                child: Row(
                                  children: [
                                    SizedBox(width: 95, child: Text('DATE', style: AppTypography.tableHeader)),
                                    SizedBox(width: 110, child: Text('ENTRY #', style: AppTypography.tableHeader)),
                                    Expanded(child: Text('DESCRIPTION', style: AppTypography.tableHeader)),
                                    SizedBox(width: 95, child: Text('DEBIT', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                    SizedBox(width: 95, child: Text('CREDIT', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                    SizedBox(width: 105, child: Text('BALANCE', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                  ],
                                ),
                              );
                            }
                            final row = rawTxs[idx - 1] as Map<String, dynamic>;
                            final date = DateTime.tryParse(row['date']?.toString() ?? '') ?? DateTime.now();
                            final dr = (row['debit'] as num?)?.toDouble() ?? 0.0;
                            final cr = (row['credit'] as num?)?.toDouble() ?? 0.0;
                            final bal = (row['runningBalance'] as num?)?.toDouble() ?? 0.0;

                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 95,
                                    child: Text(DateFormat('yyyy-MM-dd').format(date), style: AppTypography.metadata),
                                  ),
                                  SizedBox(
                                    width: 110,
                                    child: Text(
                                      row['entryNumber']?.toString() ?? '',
                                      style: AppTypography.bodyMedium.copyWith(fontFamily: 'monospace', fontSize: 12),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      row['description']?.toString() ?? '',
                                      style: AppTypography.bodyMedium.copyWith(fontSize: 12.5),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 95,
                                    child: Text(
                                      dr > 0 ? CurrencyFormatter.formatBHD(dr, includeSymbol: false) : '-',
                                      textAlign: TextAlign.right,
                                      style: AppTypography.financialTableAmount.copyWith(fontSize: 12.5),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 95,
                                    child: Text(
                                      cr > 0 ? CurrencyFormatter.formatBHD(cr, includeSymbol: false) : '-',
                                      textAlign: TextAlign.right,
                                      style: AppTypography.financialTableAmount.copyWith(fontSize: 12.5),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 105,
                                    child: Text(
                                      CurrencyFormatter.formatBHD(bal, includeSymbol: false),
                                      textAlign: TextAlign.right,
                                      style: AppTypography.financialTableAmount.copyWith(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: bal > 0 ? AppColors.primaryText : AppColors.success,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LedgerSummaryTile extends StatelessWidget {
  final String title;
  final String ledgerCode;
  final double balance;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  const _LedgerSummaryTile({
    required this.title,
    required this.ledgerCode,
    required this.balance,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? accent : AppColors.border, width: selected ? 1.6 : 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('Sub-Ledger: $ledgerCode (Never netted against opposite role)', style: AppTypography.metadata.copyWith(fontSize: 11)),
              ],
            ),
            Text(
              CurrencyFormatter.formatBHD(balance),
              style: AppTypography.financialTableAmount.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: balance > 0 ? accent : AppColors.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;

  const _MiniMetric(this.label, this.value, {this.bold = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTypography.metadata.copyWith(fontSize: 10.5)),
          Text(
            value,
            style: AppTypography.financialTableAmount.copyWith(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
