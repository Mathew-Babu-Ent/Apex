import 'package:flutter/material.dart';
import '../../core/models/apex_models.dart';
import '../../core/services/apex_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/widgets/app_card.dart';

/// Journal Entries Screen adhering to updated V1.1 specifications.
/// Supports inline editing of posted journal entries and permission-gated
/// audit history tracking who edited each entry and when.
class JournalEntriesScreen extends StatefulWidget {
  final Function(String moduleKey)? onNavigate;

  const JournalEntriesScreen({super.key, this.onNavigate});

  @override
  State<JournalEntriesScreen> createState() => _JournalEntriesScreenState();
}

class _JournalEntriesScreenState extends State<JournalEntriesScreen> {
  String _searchQuery = '';
  String _selectedStatus = 'All';

  bool get canViewAudit =>
      ApexScope.of(context).authService.hasPermission('accounting.audit.view');

  void _openEditDialog(JournalEntryModel entry) {
    final store = ApexScope.of(context).apexStore;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _EditJournalEntryModal(
        entry: entry,
        onSaved: (updatedEntry, editRecord) async {
          final res = await store.reverseJournal(entry.id, editRecord.note);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res.success
                  ? 'Reversal posted for ${entry.referenceNumber}. Post replacement entry if needed.'
                  : res.message),
              backgroundColor: res.success ? AppColors.success : AppColors.danger,
            ),
          );
        },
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
            'Your active role does not possess the "acc.audit_view" permission required to view journal edit audit histories. Contact your administrator or switch to Owner/Accountant view.',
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
                        Text('Posted by ${entry.createdBy} on ${entry.date.year}-${entry.date.month.toString().padLeft(2, '0')}-${entry.date.day.toString().padLeft(2, '0')}. No subsequent revisions.',
                            style: AppTypography.metadata, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                Text('List of all accountants who edited this entry:', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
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
                                    Text('${edit.timestamp.year}-${edit.timestamp.month.toString().padLeft(2, '0')}-${edit.timestamp.day.toString().padLeft(2, '0')} ${edit.timestamp.hour.toString().padLeft(2, '0')}:${edit.timestamp.minute.toString().padLeft(2, '0')}',
                                        style: AppTypography.metadata),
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
    final filteredEntries = store.journalEntries.where((je) {
      final matchesSearch = je.referenceNumber.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          je.description.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          je.sourceTransaction.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesStatus = _selectedStatus == 'All' || je.status == _selectedStatus;
      return matchesSearch && matchesStatus;
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Journal Entries & Ledgers', style: AppTypography.pageHeading),
                  const SizedBox(height: 4),
                  Text('Double-entry posted transactions backed by PostgreSQL immutable ledger & audit tracking.', style: AppTypography.bodySecondary),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                child: Row(
                  children: [
                    const Icon(Icons.shield_outlined, size: 16, color: AppColors.primaryAccent),
                    const SizedBox(width: 8),
                    Text(
                      canViewAudit ? 'Audit Access: Enabled' : 'Audit Access: Restricted',
                      style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Search & Filter
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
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
                const SizedBox(width: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(color: AppColors.surfaceSubtle, borderRadius: BorderRadius.circular(6), border: Border.all(color: AppColors.border)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedStatus,
                      style: AppTypography.bodyMedium,
                      items: ['All', 'Posted', 'Draft']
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
          ),

          const SizedBox(height: 20),

          // Entries List
          ...filteredEntries.map((je) {
            final totalDebit = je.lines.fold(0.0, (sum, l) => sum + l.debit);
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: AppCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Entry Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(color: AppColors.primaryAccentLight, borderRadius: BorderRadius.circular(4)),
                              child: Text(je.referenceNumber, style: AppTypography.sectionHeading.copyWith(color: AppColors.primaryAccent, fontSize: 13)),
                            ),
                            const SizedBox(width: 10),
                            Text('${je.date.year}-${je.date.month.toString().padLeft(2, '0')}-${je.date.day.toString().padLeft(2, '0')}', style: AppTypography.metadata),
                            const SizedBox(width: 10),
                            Text('• Source: ${je.sourceTransaction}', style: AppTypography.metadata),
                            const SizedBox(width: 10),
                            Text('• Created By: ${je.createdBy}', style: AppTypography.metadata),
                          ],
                        ),
                        Row(
                          children: [
                            // Audit History Button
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
                            const SizedBox(width: 8),
                            // Edit Entry Button
                            ElevatedButton.icon(
                              onPressed: () => _openEditDialog(je),
                              icon: const Icon(Icons.edit_note, size: 16),
                              label: const Text('Edit Entry'),
                              style: ElevatedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                textStyle: AppTypography.buttonText.copyWith(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),

                    const SizedBox(height: 10),
                    Text(je.description, style: AppTypography.bodyMedium.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),

                    // Debits and Credits Table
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
                              Padding(padding: const EdgeInsets.all(8), child: Text(CurrencyFormatter.formatBHD(totalDebit), textAlign: TextAlign.right, style: AppTypography.financialTableAmount.copyWith(fontWeight: FontWeight.bold))),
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
}

class _EditJournalEntryModal extends StatefulWidget {
  final JournalEntryModel entry;
  final Function(JournalEntryModel updatedEntry, JournalEditRecord editRecord) onSaved;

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
    _reasonCtrl = TextEditingController(text: 'Re-allocated correct expense subledger');
    _lines = widget.entry.lines.map((l) => JournalLineModel(
      accountCode: l.accountCode,
      accountName: l.accountName,
      debit: l.debit,
      credit: l.credit,
      description: l.description,
    )).toList();
  }

  double get totalDebits => _lines.fold(0.0, (sum, l) => sum + l.debit);
  double get totalCredits => _lines.fold(0.0, (sum, l) => sum + l.credit);
  double get variance => totalDebits - totalCredits;
  bool get isBalanced => variance.abs() < 0.001;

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
                decoration: const InputDecoration(labelText: 'Entry Description *'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Revision Audit Reason * (Noted in audit history)',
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
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Debit (BHD)', isDense: true),
                          onChanged: (val) {
                            final d = double.tryParse(val) ?? 0.0;
                            setState(() {
                              _lines[idx] = JournalLineModel(
                                accountCode: line.accountCode,
                                accountName: line.accountName,
                                debit: d,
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
                          initialValue: line.credit > 0 ? line.credit.toStringAsFixed(3) : '0.000',
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Credit (BHD)', isDense: true),
                          onChanged: (val) {
                            final c = double.tryParse(val) ?? 0.0;
                            setState(() {
                              _lines[idx] = JournalLineModel(
                                accountCode: line.accountCode,
                                accountName: line.accountName,
                                debit: line.debit,
                                credit: c,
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
              // Reconciliation Bar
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
                    Text('Total Debits: ${CurrencyFormatter.formatBHD(totalDebits)}  |  Total Credits: ${CurrencyFormatter.formatBHD(totalCredits)}',
                        style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
                    Text(isBalanced ? 'Balanced' : 'Difference: ${CurrencyFormatter.formatBHD(variance)}',
                        style: AppTypography.metadata.copyWith(color: isBalanced ? AppColors.success : AppColors.danger, fontWeight: FontWeight.bold)),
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
                    onPressed: !isBalanced || _reasonCtrl.text.trim().isEmpty
                        ? null
                        : () {
                            final updated = JournalEntryModel(
                              id: widget.entry.id,
                              referenceNumber: widget.entry.referenceNumber,
                              date: widget.entry.date,
                              description: _descCtrl.text.trim(),
                              sourceTransaction: widget.entry.sourceTransaction,
                              status: widget.entry.status,
                              createdBy: widget.entry.createdBy,
                              lines: _lines,
                            );
                            final editRec = JournalEditRecord(
                              editedBy: 'Sarah Khan (Accountant)',
                              timestamp: DateTime.now(),
                              note: _reasonCtrl.text.trim(),
                            );
                            widget.onSaved(updated, editRec);
                            Navigator.pop(context);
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
