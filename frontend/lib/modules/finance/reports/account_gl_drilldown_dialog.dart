import 'package:flutter/material.dart';
import '../../../core/services/apex_scope.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/status_badge.dart';

/// Opens a live General Ledger Statement modal for any clicked report account.
/// For AR (`1200`) and AP (`2010`) control accounts, also surfaces subsidiary PartyLedger balances.
class AccountGlDrilldownDialog extends StatefulWidget {
  final String accountId;
  final String accountCode;
  final String accountName;
  final String? startDate;
  final String? endDate;
  final Map<String, dynamic>? subledgerSummary;

  const AccountGlDrilldownDialog({
    super.key,
    required this.accountId,
    required this.accountCode,
    required this.accountName,
    this.startDate,
    this.endDate,
    this.subledgerSummary,
  });

  static Future<void> show(
    BuildContext context, {
    required String accountId,
    required String accountCode,
    required String accountName,
    String? startDate,
    String? endDate,
    Map<String, dynamic>? subledgerSummary,
  }) {
    return showDialog(
      context: context,
      builder: (_) => AccountGlDrilldownDialog(
        accountId: accountId,
        accountCode: accountCode,
        accountName: accountName,
        startDate: startDate,
        endDate: endDate,
        subledgerSummary: subledgerSummary,
      ),
    );
  }

  @override
  State<AccountGlDrilldownDialog> createState() => _AccountGlDrilldownDialogState();
}

class _AccountGlDrilldownDialogState extends State<AccountGlDrilldownDialog> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _report;
  String _activeTab = 'gl'; // gl | subledger

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final store = ApexScope.of(context).apexStore;
    if (widget.accountId == 'current-period-earnings') {
      setState(() {
        _loading = false;
        _report = null;
      });
      return;
    }
    final res = await store.fetchGeneralLedgerReport(
      accountId: widget.accountId,
      startDate: widget.startDate,
      endDate: widget.endDate,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _report = res;
      if (res == null) {
        _error = 'Unable to load General Ledger movements for this account.';
      }
    });
  }

  double _num(dynamic v) => (v is num) ? v.toDouble() : (double.tryParse(v?.toString() ?? '') ?? 0.0);

  @override
  Widget build(BuildContext context) {
    final isControl = widget.accountCode == '1200' || widget.accountCode == '2010';
    final store = ApexScope.of(context).apexStore;
    final partyLedgers = isControl
        ? store.parties.where((p) {
            return widget.accountCode == '1200' ? p.isCustomer : p.isSupplier;
          }).toList()
        : const [];

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primaryAccent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      widget.accountCode,
                      style: AppTypography.tableHeader.copyWith(color: AppColors.primaryAccent),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.accountName, style: AppTypography.sectionHeading),
                        Text(
                          'General Ledger Statement${widget.startDate != null || widget.endDate != null ? ' • ${widget.startDate ?? "Inception"} to ${widget.endDate ?? "Today"}' : ''}',
                          style: AppTypography.metadata,
                        ),
                      ],
                    ),
                  ),
                  if (isControl)
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'gl', label: Text('GL Movements')),
                        ButtonSegment(value: 'subledger', label: Text('Party Subledgers')),
                      ],
                      selected: {_activeTab},
                      onSelectionChanged: (v) => setState(() => _activeTab = v.first),
                    ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Divider(height: 20),
              if (widget.accountId == 'current-period-earnings')
                Expanded(
                  child: Center(
                    child: Text(
                      'Current Period Profit / Loss is dynamically computed from Revenue minus Expense accounts for the active financial year. Open the Profit & Loss report to inspect individual income and expense ledgers.',
                      textAlign: TextAlign.center,
                      style: AppTypography.body.copyWith(color: AppColors.secondaryText),
                    ),
                  ),
                )
              else if (_activeTab == 'subledger' && isControl)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.subledgerSummary != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: AppColors.primaryBackground,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Wrap(
                            spacing: 24,
                            runSpacing: 8,
                            children: [
                              Text(
                                'GL Control (${widget.accountCode}): ${CurrencyFormatter.formatBHD(_num(widget.subledgerSummary!['glBalance']))}',
                                style: AppTypography.tableHeader,
                              ),
                              Text(
                                'Party Subledger Sum: ${CurrencyFormatter.formatBHD(_num(widget.subledgerSummary!['subledgerTotal']))}',
                                style: AppTypography.tableHeader,
                              ),
                              StatusBadge(
                                label: widget.subledgerSummary!['isReconciled'] == true
                                    ? 'Reconciled'
                                    : 'Diff: ${CurrencyFormatter.formatBHD(_num(widget.subledgerSummary!['difference']))}',
                                variant: widget.subledgerSummary!['isReconciled'] == true
                                    ? BadgeVariant.success
                                    : BadgeVariant.warning,
                              ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: partyLedgers.isEmpty
                            ? Center(
                                child: Text(
                                  'No party subledger accounts loaded. Open Receivables or Payables to inspect party balances.',
                                  style: AppTypography.body.copyWith(color: AppColors.secondaryText),
                                ),
                              )
                            : ListView.separated(
                                itemCount: partyLedgers.length,
                                separatorBuilder: (_, _) => const Divider(height: 1),
                                itemBuilder: (_, idx) {
                                  final party = partyLedgers[idx];
                                  final bal = widget.accountCode == '1200'
                                      ? party.receivableBalance
                                      : party.payableBalance;
                                  return ListTile(
                                    dense: true,
                                    title: Text(party.name, style: AppTypography.tableHeader),
                                    subtitle: Text(
                                      widget.accountCode == '1200'
                                          ? (party.customerLedgerCode ?? 'AR Subledger')
                                          : (party.supplierLedgerCode ?? 'AP Subledger'),
                                      style: AppTypography.metadata,
                                    ),
                                    trailing: Text(
                                      CurrencyFormatter.formatBHD(bal),
                                      style: AppTypography.tableHeader,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                )
              else if (_loading)
                const Expanded(child: Center(child: CircularProgressIndicator()))
              else if (_error != null)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, style: AppTypography.body.copyWith(color: AppColors.danger)),
                        const SizedBox(height: 10),
                        OutlinedButton(onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              else ...[
                _buildSummaryStrip(),
                const SizedBox(height: 12),
                Expanded(child: _buildMovementsList()),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryStrip() {
    final rep = _report!;
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [
        _kpiChip('Opening', _num(rep['openingBalance'])),
        _kpiChip('Period Debits', _num(rep['periodDebits'])),
        _kpiChip('Period Credits', _num(rep['periodCredits'])),
        _kpiChip('Closing', _num(rep['closingBalance']), highlight: true),
      ],
    );
  }

  Widget _kpiChip(String label, double value, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: highlight ? AppColors.primaryAccent.withValues(alpha: 0.08) : AppColors.primaryBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: highlight ? AppColors.primaryAccent.withValues(alpha: 0.3) : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTypography.metadata),
          const SizedBox(height: 2),
          Text(
            CurrencyFormatter.formatBHD(value),
            style: AppTypography.tableHeader.copyWith(
              color: highlight ? AppColors.primaryAccent : AppColors.primaryText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMovementsList() {
    final movements = (_report?['movements'] as List?) ?? [];
    if (movements.isEmpty) {
      return Center(
        child: Text(
          'No posted journal movements in this period.',
          style: AppTypography.body.copyWith(color: AppColors.secondaryText),
        ),
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.primaryBackground,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: const [
              SizedBox(width: 92, child: Text('Date', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
              SizedBox(width: 110, child: Text('Entry #', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
              Expanded(child: Text('Description', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
              SizedBox(width: 96, child: Text('Debit', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
              SizedBox(width: 96, child: Text('Credit', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
              SizedBox(width: 108, child: Text('Balance', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: ListView.separated(
            itemCount: movements.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, idx) {
              final m = movements[idx] as Map<String, dynamic>;
              final d = _num(m['debit']);
              final c = _num(m['credit']);
              final bal = _num(m['runningBalance']);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    SizedBox(width: 92, child: Text(m['transactionDate']?.toString() ?? '', style: AppTypography.metadata)),
                    SizedBox(
                      width: 110,
                      child: Text(
                        m['entryNumber']?.toString() ?? '',
                        style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        m['description']?.toString() ?? '',
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.body,
                      ),
                    ),
                    SizedBox(
                      width: 96,
                      child: Text(
                        d > 0 ? CurrencyFormatter.formatBHD(d, includeSymbol: false) : '-',
                        textAlign: TextAlign.right,
                        style: AppTypography.body,
                      ),
                    ),
                    SizedBox(
                      width: 96,
                      child: Text(
                        c > 0 ? CurrencyFormatter.formatBHD(c, includeSymbol: false) : '-',
                        textAlign: TextAlign.right,
                        style: AppTypography.body,
                      ),
                    ),
                    SizedBox(
                      width: 108,
                      child: Text(
                        CurrencyFormatter.formatBHD(bal, includeSymbol: false),
                        textAlign: TextAlign.right,
                        style: AppTypography.tableHeader,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
