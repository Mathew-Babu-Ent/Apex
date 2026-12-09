import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/models/apex_models.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/stat_card.dart';
import '../../../core/widgets/status_badge.dart';

/// Shared Aging Report tab & invoice/bill drill-down used by both Receivables & Payables screens.
class AgingReportTab extends StatefulWidget {
  final bool isReceivables;

  const AgingReportTab({super.key, required this.isReceivables});

  @override
  State<AgingReportTab> createState() => _AgingReportTabState();
}

class _AgingReportTabState extends State<AgingReportTab> {
  DateTime _asOfDate = DateTime.now();
  bool _loading = false;
  AgingReportModel? _report;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadReport();
    });
  }

  Future<void> _loadReport() async {
    setState(() => _loading = true);
    final store = ApexScope.of(context).apexStore;
    final res = widget.isReceivables
        ? await store.loadReceivablesAging(asOfDate: _asOfDate)
        : await store.loadPayablesAging(asOfDate: _asOfDate);
    if (!mounted) return;
    setState(() {
      _report = res ?? (widget.isReceivables ? store.receivablesAging : store.payablesAging);
      _loading = false;
    });
  }

  Future<void> _pickAsOfDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _asOfDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
    );
    if (picked != null) {
      setState(() => _asOfDate = picked);
      await _loadReport();
    }
  }

  Future<void> _openDrillDown(AgingPartyRowModel partyRow) async {
    final store = ApexScope.of(context).apexStore;
    final detail = widget.isReceivables
        ? await store.loadReceivablesAging(asOfDate: _asOfDate, partyId: partyRow.partyId)
        : await store.loadPayablesAging(asOfDate: _asOfDate, partyId: partyRow.partyId);
    if (!mounted) return;
    final fullRow = detail?.parties.where((p) => p.partyId == partyRow.partyId).firstOrNull ?? partyRow;

    await showDialog(
      context: context,
      builder: (_) => _AgingDrillDownDialog(
        partyRow: fullRow,
        isReceivables: widget.isReceivables,
        asOfDate: _asOfDate,
        onDueDateUpdated: _loadReport,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final buckets = report?.summaryBuckets ?? const AgingBucketsModel();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Toolbar: As-of-Date + Missing Due Date warning
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history_toggle_off, size: 18, color: AppColors.primaryAccent),
                  const SizedBox(width: 8),
                  Text('As of Date:', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _pickAsOfDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 15),
                    label: Text(DateFormat('yyyy-MM-dd').format(_asOfDate)),
                  ),
                  const SizedBox(width: 8),
                  if (DateFormat('yyyy-MM-dd').format(_asOfDate) != DateFormat('yyyy-MM-dd').format(DateTime.now()))
                    TextButton(
                      onPressed: () {
                        setState(() => _asOfDate = DateTime.now());
                        _loadReport();
                      },
                      child: const Text('Reset to Today'),
                    ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if ((report?.missingDueDateCount ?? 0) > 0)
                    Container(
                      margin: const EdgeInsets.only(right: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.warningLight,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.warning),
                      ),
                      child: Text(
                        '${report!.missingDueDateCount} document(s) missing due date — click row to review',
                        style: AppTypography.metadata.copyWith(color: AppColors.warning, fontWeight: FontWeight.w600),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _loadReport,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Recompute'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 5 Mutually Exclusive Aging Buckets + Unapplied Credits Summary
        LayoutBuilder(
          builder: (context, constraints) {
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _BucketCard('Current / Not Due', buckets.current, AppColors.success),
                _BucketCard('1–30 Days', buckets.days1To30, AppColors.primaryAccent),
                _BucketCard('31–60 Days', buckets.days31To60, AppColors.warning),
                _BucketCard('61–90 Days', buckets.days61To90, const Color(0xFFEA580C)),
                _BucketCard('91+ Days', buckets.days91Plus, AppColors.danger),
                _BucketCard(
                  widget.isReceivables ? 'Unapplied Credits/Receipts' : 'Unapplied Credits/Advances',
                  report?.totalUnapplied ?? 0.0,
                  AppColors.secondaryText,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Reconciliation Strip (Control GL vs Subledger vs Aging Net)
        if (report != null)
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      report.glVsSubledgerDifference.abs() < 0.005 ? Icons.verified_outlined : Icons.info_outline,
                      size: 18,
                      color: report.glVsSubledgerDifference.abs() < 0.005 ? AppColors.success : AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'GL ${report.glControlCode} Control: ${CurrencyFormatter.formatBHD(report.glControlBalance)}',
                      style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Text(
                  'Sub-Ledgers Sum: ${CurrencyFormatter.formatBHD(report.subledgerBalance)}',
                  style: AppTypography.metadata,
                ),
                Text(
                  'Net ${widget.isReceivables ? "Receivable" : "Payable"} Position: ${CurrencyFormatter.formatBHD(report.netPosition)}',
                  style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  'GL vs Sub-Ledger Diff: ${CurrencyFormatter.formatBHD(report.glVsSubledgerDifference)}',
                  style: AppTypography.metadata.copyWith(
                    color: report.glVsSubledgerDifference.abs() < 0.005 ? AppColors.success : AppColors.warning,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),

        // Party Aging Matrix Table
        AppCard(
          padding: EdgeInsets.zero,
          child: _loading && report == null
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              : (report == null || report.parties.isEmpty)
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child: Center(
                        child: Text(
                          'No open ${widget.isReceivables ? "receivables" : "payables"} or unapplied credits as of ${DateFormat('yyyy-MM-dd').format(_asOfDate)}.',
                          style: AppTypography.bodySecondary,
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 1080),
                        child: Table(
                          columnWidths: const {
                            0: FlexColumnWidth(2.4),
                            1: FlexColumnWidth(1.2),
                            2: FlexColumnWidth(1.2),
                            3: FlexColumnWidth(1.2),
                            4: FlexColumnWidth(1.2),
                            5: FlexColumnWidth(1.2),
                            6: FlexColumnWidth(1.3),
                            7: FlexColumnWidth(1.3),
                            8: FlexColumnWidth(1.3),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(
                                color: AppColors.tableHeaderBackground,
                                border: Border(bottom: BorderSide(color: AppColors.border)),
                              ),
                              children: [
                                Padding(padding: const EdgeInsets.all(12), child: Text('PARTY', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('CURRENT', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('1–30D', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('31–60D', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('61–90D', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('91+D', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('OPEN DOCS', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('UNAPPLIED', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(12), child: Text('NET POSITION', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                              ],
                            ),
                            ...report.parties.map((p) {
                              return TableRow(
                                decoration: const BoxDecoration(
                                  border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                                ),
                                children: [
                                  InkWell(
                                    onTap: () => _openDrillDown(p),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  p.partyName,
                                                  style: AppTypography.bodyMedium.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.primaryAccent,
                                                  ),
                                                ),
                                                if (p.ledgerCode != null || p.missingDueDateCount > 0)
                                                  Text(
                                                    [
                                                      if (p.ledgerCode != null) p.ledgerCode!,
                                                      if (p.missingDueDateCount > 0) '${p.missingDueDateCount} missing due date',
                                                    ].join('  •  '),
                                                    style: AppTypography.metadata.copyWith(
                                                      fontSize: 11,
                                                      color: p.missingDueDateCount > 0 ? AppColors.warning : AppColors.secondaryText,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const Icon(Icons.chevron_right, size: 16, color: AppColors.secondaryText),
                                        ],
                                      ),
                                    ),
                                  ),
                                  _AmtCell(p.buckets.current),
                                  _AmtCell(p.buckets.days1To30),
                                  _AmtCell(p.buckets.days31To60, color: p.buckets.days31To60 > 0 ? AppColors.warning : null),
                                  _AmtCell(p.buckets.days61To90, color: p.buckets.days61To90 > 0 ? const Color(0xFFEA580C) : null),
                                  _AmtCell(p.buckets.days91Plus, color: p.buckets.days91Plus > 0 ? AppColors.danger : null),
                                  _AmtCell(p.totalOutstanding, bold: true),
                                  _AmtCell(p.unappliedAmount, color: p.unappliedAmount > 0 ? AppColors.success : null),
                                  _AmtCell(p.netPosition, bold: true),
                                ],
                              );
                            }),
                          ],
                        ),
                      ),
                    ),
        ),
      ],
    );
  }
}

class _BucketCard extends StatelessWidget {
  final String label;
  final double amount;
  final Color color;

  const _BucketCard(this.label, this.amount, this.color);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 205,
      child: StatCard(
        title: label,
        amount: amount,
        icon: Icons.schedule,
        isNegativeAlert: color == AppColors.danger && amount > 0,
      ),
    );
  }
}

class _AmtCell extends StatelessWidget {
  final double value;
  final bool bold;
  final Color? color;

  const _AmtCell(this.value, {this.bold = false, this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Text(
        value == 0 ? '-' : CurrencyFormatter.formatBHD(value, includeSymbol: false),
        textAlign: TextAlign.right,
        style: AppTypography.financialTableAmount.copyWith(
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          color: color ?? (value == 0 ? AppColors.mutedText : AppColors.primaryText),
        ),
      ),
    );
  }
}

class _AgingDrillDownDialog extends StatefulWidget {
  final AgingPartyRowModel partyRow;
  final bool isReceivables;
  final DateTime asOfDate;
  final Future<void> Function() onDueDateUpdated;

  const _AgingDrillDownDialog({
    required this.partyRow,
    required this.isReceivables,
    required this.asOfDate,
    required this.onDueDateUpdated,
  });

  @override
  State<_AgingDrillDownDialog> createState() => _AgingDrillDownDialogState();
}

class _AgingDrillDownDialogState extends State<_AgingDrillDownDialog> {
  late AgingPartyRowModel _row;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _row = widget.partyRow;
  }

  Future<void> _setDueDateForInvoice(AgingDocumentModel doc) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: doc.issueDate.add(const Duration(days: 30)),
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );
    if (picked == null || !mounted) return;
    setState(() => _saving = true);
    final store = ApexScope.of(context).apexStore;
    final res = await store.setInvoiceDueDate(doc.id, picked);
    if (!mounted) return;
    if (res.success) {
      await widget.onDueDateUpdated();
      final fresh = await store.loadReceivablesAging(asOfDate: widget.asOfDate, partyId: _row.partyId);
      final updatedParty = fresh?.parties.where((p) => p.partyId == _row.partyId).firstOrNull;
      if (mounted) {
        setState(() {
          if (updatedParty != null) _row = updatedParty;
          _saving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Updated due date for ${doc.documentNumber}.'), backgroundColor: AppColors.success),
        );
      }
    } else {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message), backgroundColor: AppColors.danger),
      );
    }
  }

  String _bucketLabel(String key) => switch (key) {
        'days1To30' => '1–30 Days Overdue',
        'days31To60' => '31–60 Days Overdue',
        'days61To90' => '61–90 Days Overdue',
        'days91Plus' => '91+ Days Overdue',
        _ => 'Current / Not Due',
      };

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_row.partyName} — Aging Breakdown', style: AppTypography.cardHeading.copyWith(fontSize: 18)),
                      Text(
                        'As of ${DateFormat('yyyy-MM-dd').format(widget.asOfDate)}  •  Open: ${CurrencyFormatter.formatBHD(_row.totalOutstanding)}  •  Unapplied: ${CurrencyFormatter.formatBHD(_row.unappliedAmount)}',
                        style: AppTypography.metadata,
                      ),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            if (_saving) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  Text(
                    widget.isReceivables ? 'Open Invoices' : 'Open Purchase Bills',
                    style: AppTypography.cardHeading.copyWith(fontSize: 14.5),
                  ),
                  const SizedBox(height: 10),
                  if (_row.documents.isEmpty)
                    Text('No unpaid open documents as of this date.', style: AppTypography.bodySecondary)
                  else
                    ..._row.documents.map((d) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: d.missingDueDate ? AppColors.warning : AppColors.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(d.documentNumber, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w700)),
                                        const SizedBox(width: 8),
                                        StatusBadge(
                                          label: _bucketLabel(d.bucket),
                                          variant: d.bucket == 'current'
                                              ? BadgeVariant.success
                                              : (d.bucket == 'days91Plus' ? BadgeVariant.danger : BadgeVariant.warning),
                                        ),
                                        if (d.missingDueDate) ...[
                                          const SizedBox(width: 6),
                                          const StatusBadge(label: 'Missing Due Date — Review', variant: BadgeVariant.warning),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Issued: ${DateFormat('yyyy-MM-dd').format(d.issueDate)}  •  Due: ${d.dueDate != null ? DateFormat('yyyy-MM-dd').format(d.dueDate!) : "Unset"}  •  Days Past Due: ${d.daysPastDue}',
                                      style: AppTypography.metadata.copyWith(fontSize: 11.5),
                                    ),
                                  ],
                                ),
                              ),
                              if (widget.isReceivables && d.missingDueDate) ...[
                                OutlinedButton.icon(
                                  onPressed: _saving ? null : () => _setDueDateForInvoice(d),
                                  icon: const Icon(Icons.edit_calendar, size: 15),
                                  label: const Text('Set Due Date'),
                                ),
                                const SizedBox(width: 12),
                              ],
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    CurrencyFormatter.formatBHD(d.outstandingAmount),
                                    style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    'of ${CurrencyFormatter.formatBHD(d.totalAmount)}',
                                    style: AppTypography.metadata.copyWith(fontSize: 11),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )),

                  if (_row.unappliedItems.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      widget.isReceivables
                          ? 'Unapplied Credit Notes & On-Account Receipts (Kept Separate from Buckets)'
                          : 'Unapplied Vendor Credits & Advances (Kept Separate from Buckets)',
                      style: AppTypography.cardHeading.copyWith(fontSize: 14.5),
                    ),
                    const SizedBox(height: 10),
                    ..._row.unappliedItems.map((u) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.successLight.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.success),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${u['documentNumber']} (${u['documentType']})',
                                    style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    'Date: ${u['issueDate']?.toString().split('T').first ?? ''}',
                                    style: AppTypography.metadata.copyWith(fontSize: 11.5),
                                  ),
                                ],
                              ),
                              Text(
                                CurrencyFormatter.formatBHD((u['unappliedAmount'] as num?)?.toDouble() ?? 0.0),
                                style: AppTypography.financialTableAmount.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                        )),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
