import 'package:flutter/material.dart';
import '../../core/config/platform_helper.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/bahrain_bank_presets.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/receipt_pdf_helper.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_badge.dart';

/// Phase 5: Bank Reconciliation Workbench integrated into Banking & Liquid Funds.
/// Supports CSV/OFX bank statement upload, 1-to-1 auto-matching against GL account `1020`,
/// manual pairing/unmatching, audit-grade BHD 0.000 completion locks, and A4 PDF reports.
class BankReconciliationTab extends StatefulWidget {
  final List<AccountModel> liquidAccounts;

  const BankReconciliationTab({super.key, required this.liquidAccounts});

  @override
  State<BankReconciliationTab> createState() => _BankReconciliationTabState();
}

class _BankReconciliationTabState extends State<BankReconciliationTab> {
  BankReconciliationModel? _activeDetail;
  List<UnmatchedBookLineModel> _unmatchedBook = [];
  String? _selectedStatementLineId;
  bool _busy = false;
  String? _statusMessage;
  String _searchQuery = '';
  DateTimeRange? _dateRange;

  Future<void> _openSession(String id) async {
    setState(() {
      _busy = true;
      _selectedStatementLineId = null;
      _statusMessage = null;
    });
    final store = ApexScope.of(context).apexStore;
    final res = await store.getBankReconciliationDetail(id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
      } else {
        _statusMessage = res.message;
      }
    });
  }

  Future<void> _openNewReconciliationModal() async {
    final store = ApexScope.of(context).apexStore;
    final accounts = widget.liquidAccounts.where((a) => a.isActive).toList();
    final defaultBank = accounts.firstWhere(
      (a) => a.code == '1020',
      orElse: () => accounts.isNotEmpty
          ? accounts.first
          : AccountModel(code: '1020', name: 'Bank', category: 'Asset', normalBalance: 'Debit', currentBalance: 0),
    );

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _NewReconciliationDialog(
        accounts: accounts.isNotEmpty ? accounts : [defaultBank],
        initialAccount: defaultBank,
      ),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    final res = await store.createBankReconciliation(result);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
        _selectedStatementLineId = null;
      }
      _statusMessage = res.message;
    });
    _showFeedback(res.success, res.message);
  }

  Future<void> _openImportStatementModal() async {
    final rec = _activeDetail;
    if (rec == null || rec.isCompleted) return;

    final rawRes = await showDialog<({String rawStatement, String format, bool autoMatch})>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const _ImportStatementDialog(),
    );
    if (rawRes == null || !mounted) return;

    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.importBankStatement(rec.id, {
      'rawStatement': rawRes.rawStatement,
      'format': rawRes.format,
      'autoMatch': rawRes.autoMatch,
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
      }
    });
    _showFeedback(res.success, res.message);
  }

  Future<void> _runAutoMatch() async {
    final rec = _activeDetail;
    if (rec == null || rec.isCompleted) return;
    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.autoMatchReconciliation(rec.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
      }
    });
    _showFeedback(res.success, res.message);
  }

  Future<void> _pairSelectedLine(String statementLineId, String? journalLineId) async {
    final rec = _activeDetail;
    if (rec == null || rec.isCompleted) return;
    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.matchReconciliationLine(rec.id, statementLineId, journalLineId);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
        _selectedStatementLineId = null;
      }
    });
    _showFeedback(res.success, res.message);
  }

  Future<void> _openPostAndMatchDialog(BankReconciliationLineModel line) async {
    final rec = _activeDetail;
    if (rec == null || rec.isCompleted || line.isMatched) return;
    final store = ApexScope.of(context).apexStore;
    final suggested = store.suggestRuleForDescription(line.description ?? line.reference ?? '');

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _PostAndMatchLineDialog(
        line: line,
        accounts: store.chartOfAccounts.where((a) => a.isActive).toList(),
        suggestedRule: suggested,
      ),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    final res = await store.postBankLineAndMatch(
      reconciliationId: rec.id,
      lineId: line.id,
      accountCode: result['accountCode'] as String,
      categoryName: result['categoryName'] as String?,
      description: result['description'] as String?,
      hasVat: result['hasVat'] == true,
      createExpenseRecord: result['createExpenseRecord'] != false,
      saveRuleKeyword: result['saveRuleKeyword'] as String?,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
        _selectedStatementLineId = null;
      }
    });
    _showFeedback(res.success, res.message);
  }

  Future<void> _completeActive() async {
    final rec = _activeDetail;
    if (rec == null || rec.isCompleted) return;
    setState(() => _busy = true);
    final res = await ApexScope.of(context).apexStore.completeBankReconciliation(rec.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.success && res.reconciliation != null) {
        _activeDetail = res.reconciliation;
        _unmatchedBook = res.unmatchedBookLines;
        _selectedStatementLineId = null;
      }
    });
    _showFeedback(res.success, res.message);
  }

  Future<void> _exportPdf() async {
    final rec = _activeDetail;
    if (rec == null) return;
    final store = ApexScope.of(context).apexStore;
    final company = ApexScope.of(context).authService.currentCompany;
    final pdfBytes = ReceiptPdfHelper.buildReconciliationPdf(
      companyName: company?.name ?? 'Apex Enterprise W.L.L.',
      crNumber: company?.crNumber,
      reconciliation: rec,
    );
    final dir = await store.ensureDefaultReceiptsFolder();
    final path = await PlatformHelper.saveFileToDirectory(
      dir,
      '${rec.reconciliationNumber.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.pdf',
      pdfBytes,
    );
    if (!mounted) return;
    _showFeedback(true, 'Reconciliation PDF saved to $path');
  }

  void _showFeedback(bool ok, String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: ok ? AppColors.success : AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final sessions = store.bankReconciliations;
    final rec = _activeDetail;

    if (rec == null) {
      final q = _searchQuery.trim().toLowerCase();
      final filteredSessions = sessions.where((s) {
        if (!matchesDateRange(s.statementDate, _dateRange)) return false;
        if (q.isEmpty) return true;
        return s.reconciliationNumber.toLowerCase().contains(q) ||
            s.bankAccountCode.toLowerCase().contains(q) ||
            s.bankAccountName.toLowerCase().contains(q) ||
            s.displayStatus.toLowerCase().contains(q);
      }).toList();

      return AppCard(
        title: 'Bank Reconciliation Sessions (${filteredSessions.length})',
        action: Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 220,
              child: TextField(
                onChanged: (val) => setState(() => _searchQuery = val),
                decoration: const InputDecoration(
                  hintText: 'Search ref # or account...',
                  prefixIcon: Icon(Icons.search, size: 17),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
            ),
            DateRangeFilterButton(
              selectedRange: _dateRange,
              onChanged: (range) => setState(() => _dateRange = range),
            ),
            ElevatedButton.icon(
              onPressed: _busy ? null : _openNewReconciliationModal,
              icon: const Icon(Icons.add, size: 17),
              label: const Text('New Reconciliation'),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_statusMessage != null) ...[
              Text(_statusMessage!, style: AppTypography.metadata.copyWith(color: AppColors.danger)),
              const SizedBox(height: 12),
            ],
            if (filteredSessions.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 42),
                child: Column(
                  children: [
                    const Icon(Icons.fact_check_outlined, size: 40, color: AppColors.mutedText),
                    const SizedBox(height: 12),
                    Text(
                      sessions.isEmpty
                          ? 'No bank reconciliation sessions yet.'
                          : 'No reconciliation sessions match your search or date range.',
                      style: AppTypography.bodyMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Import a CSV or OFX bank statement to match statement transactions against Bank Ledger (1020).',
                      style: AppTypography.bodySecondary,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 820),
                  child: Table(
                    columnWidths: const {
                      0: FlexColumnWidth(1.2),
                      1: FlexColumnWidth(1.5),
                      2: FlexColumnWidth(1.1),
                      3: FlexColumnWidth(1.3),
                      4: FlexColumnWidth(1.3),
                      5: FlexColumnWidth(1.1),
                      6: FlexColumnWidth(1.0),
                      7: FlexColumnWidth(0.9),
                    },
                    children: [
                      TableRow(
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppColors.border)),
                        ),
                        children: [
                          for (final h in ['REF #', 'BANK ACCOUNT', 'CUTOFF DATE', 'STATEMENT', 'LEDGER', 'DIFFERENCE', 'STATUS', 'ACTION'])
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(h, style: AppTypography.tableHeader),
                            ),
                        ],
                      ),
                      ...filteredSessions.map((s) {
                        final isBal = s.difference.abs() < 0.001;
                        return TableRow(
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(
                                s.reconciliationNumber,
                                style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w700, color: AppColors.primaryAccent),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text('${s.bankAccountCode} ${s.bankAccountName}', style: AppTypography.bodyMedium),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(s.statementDate.toIso8601String().split('T').first, style: AppTypography.metadata),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(CurrencyFormatter.formatBHD(s.statementBalance), style: AppTypography.financialTableAmount),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(CurrencyFormatter.formatBHD(s.ledgerBalance), style: AppTypography.financialTableAmount),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(
                                CurrencyFormatter.formatBHD(s.difference),
                                style: AppTypography.financialTableAmount.copyWith(
                                  color: isBal ? AppColors.success : AppColors.danger,
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: StatusBadge(
                                label: s.displayStatus,
                                variant: s.isCompleted ? BadgeVariant.success : BadgeVariant.warning,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: TextButton(
                                onPressed: _busy ? null : () => _openSession(s.id),
                                child: Text(s.isCompleted ? 'View' : 'Reconcile'),
                              ),
                            ),
                          ],
                        );
                      }),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final isBalanced = rec.difference.abs() < 0.001;
    final allMatched = rec.lines.every((l) => l.isMatched);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 10,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    _activeDetail = null;
                    _selectedStatementLineId = null;
                  }),
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: const Text('All Sessions'),
                ),
                Text(rec.reconciliationNumber, style: AppTypography.sectionHeading),
                StatusBadge(
                  label: rec.displayStatus,
                  variant: rec.isCompleted ? BadgeVariant.success : BadgeVariant.warning,
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _exportPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                  label: const Text('Audit PDF'),
                ),
                if (!rec.isCompleted) ...[
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _openImportStatementModal,
                    icon: const Icon(Icons.upload_file_outlined, size: 16),
                    label: const Text('Import CSV / OFX'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _runAutoMatch,
                    icon: const Icon(Icons.auto_fix_high_outlined, size: 16),
                    label: const Text('Auto-Match'),
                  ),
                  ElevatedButton.icon(
                    onPressed: (_busy || !isBalanced || !allMatched) ? null : _completeActive,
                    icon: const Icon(Icons.lock_outline, size: 16),
                    label: const Text('Complete & Lock'),
                  ),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: StatCard(
                title: 'Statement Balance',
                amount: rec.statementBalance,
                comparisonPeriod: 'Cutoff ${rec.statementDate.toIso8601String().split('T').first}',
                icon: Icons.description_outlined,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: StatCard(
                title: 'Book GL (${rec.bankAccountCode})',
                amount: rec.ledgerBalance,
                comparisonPeriod: rec.bankAccountName,
                icon: Icons.account_balance_outlined,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: StatCard(
                title: 'Discrepancy',
                amount: rec.difference,
                comparisonPeriod: isBalanced ? 'Balanced (0.000)' : 'Resolve before lock',
                icon: isBalanced ? Icons.check_circle_outline : Icons.warning_amber_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_selectedStatementLineId != null && !rec.isCompleted)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.primaryAccentLight,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.primaryAccent),
            ),
            child: Row(
              children: [
                const Icon(Icons.link, size: 18, color: AppColors.primaryAccent),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Select an Unmatched Bank GL entry on the right with the exact same BHD amount to complete the match.',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.primaryText),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _selectedStatementLineId = null),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: AppCard(
                title: 'Statement Lines (${rec.lines.where((l) => l.isMatched).length}/${rec.lines.length} Matched)',
                child: rec.lines.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text('No statement lines imported yet. Click "Import CSV / OFX".', style: AppTypography.bodySecondary),
                        ),
                      )
                    : Column(
                        children: rec.lines.map((line) {
                          final isSelected = _selectedStatementLineId == line.id;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? AppColors.primaryAccentLight
                                  : (line.isMatched ? AppColors.surfaceSubtle : AppColors.surface),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isSelected ? AppColors.primaryAccent : AppColors.borderSubtle,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  line.isMatched ? Icons.check_circle : Icons.radio_button_unchecked,
                                  size: 18,
                                  color: line.isMatched ? AppColors.success : AppColors.warning,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        line.description ?? line.reference ?? 'Statement Transaction',
                                        style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                                      ),
                                      Text(
                                        '${line.transactionDate.toIso8601String().split('T').first}${line.reference != null ? ' • Ref: ${line.reference}' : ''}${line.matchedEntryNumber != null ? ' • Linked: ${line.matchedEntryNumber}' : ''}',
                                        style: AppTypography.metadata,
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  CurrencyFormatter.formatBHD(line.amount),
                                  style: AppTypography.financialTableAmount.copyWith(
                                    color: line.amount >= 0 ? AppColors.success : AppColors.danger,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (!rec.isCompleted) ...[
                                  const SizedBox(width: 8),
                                  if (line.isMatched)
                                    TextButton(
                                      onPressed: _busy ? null : () => _pairSelectedLine(line.id, null),
                                      child: const Text('Unmatch'),
                                    )
                                  else ...[
                                    OutlinedButton(
                                      onPressed: _busy ? null : () => _openPostAndMatchDialog(line),
                                      child: const Text('Post & Match'),
                                    ),
                                    const SizedBox(width: 6),
                                    OutlinedButton(
                                      onPressed: _busy
                                          ? null
                                          : () => setState(() => _selectedStatementLineId = isSelected ? null : line.id),
                                      child: Text(isSelected ? 'Selected' : 'Pair'),
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          );
                        }).toList(),
                      ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 2,
              child: AppCard(
                title: 'Unmatched GL (${rec.bankAccountCode}) (${_unmatchedBook.length})',
                child: _unmatchedBook.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            rec.isCompleted ? 'All entries reconciled & locked.' : 'No unmatched Bank GL lines up to cutoff date.',
                            style: AppTypography.bodySecondary,
                          ),
                        ),
                      )
                    : Column(
                        children: _unmatchedBook.map((jl) {
                          final canPair = _selectedStatementLineId != null && !rec.isCompleted && !_busy;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(jl.entryNumber, style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w700, color: AppColors.primaryAccent)),
                                      Text(jl.description, style: AppTypography.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                                      Text(jl.transactionDate.toIso8601String().split('T').first, style: AppTypography.metadata),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      CurrencyFormatter.formatBHD(jl.signedAmount),
                                      style: AppTypography.financialTableAmount.copyWith(
                                        color: jl.signedAmount >= 0 ? AppColors.success : AppColors.danger,
                                      ),
                                    ),
                                    if (canPair)
                                      TextButton(
                                        onPressed: () => _pairSelectedLine(_selectedStatementLineId!, jl.id),
                                        child: const Text('Match'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _NewReconciliationDialog extends StatefulWidget {
  final List<AccountModel> accounts;
  final AccountModel initialAccount;

  const _NewReconciliationDialog({required this.accounts, required this.initialAccount});

  @override
  State<_NewReconciliationDialog> createState() => _NewReconciliationDialogState();
}

class _NewReconciliationDialogState extends State<_NewReconciliationDialog> {
  late String _accountId;
  final _dateCtrl = TextEditingController(text: DateTime.now().toIso8601String().split('T').first);
  late final TextEditingController _balanceCtrl;
  final _csvCtrl = TextEditingController();
  String _format = 'AUTO';
  String _bankPreset = 'AUTO';
  String? _loadedFileName;
  bool _autoMatch = true;

  @override
  void initState() {
    super.initState();
    _accountId = widget.initialAccount.id;
    _balanceCtrl = TextEditingController(text: widget.initialAccount.currentBalance.toStringAsFixed(3));
  }

  Future<void> _pickFile() async {
    final picked = await PlatformHelper.pickSpreadsheetFile();
    if (picked == null || !mounted) return;
    final normalized = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(
      picked.csvOrTextContent,
      preset: _bankPreset,
    );
    final lowerName = picked.fileName.toLowerCase();
    setState(() {
      _csvCtrl.text = normalized;
      _loadedFileName = picked.fileName;
      if (lowerName.endsWith('.ofx') || lowerName.endsWith('.qfx')) {
        _format = 'OFX';
      } else {
        _format = 'CSV';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 560,
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Start Bank Reconciliation', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ],
              ),
              const Divider(height: 18, color: AppColors.border),
              DropdownButtonFormField<String>(
                initialValue: _accountId.isNotEmpty ? _accountId : null,
                decoration: const InputDecoration(labelText: 'Bank / Liquid Account *'),
                items: widget.accounts
                    .where((a) => a.id.isNotEmpty)
                    .map((a) => DropdownMenuItem(value: a.id, child: Text('${a.code} — ${a.name} (${CurrencyFormatter.formatBHD(a.currentBalance)})')))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _accountId = v);
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dateCtrl,
                      decoration: const InputDecoration(labelText: 'Statement Cutoff Date (YYYY-MM-DD) *'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _balanceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                      decoration: const InputDecoration(labelText: 'Statement Ending Balance (BHD) *'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _format,
                      decoration: const InputDecoration(labelText: 'Statement Format'),
                      items: const [
                        DropdownMenuItem(value: 'AUTO', child: Text('Auto-Detect (CSV or OFX/QFX)')),
                        DropdownMenuItem(value: 'CSV', child: Text('CSV (Date, Reference, Description, Amount)')),
                        DropdownMenuItem(value: 'OFX', child: Text('OFX / QFX Bank Statement')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _format = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _bankPreset,
                      decoration: const InputDecoration(labelText: 'Bahrain Bank Preset'),
                      items: BahrainBankPresetHelper.presetIds
                          .map((id) => DropdownMenuItem(value: id, child: Text(BahrainBankPresetHelper.labelFor(id))))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _bankPreset = v;
                            if (_csvCtrl.text.trim().isNotEmpty) {
                              _csvCtrl.text = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(
                                _csvCtrl.text,
                                preset: v,
                              );
                            }
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickFile,
                    icon: const Icon(Icons.upload_file_outlined, size: 17),
                    label: Text(_loadedFileName != null ? 'Loaded: $_loadedFileName' : 'Pick CSV / XLSX / OFX File'),
                  ),
                  const SizedBox(width: 8),
                  if (_csvCtrl.text.trim().isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        _csvCtrl.text = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(
                          _csvCtrl.text,
                          preset: _bankPreset,
                        );
                      }),
                      child: const Text('Normalize Bahrain Columns'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _csvCtrl,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Paste or Load Statement (Optional — max 1,000 rows)',
                  hintText: 'Date,Reference,Description,Amount\n2026-11-25,REF-101,Cash Deposit,500.000',
                  alignLabelWithHint: true,
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _autoMatch,
                onChanged: (v) => setState(() => _autoMatch = v ?? true),
                title: const Text('Run exact-amount GL auto-matching upon import', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: () {
                      final bal = double.tryParse(_balanceCtrl.text.trim());
                      if (bal == null) return;
                      final rawText = _csvCtrl.text.trim();
                      final normalized = rawText.isEmpty
                          ? ''
                          : BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(rawText, preset: _bankPreset);
                      Navigator.pop(context, {
                        if (_accountId.isNotEmpty) 'bankAccountId': _accountId,
                        'statementDate': _dateCtrl.text.trim(),
                        'statementBalance': bal,
                        'format': _format,
                        if (normalized.isNotEmpty) 'rawStatement': normalized,
                        'autoMatch': _autoMatch,
                      });
                    },
                    child: const Text('Start Session'),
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

class _ImportStatementDialog extends StatefulWidget {
  const _ImportStatementDialog();

  @override
  State<_ImportStatementDialog> createState() => _ImportStatementDialogState();
}

class _ImportStatementDialogState extends State<_ImportStatementDialog> {
  final _ctrl = TextEditingController();
  String _format = 'AUTO';
  String _bankPreset = 'AUTO';
  String? _loadedFileName;
  bool _autoMatch = true;

  Future<void> _pickFile() async {
    final picked = await PlatformHelper.pickSpreadsheetFile();
    if (picked == null || !mounted) return;
    final normalized = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(
      picked.csvOrTextContent,
      preset: _bankPreset,
    );
    final lowerName = picked.fileName.toLowerCase();
    setState(() {
      _ctrl.text = normalized;
      _loadedFileName = picked.fileName;
      if (lowerName.endsWith('.ofx') || lowerName.endsWith('.qfx')) {
        _format = 'OFX';
      } else {
        _format = 'CSV';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 580,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Import CSV / Excel / OFX Statement Lines', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const Divider(height: 18, color: AppColors.border),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _format,
                    decoration: const InputDecoration(labelText: 'Format'),
                    items: const [
                      DropdownMenuItem(value: 'AUTO', child: Text('Auto-Detect (CSV / OFX)')),
                      DropdownMenuItem(value: 'CSV', child: Text('CSV')),
                      DropdownMenuItem(value: 'OFX', child: Text('OFX / QFX')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _format = v);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _bankPreset,
                    decoration: const InputDecoration(labelText: 'Bahrain Bank Preset'),
                    items: BahrainBankPresetHelper.presetIds
                        .map((id) => DropdownMenuItem(value: id, child: Text(BahrainBankPresetHelper.labelFor(id))))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _bankPreset = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _pickFile,
                icon: const Icon(Icons.upload_file_outlined, size: 17),
                label: Text(_loadedFileName != null ? 'Loaded: $_loadedFileName' : 'Pick CSV / XLSX / OFX File'),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _ctrl,
              maxLines: 7,
              decoration: const InputDecoration(
                labelText: 'Statement Content (max 1,000 rows)',
                hintText: 'Date,Reference,Description,Amount\n2026-11-25,REF-101,Deposit,250.000',
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _autoMatch,
              onChanged: (v) => setState(() => _autoMatch = v ?? true),
              title: const Text('Auto-match against Bank GL after import', style: TextStyle(fontSize: 13)),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: () {
                    final rawText = _ctrl.text.trim();
                    if (rawText.isEmpty) return;
                    final normalized = BahrainBankPresetHelper.normalizeStatementToCanonicalCsv(
                      rawText,
                      preset: _bankPreset,
                    );
                    Navigator.pop(context, (rawStatement: normalized, format: _format, autoMatch: _autoMatch));
                  },
                  child: const Text('Import Lines'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PostAndMatchLineDialog extends StatefulWidget {
  final BankReconciliationLineModel line;
  final List<AccountModel> accounts;
  final CategorizationRuleModel? suggestedRule;

  const _PostAndMatchLineDialog({
    required this.line,
    required this.accounts,
    this.suggestedRule,
  });

  @override
  State<_PostAndMatchLineDialog> createState() => _PostAndMatchLineDialogState();
}

class _PostAndMatchLineDialogState extends State<_PostAndMatchLineDialog> {
  late String _accountCode;
  late final TextEditingController _categoryCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _keywordCtrl;
  bool _hasVat = false;
  late bool _createExpense;
  bool _saveRule = false;

  @override
  void initState() {
    super.initState();
    final isOutflow = widget.line.amount < 0;
    _createExpense = isOutflow;

    final preferredDefault = widget.suggestedRule?.accountCode ?? (isOutflow ? '6090' : '4010');
    final availableCodes = widget.accounts.map((a) => a.code).toSet();
    _accountCode = availableCodes.contains(preferredDefault)
        ? preferredDefault
        : (widget.accounts.isNotEmpty ? widget.accounts.first.code : '6090');

    final matchedAcc = widget.accounts.where((a) => a.code == _accountCode).firstOrNull;
    _categoryCtrl = TextEditingController(
      text: widget.suggestedRule?.categoryName ?? matchedAcc?.name ?? 'Operating Expense',
    );
    _descCtrl = TextEditingController(text: widget.line.description ?? widget.line.reference ?? 'Bank transaction');
    final firstWord = (widget.line.description ?? '').trim().split(RegExp(r'\s+')).first;
    _keywordCtrl = TextEditingController(
      text: widget.suggestedRule?.keyword ?? (firstWord.length >= 2 ? firstWord.toUpperCase() : ''),
    );
    _hasVat = widget.suggestedRule != null ? widget.suggestedRule!.vatRate > 0 : false;
  }

  @override
  void dispose() {
    _categoryCtrl.dispose();
    _descCtrl.dispose();
    _keywordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isOutflow = widget.line.amount < 0;
    final absAmt = widget.line.amount.abs();

    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Container(
        width: 520,
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Categorize, Post & Match Bank Line', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ],
              ),
              const Divider(height: 16, color: AppColors.border),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.primaryBackground,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      isOutflow ? 'Bank Outflow (DR Expense / Asset)' : 'Bank Inflow (CR Revenue / Liability)',
                      style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      CurrencyFormatter.formatBHD(absAmt),
                      style: AppTypography.financialTableAmount.copyWith(
                        fontWeight: FontWeight.bold,
                        color: isOutflow ? AppColors.danger : AppColors.success,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.suggestedRule != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Matched saved keyword rule "${widget.suggestedRule!.keyword}" -> ${widget.suggestedRule!.accountCode} (${widget.suggestedRule!.categoryName})',
                  style: const TextStyle(fontSize: 12, color: AppColors.primaryAccent, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: widget.accounts.any((a) => a.code == _accountCode) ? _accountCode : null,
                decoration: const InputDecoration(labelText: 'Offset GL Account *'),
                items: widget.accounts
                    .map((a) => DropdownMenuItem(value: a.code, child: Text('${a.code} — ${a.name} (${a.category})')))
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    final acc = widget.accounts.firstWhere((a) => a.code == v);
                    setState(() {
                      _accountCode = v;
                      _categoryCtrl.text = acc.name;
                    });
                  }
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _categoryCtrl,
                decoration: const InputDecoration(labelText: 'Expense / Category Label'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                decoration: const InputDecoration(labelText: 'Journal & Ledger Description'),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _hasVat,
                onChanged: (v) => setState(() => _hasVat = v ?? false),
                title: const Text('Split 10% Bahrain VAT automatically (GL 2110)', style: TextStyle(fontSize: 13)),
              ),
              if (isOutflow)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _createExpense,
                  onChanged: (v) => setState(() => _createExpense = v ?? true),
                  title: const Text('Also create Expense ledger record', style: TextStyle(fontSize: 13)),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _saveRule,
                onChanged: (v) => setState(() => _saveRule = v ?? false),
                title: const Text('Save merchant keyword rule for future statements', style: TextStyle(fontSize: 13)),
              ),
              if (_saveRule)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _keywordCtrl,
                    decoration: const InputDecoration(labelText: 'Keyword (e.g. BATELCO, EWA, TALABAT)'),
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(context, {
                        'accountCode': _accountCode,
                        'categoryName': _categoryCtrl.text.trim(),
                        'description': _descCtrl.text.trim(),
                        'hasVat': _hasVat,
                        'createExpenseRecord': _createExpense,
                        if (_saveRule && _keywordCtrl.text.trim().length >= 2)
                          'saveRuleKeyword': _keywordCtrl.text.trim(),
                      });
                    },
                    icon: const Icon(Icons.check_circle_outline, size: 17),
                    label: const Text('Post Journal & Match'),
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
