import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/date_range_filter_button.dart';
import '../../core/widgets/status_badge.dart';
import '../../core/sync/data_refresh_notifier.dart';
import '../../widgets/journal_entry_detail_modal.dart';

/// Journal Entries Screen adhering to updated V1.1 specifications.
/// Supports manual double-entry posting, inline editing with audit snapshots,
/// IFRS reversal, and permission-gated revision history.
class JournalEntriesScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const JournalEntriesScreen({super.key, this.onNavigate});

  @override
  State<JournalEntriesScreen> createState() => _JournalEntriesScreenState();
}

class _JournalEntriesScreenState extends State<JournalEntriesScreen> {
  String _searchQuery = '';
  String _selectedStatus = 'All';
  String _dateFilter = 'ALL';
  DateTimeRange? _customDateRange;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    dataRefreshNotifier.addListener(_onDomainRefreshed);
  }

  @override
  void dispose() {
    dataRefreshNotifier.removeListener(_onDomainRefreshed);
    super.dispose();
  }

  void _onDomainRefreshed() {
    if (mounted) setState(() {});
  }

  bool get canViewAudit =>
      ApexScope.of(context).authService.hasPermission('accounting.audit.view');

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await ApexScope.of(context).apexStore.loadAccounting();
    if (mounted) setState(() => _refreshing = false);
  }

  void _openCreateManualDialog() {
    final store = ApexScope.of(context).apexStore;
    final activeAccounts = store.chartOfAccounts.where((a) => a.isActive).toList();
    if (activeAccounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('At least 2 active accounts are required to post a journal entry.')),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreateManualJournalModal(
        accounts: activeAccounts,
        onPost: (description, lines) async {
          final res = await store.postManualJournal({
            'description': description,
            'lines': lines
                .map((l) => {
                      'accountCode': l.accountCode,
                      'debit': l.debit,
                      'credit': l.credit,
                      if (l.description.isNotEmpty) 'description': l.description,
                    })
                .toList(),
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success ? 'Manual journal entry posted to ledger.' : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
            ),
          );
        },
      ),
    );
  }

  void _openEditDialog(JournalEntryModel entry) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _EditJournalEntryModal(
        entry: entry,
        onSaved: (description, reasonNote, lines) async {
          final res = await store.editJournal(entry.id, {
            'description': description,
            'reasonNote': reasonNote,
            'lines': lines
                .map((l) => {
                      'accountCode': l.accountCode,
                      'debit': l.debit,
                      'credit': l.credit,
                      if (l.description.isNotEmpty) 'description': l.description,
                    })
                .toList(),
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success
                  ? 'Updated ${entry.referenceNumber} with audit revision.'
                  : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
            ),
          );
        },
      ),
    );
  }

  void _openReverseDialog(JournalEntryModel entry) {
    final store = ApexScope.of(context).apexStore;
    final reasonCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reverse ${entry.referenceNumber}?'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'IFRS Reversal posts a permanent compensating journal entry with debits and credits swapped.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reversal Reason *',
                  hintText: 'e.g. Entered duplicate invoice / wrong period',
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () async {
              final reason = reasonCtrl.text.trim();
              if (reason.length < 3) return;
              Navigator.pop(ctx);
              final res = await store.reverseJournal(entry.id, reason);
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(res.success
                      ? 'Reversal posted for ${entry.referenceNumber}.'
                      : res.message),
                  backgroundColor: res.success ? AppColors.success : AppColors.danger,
                ),
              );
            },
            child: const Text('Confirm Reversal'),
          ),
        ],
      ),
    );
  }

  void _openAuditHistoryDialog(JournalEntryModel entry) {
    if (!canViewAudit) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: const [
              Icon(Icons.lock_outline, color: AppColors.danger),
              SizedBox(width: 8),
              Text('Access Restricted'),
            ],
          ),
          content: Text(
            'Your active role does not possess the "accounting.audit.view" permission required to view journal edit audit histories.',
            style: AppTypography.body,
          ),
          actions: [
            ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Understand')),
          ],
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        backgroundColor: AppColors.surface,
        child: Container(
          width: 520,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.history_edu, color: AppColors.primaryAccent),
                      const SizedBox(width: 8),
                      Text('Edit Audit History - ${entry.referenceNumber}', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const Divider(height: 20, color: AppColors.border),
              if (entry.editHistory.isEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Column(
                      children: [
                        const Icon(Icons.check_circle_outline, size: 36, color: AppColors.success),
                        const SizedBox(height: 8),
                        Text('Original Unmodified Entry', style: AppTypography.cardHeading),
                        const SizedBox(height: 4),
                        Text(
                          'Posted by ${entry.createdBy} on ${entry.date.year}-${entry.date.month.toString().padLeft(2, '0')}-${entry.date.day.toString().padLeft(2, '0')}. No subsequent revisions.',
                          style: AppTypography.metadata,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                Text('Revision log (newest first):', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                SizedBox(
                  height: 260,
                  child: ListView.separated(
                    itemCount: entry.editHistory.length,
                    separatorBuilder: (_, _) => const Divider(height: 16, color: AppColors.borderSubtle),
                    itemBuilder: (context, idx) {
                      final edit = entry.editHistory[idx];
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(color: AppColors.primaryAccentLight, borderRadius: BorderRadius.circular(6)),
                            child: const Icon(Icons.edit, size: 16, color: AppColors.primaryAccent),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(edit.editedBy, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                                    Text(
                                      '${edit.timestamp.year}-${edit.timestamp.month.toString().padLeft(2, '0')}-${edit.timestamp.day.toString().padLeft(2, '0')} ${edit.timestamp.hour.toString().padLeft(2, '0')}:${edit.timestamp.minute.toString().padLeft(2, '0')}',
                                      style: AppTypography.metadata,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text('Reason: ${edit.note}', style: AppTypography.bodySecondary),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ApexScope.of(context).apexStore;
    final auth = ApexScope.of(context).authService;
    final canPost = auth.hasPermission('accounting.journal.post');
    final canEdit = auth.hasPermission('accounting.journal.edit');
    final canReverse = auth.hasPermission('accounting.journal.reverse');

    final now = DateTime.now();
    DateTime? filterStart;
    DateTime? filterEnd;
    if (_dateFilter == 'TODAY') {
      filterStart = DateTime(now.year, now.month, now.day);
      filterEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    } else if (_dateFilter == 'THIS_MONTH') {
      filterStart = DateTime(now.year, now.month, 1);
      filterEnd = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
    } else if (_dateFilter == 'THIS_YEAR') {
      filterStart = DateTime(now.year, 1, 1);
      filterEnd = DateTime(now.year, 12, 31, 23, 59, 59);
    }

    final filteredEntries = store.journalEntries.where((je) {
      final matchesSearch = je.referenceNumber.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          je.description.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          je.sourceTransaction.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesStatus = _selectedStatus == 'All' ||
          je.status.toLowerCase() == _selectedStatus.toLowerCase();
      if (_customDateRange != null) {
        if (!matchesDateRange(je.date, _customDateRange)) return false;
      } else {
        if (filterStart != null && je.date.isBefore(filterStart)) return false;
        if (filterEnd != null && je.date.isAfter(filterEnd)) return false;
      }
      return matchesSearch && matchesStatus;
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Journal Entries & Ledgers', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Double-entry posted transactions backed by PostgreSQL immutable ledger & audit tracking.', style: AppTypography.bodySecondary),
                ],
              ),
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.shield_outlined, size: 16, color: AppColors.primaryAccent),
                        const SizedBox(width: 6),
                        Text(
                          canViewAudit ? 'Audit Access: Enabled' : 'Audit Access: Restricted',
                          style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _refreshing ? null : _refresh,
                    icon: _refreshing
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 16),
                    label: Text(_refreshing ? 'Refreshing...' : 'Refresh'),
                  ),
                  if (canPost)
                    ElevatedButton.icon(
                      onPressed: _openCreateManualDialog,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('New Journal Entry'),
                    ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),

          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        onChanged: (val) => setState(() => _searchQuery = val),
                        decoration: const InputDecoration(
                          hintText: 'Search journal entries by reference number, source, or description...',
                          prefixIcon: Icon(Icons.search, size: 20, color: AppColors.secondaryText),
                          contentPadding: EdgeInsets.symmetric(vertical: 10),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    DateRangeFilterButton(
                      selectedRange: _customDateRange,
                      onChanged: (range) => setState(() => _customDateRange = range),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(color: AppColors.surfaceSubtle, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedStatus,
                          style: AppTypography.bodyMedium,
                          items: ['All', 'Posted', 'Reversed']
                              .map((s) => DropdownMenuItem(value: s, child: Text('Status: $s')))
                              .toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _selectedStatus = val);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text('Date Filter: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11)),
                    const SizedBox(width: 6),
                    _buildDateChip('ALL', 'All Time'),
                    const SizedBox(width: 6),
                    _buildDateChip('TODAY', 'Today'),
                    const SizedBox(width: 6),
                    _buildDateChip('THIS_MONTH', 'This Month'),
                    const SizedBox(width: 6),
                    _buildDateChip('THIS_YEAR', 'This Year'),
                    const Spacer(),
                    Text('${filteredEntries.length} entry/entries found', style: AppTypography.metadata),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          if (filteredEntries.isEmpty)
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 42),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.edit_note_outlined, size: 40, color: AppColors.mutedText),
                    const SizedBox(height: 10),
                    Text('No journal entries match this view.', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text('Sales, purchases, expenses, stock movements, and manual entries appear here automatically.', style: AppTypography.metadata),
                  ],
                ),
              ),
            )
          else
            ...filteredEntries.map((je) {
              final totalDebit = je.lines.fold(0.0, (sum, l) => sum + l.debit);
              final totalCredit = je.lines.fold(0.0, (sum, l) => sum + l.credit);
              final isReversed = je.status.toLowerCase() == 'reversed';

              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: AppCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          Wrap(
                            spacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              InkWell(
                                onTap: () => JournalEntryDetailModal.show(
                                  context,
                                  entry: je,
                                  onOpenInvoice: (inv) => widget.onNavigate?.call('invoices'),
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(color: AppColors.primaryAccentLight, borderRadius: BorderRadius.circular(4)),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.receipt_long, size: 13, color: AppColors.primaryAccent),
                                      const SizedBox(width: 4),
                                      Text(je.referenceNumber, style: AppTypography.sectionHeading.copyWith(color: AppColors.primaryAccent, fontSize: 13, decoration: TextDecoration.underline)),
                                    ],
                                  ),
                                ),
                              ),
                              StatusBadge(
                                label: je.status,
                                variant: isReversed ? BadgeVariant.neutral : BadgeVariant.success,
                              ),
                              Text('${je.date.year}-${je.date.month.toString().padLeft(2, '0')}-${je.date.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                              Text('• Source: ${je.sourceTransaction}', style: AppTypography.metadata),
                              Text('• Created By: ${je.createdBy}', style: AppTypography.metadata),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton.icon(
                                onPressed: () => _openAuditHistoryDialog(je),
                                icon: Icon(Icons.history, size: 16, color: je.editHistory.isNotEmpty ? AppColors.primaryAccent : AppColors.secondaryText),
                                label: Text(
                                  je.editHistory.isNotEmpty ? 'Audited (${je.editHistory.length} edits)' : 'Audit History',
                                  style: AppTypography.metadata.copyWith(
                                    color: je.editHistory.isNotEmpty ? AppColors.primaryAccent : AppColors.secondaryText,
                                    fontWeight: je.editHistory.isNotEmpty ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                              ),
                              if (!isReversed && canEdit)
                                OutlinedButton.icon(
                                  onPressed: () => _openEditDialog(je),
                                  icon: const Icon(Icons.edit_note, size: 16),
                                  label: const Text('Edit'),
                                ),
                              if (!isReversed && canReverse)
                                OutlinedButton.icon(
                                  onPressed: () => _openReverseDialog(je),
                                  icon: const Icon(Icons.undo, size: 16, color: AppColors.danger),
                                  label: const Text('Reverse', style: TextStyle(color: AppColors.danger)),
                                ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(je.description, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 12),
                      Container(
                        decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(6)),
                        child: Table(
                          columnWidths: const {
                            0: FlexColumnWidth(1.4),
                            1: FlexColumnWidth(4.5),
                            2: FlexColumnWidth(2),
                            3: FlexColumnWidth(2),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(color: AppColors.surfaceSubtle, border: Border(bottom: BorderSide(color: AppColors.border))),
                              children: [
                                Padding(padding: const EdgeInsets.all(8), child: Text('ACCOUNT', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('DESCRIPTION', style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('DEBIT (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                                Padding(padding: const EdgeInsets.all(8), child: Text('CREDIT (BHD)', textAlign: TextAlign.right, style: AppTypography.tableHeader)),
                              ],
                            ),
                            ...je.lines.map((l) {
                              return TableRow(
                                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.borderSubtle))),
                                children: [
                                  Padding(padding: const EdgeInsets.all(8), child: Text(l.accountCode, style: AppTypography.metadata.copyWith(fontWeight: FontWeight.bold))),
                                  Padding(padding: const EdgeInsets.all(8), child: Text(l.accountName, style: AppTypography.bodyMedium)),
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(l.debit > 0 ? CurrencyFormatter.formatBHD(l.debit, includeSymbol: false) : '—', textAlign: TextAlign.right, style: AppTypography.financialTableAmount),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(l.credit > 0 ? CurrencyFormatter.formatBHD(l.credit, includeSymbol: false) : '—', textAlign: TextAlign.right, style: AppTypography.financialTableAmount),
                                  ),
                                ],
                              );
                            }),
                            TableRow(
                              decoration: const BoxDecoration(color: AppColors.surfaceSubtle),
                              children: [
                                const Padding(padding: EdgeInsets.all(8), child: Text('')),
                                Padding(padding: const EdgeInsets.all(8), child: Text('Balanced Total', style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.bold))),
                                Padding(padding: const EdgeInsets.all(8), child: Text(CurrencyFormatter.formatBHD(totalDebit), textAlign: TextAlign.right, style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold))),
                                Padding(padding: const EdgeInsets.all(8), child: Text(CurrencyFormatter.formatBHD(totalCredit), textAlign: TextAlign.right, style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold))),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildDateChip(String key, String label) {
    final active = _dateFilter == key;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 10, color: active ? Colors.white : AppColors.primaryText)),
      selected: active,
      selectedColor: AppColors.primaryAccent,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      onSelected: (selected) {
        if (selected) {
          setState(() => _dateFilter = key);
        }
      },
    );
  }
}

class _CreateManualJournalModal extends StatefulWidget {
  final List<AccountModel> accounts;
  final Future<void> Function(String description, List<JournalLineModel> lines) onPost;

  const _CreateManualJournalModal({required this.accounts, required this.onPost});

  @override
  State<_CreateManualJournalModal> createState() => _CreateManualJournalModalState();
}

class _CreateManualJournalModalState extends State<_CreateManualJournalModal> {
  final _descCtrl = TextEditingController();
  late List<JournalLineModel> _lines;

  @override
  void initState() {
    super.initState();
    _lines = [
      JournalLineModel(
        accountCode: widget.accounts[0].code,
        accountName: widget.accounts[0].name,
        debit: 0,
        credit: 0,
      ),
      JournalLineModel(
        accountCode: widget.accounts[1].code,
        accountName: widget.accounts[1].name,
        debit: 0,
        credit: 0,
      ),
    ];
  }

  double get totalDebits => _lines.fold(0.0, (sum, l) => sum + l.debit);
  double get totalCredits => _lines.fold(0.0, (sum, l) => sum + l.credit);
  bool get isValid =>
      _descCtrl.text.trim().length >= 3 &&
      _lines.length >= 2 &&
      totalDebits > 0 &&
      (totalDebits - totalCredits).abs() < 0.001;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 720,
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: const [
                      Icon(Icons.edit_note, color: AppColors.primaryAccent),
                      SizedBox(width: 8),
                      Text('New Manual Journal Entry', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const Divider(height: 20, color: AppColors.border),
              TextField(
                controller: _descCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Journal Description / Narration *',
                  hintText: 'e.g. Monthly depreciation or owner capital injection',
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Journal Lines (Debits must equal Credits)', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _lines.add(JournalLineModel(
                          accountCode: widget.accounts.first.code,
                          accountName: widget.accounts.first.name,
                          debit: 0,
                          credit: 0,
                        ));
                      });
                    },
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add Line'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...List.generate(_lines.length, (idx) {
                final line = _lines[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String>(
                          value: line.accountCode,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Account', isDense: true),
                          items: widget.accounts
                              .map((a) => DropdownMenuItem(
                                    value: a.code,
                                    child: Text('${a.code} - ${a.name}', overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (code) {
                            if (code == null) return;
                            final acc = widget.accounts.firstWhere((a) => a.code == code);
                            setState(() {
                              _lines[idx] = JournalLineModel(
                                accountCode: acc.code,
                                accountName: acc.name,
                                debit: line.debit,
                                credit: line.credit,
                              );
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: line.debit > 0 ? line.debit.toStringAsFixed(3) : '',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Debit', hintText: '0.000', isDense: true),
                          onChanged: (val) => setState(() {
                            _lines[idx] = JournalLineModel(
                              accountCode: line.accountCode,
                              accountName: line.accountName,
                              debit: double.tryParse(val) ?? 0.0,
                              credit: line.credit,
                            );
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: line.credit > 0 ? line.credit.toStringAsFixed(3) : '',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Credit', hintText: '0.000', isDense: true),
                          onChanged: (val) => setState(() {
                            _lines[idx] = JournalLineModel(
                              accountCode: line.accountCode,
                              accountName: line.accountName,
                              debit: line.debit,
                              credit: double.tryParse(val) ?? 0.0,
                            );
                          }),
                        ),
                      ),
                      if (_lines.length > 2)
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                          onPressed: () => setState(() => _lines.removeAt(idx)),
                        ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: (totalDebits - totalCredits).abs() < 0.001 && totalDebits > 0
                      ? AppColors.successLight
                      : AppColors.warningLight,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: (totalDebits - totalCredits).abs() < 0.001 && totalDebits > 0
                        ? AppColors.success
                        : AppColors.warning,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Debits: ${CurrencyFormatter.formatBHD(totalDebits)}  |  Credits: ${CurrencyFormatter.formatBHD(totalCredits)}',
                      style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      totalDebits == 0
                          ? 'Enter amounts'
                          : ((totalDebits - totalCredits).abs() < 0.001
                              ? 'Balanced'
                              : 'Diff: ${CurrencyFormatter.formatBHD(totalDebits - totalCredits)}'),
                      style: AppTypography.metadata.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: !isValid
                        ? null
                        : () async {
                            final desc = _descCtrl.text.trim();
                            Navigator.pop(context);
                            await widget.onPost(desc, _lines);
                          },
                    child: const Text('Post Journal Entry'),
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

class _EditJournalEntryModal extends StatefulWidget {
  final JournalEntryModel entry;
  final Future<void> Function(String description, String reasonNote, List<JournalLineModel> lines) onSaved;

  const _EditJournalEntryModal({required this.entry, required this.onSaved});

  @override
  State<_EditJournalEntryModal> createState() => _EditJournalEntryModalState();
}

class _EditJournalEntryModalState extends State<_EditJournalEntryModal> {
  late TextEditingController _descCtrl;
  late TextEditingController _reasonCtrl;
  late List<JournalLineModel> _lines;

  @override
  void initState() {
    super.initState();
    _descCtrl = TextEditingController(text: widget.entry.description);
    _reasonCtrl = TextEditingController();
    _lines = widget.entry.lines
        .map((l) => JournalLineModel(
              accountCode: l.accountCode,
              accountName: l.accountName,
              debit: l.debit,
              credit: l.credit,
              description: l.description,
            ))
        .toList();
  }

  double get totalDebits => _lines.fold(0.0, (sum, l) => sum + l.debit);
  double get totalCredits => _lines.fold(0.0, (sum, l) => sum + l.credit);
  double get variance => totalDebits - totalCredits;
  bool get isBalanced => variance.abs() < 0.001 && totalDebits > 0;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 680,
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.edit_note, color: AppColors.primaryAccent),
                      const SizedBox(width: 8),
                      Text('Edit Journal Entry - ${widget.entry.referenceNumber}', style: AppTypography.sectionHeading),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const Divider(height: 20, color: AppColors.border),

              TextField(
                controller: _descCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Entry Description *'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reasonCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Revision Audit Reason * (min 3 chars, recorded in audit history)',
                  hintText: 'e.g. Corrected supplier amount or re-allocated ledger',
                ),
              ),

              const SizedBox(height: 18),
              Text('Journal Lines (Debits must equal Credits)', style: AppTypography.cardHeading.copyWith(fontSize: 13)),
              const SizedBox(height: 10),

              ...List.generate(_lines.length, (idx) {
                final line = _lines[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text('${line.accountCode} - ${line.accountName}', style: AppTypography.bodyMedium),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: line.debit > 0 ? line.debit.toStringAsFixed(3) : '0.000',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Debit (BHD)', isDense: true),
                          onChanged: (val) {
                            final d = double.tryParse(val) ?? 0.0;
                            setState(() {
                              _lines[idx] = JournalLineModel(
                                accountCode: line.accountCode,
                                accountName: line.accountName,
                                debit: d,
                                credit: line.credit,
                                description: line.description,
                              );
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: line.credit > 0 ? line.credit.toStringAsFixed(3) : '0.000',
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Credit (BHD)', isDense: true),
                          onChanged: (val) {
                            final c = double.tryParse(val) ?? 0.0;
                            setState(() {
                              _lines[idx] = JournalLineModel(
                                accountCode: line.accountCode,
                                accountName: line.accountName,
                                debit: line.debit,
                                credit: c,
                                description: line.description,
                              );
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                );
              }),

              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isBalanced ? AppColors.successLight : AppColors.dangerLight,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: isBalanced ? AppColors.success : AppColors.danger),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Total Debits: ${CurrencyFormatter.formatBHD(totalDebits)}  |  Total Credits: ${CurrencyFormatter.formatBHD(totalCredits)}',
                      style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      isBalanced ? 'Balanced' : 'Difference: ${CurrencyFormatter.formatBHD(variance)}',
                      style: AppTypography.metadata.copyWith(
                        color: isBalanced ? AppColors.success : AppColors.danger,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: !isBalanced || _descCtrl.text.trim().length < 3 || _reasonCtrl.text.trim().length < 3
                        ? null
                        : () async {
                            final desc = _descCtrl.text.trim();
                            final reason = _reasonCtrl.text.trim();
                            Navigator.pop(context);
                            await widget.onSaved(desc, reason, _lines);
                          },
                    child: const Text('Save & Record Audit Log'),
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
