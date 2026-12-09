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
import '../../widgets/edit_journal_entry_modal.dart';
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

    if (store.parties.isEmpty && !store.isLoadingParties) {
      store.loadParties(role: 'ALL', includeInactive: false);
    }
    if (store.expenseCategories.isEmpty) {
      store.loadExpenses();
    }
    if (store.suppliers.isEmpty) {
      store.loadPurchases();
    }
    if (store.customers.isEmpty) {
      store.loadInvoicingAndCustomers();
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CreateManualJournalModal(
        accounts: activeAccounts,
        onPost: (description, lines, linkOperational) async {
          final res = await store.postManualJournal({
            'description': description,
            'lines': lines
                .map((l) => {
                      'accountCode': l.accountCode,
                      'debit': l.debit,
                      'credit': l.credit,
                      if (l.description.isNotEmpty) 'description': l.description,
                      if (l.partyId != null && l.partyId!.isNotEmpty) 'partyId': l.partyId,
                    })
                .toList(),
            if (linkOperational != null) 'linkOperational': linkOperational,
          });
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                res.success
                    ? (linkOperational != null
                        ? 'Manual journal entry & linked ${linkOperational['kind']} posted.'
                        : 'Manual journal entry posted to ledger.')
                    : res.message,
              ),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
            ),
          );
        },
      ),
    );
  }

  void _handleOpenLinkedInvoice(dynamic store, InvoiceModel inv) {
    final numStr = inv.invoiceNumber.trim();
    if (numStr.toUpperCase().startsWith('BILL-') || numStr.toUpperCase().startsWith('PUR-')) {
      store.requestOpenPurchaseBill(numStr);
      widget.onNavigate?.call('purchases');
    } else {
      store.requestOpenInvoice(numStr);
      widget.onNavigate?.call('invoicing');
    }
  }

  void _openEditDialog(JournalEntryModel entry) {
    EditJournalEntryModal.show(context, entry: entry);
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
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _buildView(context),
    );
  }

  Widget _buildView(BuildContext context) {
    final store = ApexScope.of(context).apexStore;

    final pendingJeRef = store.pendingJournalEntryRef;
    if (pendingJeRef != null && pendingJeRef.isNotEmpty) {
      final upper = pendingJeRef.trim().toUpperCase();
      final match = store.journalEntries
          .where((je) => je.referenceNumber.toUpperCase() == upper || je.id.toUpperCase() == upper)
          .firstOrNull;
      if (match != null) {
        store.pendingJournalEntryRef = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            JournalEntryDetailModal.show(
              context,
              entry: match,
              onOpenInvoice: (inv) => _handleOpenLinkedInvoice(store, inv),
            );
          }
        });
      } else if (store.journalEntries.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) store.loadAccounting();
        });
      } else {
        store.pendingJournalEntryRef = null;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final fetched = await store.fetchLinkedJournalEntry(searchQuery: pendingJeRef);
          if (context.mounted && fetched != null) {
            JournalEntryDetailModal.show(
              context,
              entry: fetched,
              onOpenInvoice: (inv) => _handleOpenLinkedInvoice(store, inv),
            );
          }
        });
      }
    }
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
                                  onOpenInvoice: (inv) => _handleOpenLinkedInvoice(store, inv),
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
  final Future<void> Function(
    String description,
    List<JournalLineModel> lines,
    Map<String, dynamic>? linkOperational,
  ) onPost;

  const _CreateManualJournalModal({required this.accounts, required this.onPost});

  @override
  State<_CreateManualJournalModal> createState() => _CreateManualJournalModalState();
}

class _CreateManualJournalModalState extends State<_CreateManualJournalModal> {
  final _descCtrl = TextEditingController();
  late List<JournalLineModel> _lines;
  String _linkKind = 'NONE'; // NONE | EXPENSE | PURCHASE_BILL | INVOICE
  String? _selectedCategoryId;
  String? _selectedSupplierOrPartyKey; // SUP:<id> | PARTY:<id>
  String? _selectedCustomerOrPartyKey; // WALKIN | CUST:<id> | PARTY:<id>

  List<AccountModel> get _uniqueAccounts {
    final seen = <String>{};
    return [
      for (final a in widget.accounts)
        if (seen.add(a.code)) a,
    ];
  }

  @override
  void initState() {
    super.initState();
    final accs = _uniqueAccounts;
    _lines = [
      JournalLineModel(
        accountCode: accs[0].code,
        accountName: accs[0].name,
        debit: 0,
        credit: 0,
      ),
      JournalLineModel(
        accountCode: accs[1].code,
        accountName: accs[1].name,
        debit: 0,
        credit: 0,
      ),
    ];
  }

  double get totalDebits => _lines.fold(0.0, (sum, l) => sum + l.debit);
  double get totalCredits => _lines.fold(0.0, (sum, l) => sum + l.credit);
  bool get hasMissingControlParty => _lines.any(
        (l) =>
            (l.debit > 0 || l.credit > 0) &&
            (l.accountCode == '1200' || l.accountCode == '2010') &&
            (l.partyId == null || l.partyId!.isEmpty),
      );
  bool get isValid =>
      _descCtrl.text.trim().length >= 3 &&
      _lines.length >= 2 &&
      totalDebits > 0 &&
      (totalDebits - totalCredits).abs() < 0.001 &&
      !hasMissingControlParty &&
      (_linkKind != 'PURCHASE_BILL' ||
          (_selectedSupplierOrPartyKey != null && _selectedSupplierOrPartyKey!.isNotEmpty) ||
          _lines.any((l) => l.accountCode == '2010' && l.partyId != null && l.partyId!.isNotEmpty));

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
                final accounts = _uniqueAccounts;
                final store = ApexScope.of(context).apexStore;
                final needsParty = line.accountCode == '1200' || line.accountCode == '2010';
                final seenPartyIds = <String>{};
                final eligibleParties = (line.accountCode == '1200' ? store.receivableParties : store.payableParties)
                    .where((p) => seenPartyIds.add(p.id))
                    .toList();
                final activeCode = accounts.any((a) => a.code == line.accountCode)
                    ? line.accountCode
                    : accounts.first.code;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String>(
                          value: activeCode,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Account', isDense: true),
                          items: accounts
                              .map((a) => DropdownMenuItem(
                                    value: a.code,
                                    child: Text('${a.code} - ${a.name}', overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (code) {
                            if (code == null) return;
                            final acc = accounts.firstWhere((a) => a.code == code);
                            setState(() {
                              _lines[idx] = JournalLineModel(
                                accountCode: acc.code,
                                accountName: acc.name,
                                debit: line.debit,
                                credit: line.credit,
                                partyId: (acc.code == '1200' || acc.code == '2010') ? line.partyId : null,
                              );
                            });
                          },
                        ),
                      ),
                      if (needsParty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: (line.partyId != null && eligibleParties.any((p) => p.id == line.partyId))
                                ? line.partyId
                                : null,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: line.accountCode == '1200' ? 'Customer *' : 'Supplier *',
                              isDense: true,
                            ),
                            items: eligibleParties
                                .map((p) => DropdownMenuItem(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (pid) {
                              setState(() {
                                _lines[idx] = JournalLineModel(
                                  accountCode: line.accountCode,
                                  accountName: line.accountName,
                                  debit: line.debit,
                                  credit: line.credit,
                                  partyId: pid,
                                );
                              });
                            },
                          ),
                        ),
                      ],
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
                              partyId: line.partyId,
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
                              partyId: line.partyId,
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
              const SizedBox(height: 14),
              Builder(
                builder: (context) {
                  final store = ApexScope.of(context).apexStore;
                  final categories = store.expenseCategories;
                  if (_selectedCategoryId == null && categories.isNotEmpty) {
                    _selectedCategoryId = categories.first.id;
                  }
                  final supOptions = <({String key, String label})>[
                    ...store.suppliers.map((s) => (key: 'SUP:${s.id}', label: '${s.name} (Supplier)')),
                    ...store.parties.map((p) => (key: 'PARTY:${p.id}', label: '${p.name} (Party)')),
                  ];
                  if (_selectedSupplierOrPartyKey == null && supOptions.isNotEmpty) {
                    _selectedSupplierOrPartyKey = supOptions.first.key;
                  }
                  final custOptions = <({String key, String label})>[
                    const (key: 'WALKIN', label: 'Walk-in Customer'),
                    ...store.customers.map((c) => (key: 'CUST:${c.id}', label: '${c.name} (Customer)')),
                    ...store.parties.map((p) => (key: 'PARTY:${p.id}', label: '${p.name} (Party)')),
                  ];
                  _selectedCustomerOrPartyKey ??= 'WALKIN';

                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          value: _linkKind,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Also Create Operational Record (Optional)',
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 'NONE', child: Text('Journal Entry Only (No Operational Record)')),
                            DropdownMenuItem(value: 'EXPENSE', child: Text('Also Create Expense (Shows on Expenses Page)')),
                            DropdownMenuItem(value: 'PURCHASE_BILL', child: Text('Also Create Non-Stock Purchase Bill (Purchases Page)')),
                            DropdownMenuItem(value: 'INVOICE', child: Text('Also Create Service Invoice (Invoicing Page)')),
                          ],
                          onChanged: (val) => setState(() => _linkKind = val ?? 'NONE'),
                        ),
                        if (_linkKind == 'EXPENSE' && categories.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            value: categories.any((c) => c.id == _selectedCategoryId)
                                ? _selectedCategoryId
                                : categories.first.id,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Expense Category *', isDense: true),
                            items: categories
                                .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (val) => setState(() => _selectedCategoryId = val),
                          ),
                        ],
                        if (_linkKind == 'PURCHASE_BILL') ...[
                          const SizedBox(height: 10),
                          if (supOptions.isNotEmpty)
                            DropdownButtonFormField<String>(
                              value: supOptions.any((o) => o.key == _selectedSupplierOrPartyKey)
                                  ? _selectedSupplierOrPartyKey
                                  : supOptions.first.key,
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'Supplier / Party *', isDense: true),
                              items: supOptions
                                  .map((o) => DropdownMenuItem(value: o.key, child: Text(o.label, overflow: TextOverflow.ellipsis)))
                                  .toList(),
                              onChanged: (val) => setState(() => _selectedSupplierOrPartyKey = val),
                            )
                          else
                            Text(
                              'Please create a Supplier or Party first to link a Purchase Bill.',
                              style: AppTypography.metadata.copyWith(color: AppColors.danger),
                            ),
                        ],
                        if (_linkKind == 'INVOICE') ...[
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            value: custOptions.any((o) => o.key == _selectedCustomerOrPartyKey)
                                ? _selectedCustomerOrPartyKey
                                : 'WALKIN',
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Customer / Party', isDense: true),
                            items: custOptions
                                .map((o) => DropdownMenuItem(value: o.key, child: Text(o.label, overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (val) => setState(() => _selectedCustomerOrPartyKey = val),
                          ),
                        ],
                      ],
                    ),
                  );
                },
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
                            Map<String, dynamic>? linkPayload;
                            if (_linkKind == 'EXPENSE') {
                              linkPayload = {
                                'kind': 'EXPENSE',
                                if (_selectedCategoryId != null) 'categoryId': _selectedCategoryId,
                              };
                            } else if (_linkKind == 'PURCHASE_BILL') {
                              final key = _selectedSupplierOrPartyKey ?? '';
                              linkPayload = {
                                'kind': 'PURCHASE_BILL',
                                if (key.startsWith('SUP:')) 'supplierId': key.substring(4),
                                if (key.startsWith('PARTY:')) 'partyId': key.substring(6),
                              };
                            } else if (_linkKind == 'INVOICE') {
                              final key = _selectedCustomerOrPartyKey ?? 'WALKIN';
                              linkPayload = {
                                'kind': 'INVOICE',
                                if (key.startsWith('CUST:')) 'customerId': key.substring(5),
                                if (key.startsWith('PARTY:')) 'partyId': key.substring(6),
                              };
                            }
                            Navigator.pop(context);
                            await widget.onPost(desc, _lines, linkPayload);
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
